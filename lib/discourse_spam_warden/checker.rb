# frozen_string_literal: true

module DiscourseSpamWarden
  class Checker
    def self.call(user, source:)
      DistributedMutex.synchronize("spam_warden:user:#{user.id}") do
        return if !DiscourseSpamWarden.enabled? || !user.human? || user.staff?
        return if Account.exists?(user: user, allowed: true)
        return unless eligible_source?(user, source)
        if !%w[manual shared_ip].include?(source)
          previous = Scan.where(user: user, source: source).latest.first
          if source == "activity"
            return previous if previous && previous.created_at > 1.minute.ago
          else
            return previous if previous && previous.status != "unknown"
          end
        end

        fields = Client.identifiers(user)
        result = Client.new.lookup(fields, bypass_cache: source == "manual")
        weights = Policy.weights
        engagement = Engagement.snapshot(user, source: source, weights: weights)
        local_signals = LocalSignals.snapshot(user, weights: weights)
        additional_evidence = AdditionalEvidence.collect(user_id: user.id, source: source)
        if source != "shared_ip" && SharedIp.enabled?
          previous_assessment = Scan.where(user: user).latest.first&.policy&.dig("assessment")
        end
        scan = nil
        user.with_lock do
          if !DiscourseSpamWarden.enabled? || !user.human? || user.staff? ||
               Account.exists?(user: user, allowed: true)
            return
          end
          monitored = source == "activity" && LocalSignals.monitoring_member?(user)
          return unless eligible_source?(user, source, monitored: monitored)
          return if fields != Client.identifiers(user)
          local_signals = {
            "enabled" => false,
            "adjustment" => 0,
          } unless SiteSetting.spam_warden_local_signals
          settings = Policy.settings
          settings["weights"] = weights
          settings["assessment"] = Policy.assess(
            result["evidence"],
            settings,
            engagement: engagement,
            status: result["status"],
            local_signals: local_signals,
            additional_evidence: additional_evidence,
          )
          shared_ip = SharedIp.snapshot(user, settings["assessment"])
          settings["assessment"] = Policy.assess(
            result["evidence"],
            settings,
            engagement: engagement,
            status: result["status"],
            local_signals: local_signals,
            additional_evidence: additional_evidence,
            shared_ip: shared_ip,
          )
          assessment = settings["assessment"]
          evidence_requests_review = %w[review silence].include?(assessment["decision"])
          if monitored
            assessment["monitoring_group"] = true
            assessment["decision"] = "review"
          end
          decision = assessment["decision"]
          scan =
            Scan.create!(
              user: user,
              source: source,
              status: result["status"],
              decision: decision,
              evidence: result["evidence"],
              policy: settings,
              error_code: result["error_code"],
            )
          if SiteSetting.spam_warden_mode != "observe" && %w[review silence].include?(decision)
            review_payload = {
              "scan_id" => scan.id,
              "monitoring_only" => monitored && !evidence_requests_review,
            }
            reviewable = ReviewableSpamWarden.pending.find_by(target: user) if monitored
            if reviewable&.monitoring_only?
              reviewable.update!(payload: review_payload, potential_spam: evidence_requests_review)
            end
            reviewable ||= AiIntegration.pending_review(user)
            unless reviewable
              reviewable =
                ReviewableSpamWarden.needs_review!(
                  target: user,
                  target_created_by: user,
                  created_by: Discourse.system_user,
                  reviewable_by_moderator: true,
                  potential_spam: evidence_requests_review,
                  payload: review_payload,
                )
              reviewable.update!(payload: review_payload, potential_spam: evidence_requests_review)
              unless reviewable.reviewable_scores.pending.exists?
                reviewable.add_score(
                  Discourse.system_user,
                  ReviewableScore.types[:needs_approval],
                  reason: "spam_warden",
                  force_review: true,
                )
              end
            end
            scan.update!(reviewable: reviewable, action_taken: "review")
            if SiteSetting.spam_warden_mode == "protect" && decision == "silence" &&
                 !%w[manual shared_ip].include?(source) && !user.silenced? && !user.suspended?
              if Moderation.silence(user, Discourse.system_user, reviewable: reviewable)
                scan.update!(action_taken: "silenced")
              end
            end
          end
        end
        assessment = scan.policy["assessment"]
        if source != "shared_ip" &&
             (
               assessment.dig("shared_ip", "points").to_i.positive? ||
                 previous_assessment&.dig("shared_ip", "points").to_i.positive?
             )
          SharedIp.enqueue(user)
        end
        DiscourseEvent.trigger(:spam_warden_checked, scan)
        scan
      end
    end

    def self.eligible_source?(user, source, monitored: nil)
      case source
      when "manual", "shared_ip"
        true
      when "activity"
        monitored = LocalSignals.monitoring_member?(user) if monitored.nil?
        LocalSignals.eligible_for_activity?(user, monitored: monitored)
      else
        user.created_at >= 7.days.ago && user.trust_level <= 1
      end
    end
    private_class_method :eligible_source?
  end
end

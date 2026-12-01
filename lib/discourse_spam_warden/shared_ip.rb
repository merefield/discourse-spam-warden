# frozen_string_literal: true

module DiscourseSpamWarden
  class SharedIp
    def self.enabled?
      SiteSetting.spam_warden_local_signals && SiteSetting.spam_warden_shared_ip_points.positive?
    end

    def self.since
      SiteSetting.spam_warden_shared_ip_days.days.ago
    end

    def self.accounts
      User
        .real
        .where(admin: false, moderator: false)
        .where.not(id: Account.where(allowed: true).select(:user_id))
    end

    def self.observations(user, histories: nil, cutoff: since)
      records = []
      if user.created_at >= cutoff && user.registration_ip_address
        records << {
          ip: user.registration_ip_address.to_s,
          source: "registration",
          at: user.created_at,
        }
      end
      if user.ip_address && (user.last_seen_at || user.created_at) >= cutoff
        records << {
          ip: user.ip_address.to_s,
          source: "latest_access",
          at: user.last_seen_at || user.created_at,
        }
      end
      histories ||= UserIpAddressHistory.where(user_id: user.id).where("updated_at >= ?", cutoff)
      histories.each do |entry|
        records << { ip: entry.ip_address.to_s, source: "retained_history", at: entry.updated_at }
      end
      records
    end

    def self.addresses(user, cutoff: since)
      observations(user, cutoff: cutoff).map { |entry| entry[:ip] }.uniq
    end

    def self.matches(addresses)
      return accounts.none if addresses.empty?
      accounts.where(
        "users.id IN (SELECT user_id FROM (#{matching_observations(addresses, since)}) AS observations)",
      )
    end

    def self.independent_components(assessment)
      calculation = assessment&.dig("calculation")
      return unless calculation && assessment["scored"]

      {
        email: assessment.dig("external_scoring", "points", "email").to_f,
        posting: calculation.fetch("posting", 0),
        additional: calculation.fetch("additional", 0),
        reading: calculation.fetch("reading", 0),
        confirmed: calculation.fetch("confirmed", 0),
      }
    end

    def self.independent_score(assessment)
      points = independent_components(assessment)
      return 0 unless points

      local = [
        points[:posting] + points[:additional],
        assessment["calculation"].fetch("local_cap", 100),
      ].min
      [100, [0, points[:email] + local + points[:reading]].max + points[:confirmed]].min
    end

    def self.snapshot(user, assessment)
      result = { "points" => 0, "related_accounts" => 0, "suspicious_accounts" => 0 }
      return result unless enabled?
      related = Set.new
      suspicious = Set.new
      threshold = SiteSetting.spam_warden_shared_ip_suspicion_threshold
      cutoff = since
      groups = peer_groups(user, cutoff)
      if groups.present?
        peer_ids = groups.values.flatten.uniq
        qualifying_peers =
          Scan
            .latest_for_users(peer_ids)
            .filter_map do |scan|
              if scan.created_at >= cutoff &&
                   independent_score(scan.policy["assessment"]) >= threshold
                scan.user_id
              end
            end
            .to_set
        own_qualifies = independent_score(assessment) >= threshold

        groups.each_value do |members|
          qualifying = members.select { |peer_id| qualifying_peers.include?(peer_id) }
          next unless own_qualifies || qualifying.any?

          related.merge(members)
          suspicious.merge(qualifying)
          suspicious.add(user.id) if own_qualifies
        end
      end
      if related.any?
        result = {
          "points" => SiteSetting.spam_warden_shared_ip_points,
          "related_accounts" => related.size,
          "suspicious_accounts" => suspicious.size,
        }
      end
      result.merge("threshold" => threshold, "days" => SiteSetting.spam_warden_shared_ip_days)
    end

    def self.peer_groups(user, cutoff)
      addresses = addresses(user, cutoff: cutoff)
      return {} if addresses.empty?

      eligible_peers = accounts.where.not(id: user.id).select(:id)
      groups = Hash.new { |hash, ip_address| hash[ip_address] = [] }
      DB.query(<<~SQL).each { |row| groups[row.ip_address] << row.user_id }
        SELECT observations.ip_address, observations.user_id
        FROM (#{matching_observations(addresses, cutoff)}) AS observations
        WHERE observations.user_id IN (#{eligible_peers.to_sql})
      SQL
      groups
    end

    def self.matching_observations(addresses, cutoff)
      registration =
        User
          .where(registration_ip_address: addresses)
          .where("created_at >= ?", cutoff)
          .select("users.id AS user_id", "registration_ip_address AS ip_address")
      latest =
        User
          .where(ip_address: addresses)
          .where("COALESCE(last_seen_at, created_at) >= ?", cutoff)
          .select("users.id AS user_id", :ip_address)
      history =
        UserIpAddressHistory
          .where(ip_address: addresses)
          .where("updated_at >= ?", cutoff)
          .select(:user_id, :ip_address)
      [registration, latest, history].map(&:to_sql).join(" UNION ")
    end
    private_class_method :peer_groups, :matching_observations

    def self.enqueue(user)
      return unless enabled?
      DB.after_commit do
        key = "spam_warden:shared_ip_refresh:#{user.id}"
        if Discourse.redis.set(key, "1", nx: true, ex: 60)
          begin
            Jobs.enqueue_in(1.minute, :spam_warden_shared_ip_refresh, user_id: user.id)
          rescue StandardError
            Discourse.redis.del(key)
            raise
          end
        end
      end
    end
  end
end

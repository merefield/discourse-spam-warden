# frozen_string_literal: true

RSpec.describe Jobs::SpamWardenCheck do
  describe "#execute" do
    fab!(:user)

    before do
      SiteSetting.spam_warden_enabled = true
      SiteSetting.spam_warden_check_ip = false
      Jobs.run_later!
    end

    it "reviews a monitored established member’s public activity without giving membership points" do
      group = Fabricate(:group)
      group.add(user)
      user.update!(created_at: 6.months.ago, trust_level: TrustLevel[2])
      SiteSetting.spam_warden_monitoring_group = group.id
      SiteSetting.spam_warden_local_signals = false
      SiteSetting.spam_warden_mode = "protect"
      stub_request(:post, "https://api.stopforumspam.org/api").to_return(
        body: { success: 1, email: { appears: 0, frequency: 0 } }.to_json,
      )
      topic = Fabricate(:topic)

      expect_enqueued_with(
        job: :spam_warden_check,
        args: {
          user_id: user.id,
          source: "activity",
        },
      ) do
        post =
          PostCreator.create(
            user,
            topic_id: topic.id,
            raw: "An ordinary public reply for the monitoring group.",
          )
        expect(post.errors).to be_empty
      end
      described_class.new.execute(user_id: user.id, source: "activity")

      scan = DiscourseSpamWarden::Scan.where(user: user, source: "activity").sole
      assessment = scan.policy.fetch("assessment")
      expect(scan).to have_attributes(decision: "review", action_taken: "review")
      expect(assessment).to include("monitoring_group" => true, "external_decision" => "allow")
      expect(assessment.dig("calculation", "capped_local")).to eq(0)
      expect(scan.reviewable).to have_attributes(pending?: true, potential_spam?: false)
      expect(user.reload).not_to be_silenced

      moderator = Fabricate(:moderator)
      expect(scan.reviewable.perform(moderator, :dismiss_monitoring)).to be_success
      expect(scan.reviewable.reload).to be_ignored
      expect(DiscourseSpamWarden::Account.exists?(user: user, allowed: true)).to eq(false)

      group.remove(user)
      expect { described_class.new.execute(user_id: user.id, source: "activity") }.not_to change(
        DiscourseSpamWarden::Scan,
        :count,
      )
    end

    it "records monitoring in Observe mode and keeps shared-IP refreshes outside monitoring" do
      group = Fabricate(:group)
      group.add(user)
      SiteSetting.spam_warden_monitoring_group = group.id
      stub_request(:post, "https://api.stopforumspam.org/api").to_return(
        body: { success: 1, email: { appears: 0, frequency: 0 } }.to_json,
      )

      expect { described_class.new.execute(user_id: user.id, source: "activity") }.not_to change(
        ReviewableSpamWarden,
        :count,
      )
      scan = DiscourseSpamWarden::Scan.where(user: user, source: "activity").sole
      expect(scan).to have_attributes(decision: "review", action_taken: "none")
      expect(scan.policy.dig("assessment", "monitoring_group")).to eq(true)
      SiteSetting.spam_warden_mode = "protect"

      refreshed = DiscourseSpamWarden::Checker.call(user, source: "shared_ip")
      expect(refreshed).to have_attributes(action_taken: "none", reviewable_id: nil)
      expect(refreshed.policy.fetch("assessment")).not_to have_key("monitoring_group")
    end

    it "retries unavailable lookups with a bounded delay" do
      freeze_time
      stub_request(:post, "https://api.stopforumspam.org/api").to_timeout

      expect_enqueued_with(
        job: :spam_warden_check,
        args: {
          user_id: user.id,
          source: "registration",
          attempt: 1,
        },
        at: 1.minute.from_now,
      ) { described_class.new.execute(user_id: user.id, source: "registration") }
    end

    it "stops retrying after the final attempt" do
      stub_request(:post, "https://api.stopforumspam.org/api").to_timeout

      expect_not_enqueued_with(job: :spam_warden_check) do
        described_class.new.execute(user_id: user.id, source: "registration", attempt: 2)
      end
    end

    it "does not duplicate a successful registration check" do
      stub_request(:post, "https://api.stopforumspam.org/api").to_return(
        body: { success: 1, email: { appears: 0, frequency: 0 } }.to_json,
      )

      described_class.new.execute(user_id: user.id, source: "registration")

      expect {
        described_class.new.execute(user_id: user.id, source: "registration")
      }.not_to change(DiscourseSpamWarden::Scan, :count)
    end

    it "preserves a follow-up when an activity job encounters the execution cooldown" do
      freeze_time
      stub_request(:post, "https://api.stopforumspam.org/api").to_return(
        body: { success: 1, email: { appears: 0, frequency: 0 } }.to_json,
      )
      DiscourseSpamWarden::Checker.call(user, source: "activity")
      freeze_time 10.seconds.from_now

      expect_enqueued_with(
        job: :spam_warden_check,
        args: {
          user_id: user.id,
          source: "activity",
        },
        at: 1.minute.from_now,
      ) { described_class.new.execute(user_id: user.id, source: "activity") }
    end

    it "bounds activity outage retries even when the previous scan was reused" do
      freeze_time
      stub_request(:post, "https://api.stopforumspam.org/api").to_timeout
      DiscourseSpamWarden::Checker.call(user, source: "activity")
      freeze_time 10.seconds.from_now

      expect_not_enqueued_with(job: :spam_warden_check) do
        described_class.new.execute(user_id: user.id, source: "activity", attempt: 2)
      end
    end
  end
end

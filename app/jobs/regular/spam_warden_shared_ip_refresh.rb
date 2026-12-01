# frozen_string_literal: true

module Jobs
  class SpamWardenSharedIpRefresh < ::Jobs::Base
    def execute(args)
      return unless DiscourseSpamWarden.enabled? && DiscourseSpamWarden::SharedIp.enabled?
      user = DiscourseSpamWarden::SharedIp.accounts.find_by(id: args[:user_id])
      return unless user
      members = DiscourseSpamWarden::SharedIp.matches(DiscourseSpamWarden::SharedIp.addresses(user))
      peers =
        members
          .where.not(id: user.id)
          .where("users.id > ?", args.fetch(:after_id, 0))
          .order(:id)
          .limit(100)
          .to_a
      peers.each { |peer| DiscourseSpamWarden::Checker.call(peer, source: "shared_ip") }
      if peers.size == 100
        Jobs.enqueue(:spam_warden_shared_ip_refresh, user_id: user.id, after_id: peers.last.id)
      end
    end
  end
end

# frozen_string_literal: true

# ---------------------------------------------------------------------------
# รับ webhook event ชนิด `referral` (Messaging Referrals)
#
# เกิดเมื่อลูกค้าที่ "มีบทสนทนาอยู่แล้ว" กลับเข้ามาจากโฆษณา Click-to-Messenger
# หรือลิงก์ m.me?ref=... — event นี้ไม่มีข้อความ จึงต้องสร้าง/หา conversation เอง
# แล้วเขียนบันทึกว่าแชทนี้มาจากโฆษณาไหน
# ---------------------------------------------------------------------------
class Webhooks::FacebookAdReferralJob < ApplicationJob
  queue_as :default

  def perform(payload)
    data = JSON.parse(payload)
    # gem facebook-messenger ส่งมาได้ 2 รูปแบบ: {"messaging" => {...}} หรือ entry เต็ม
    messaging = data['messaging'] || data.dig('entry', 0, 'messaging', 0) || data
    messaging = messaging.first if messaging.is_a?(Array)
    return if messaging.blank?

    referral = messaging['referral']
    return if referral.blank?

    sender_id = messaging.dig('sender', 'id')
    page_id = messaging.dig('recipient', 'id')
    return if sender_id.blank? || page_id.blank?

    Channel::FacebookPage.where(page_id: page_id).find_each do |channel|
      inbox = channel.inbox
      next if inbox.nil?

      conversation = find_or_create_conversation(inbox, sender_id.to_s)
      next if conversation.nil?

      FacebookAdReferral.new(
        conversation: conversation,
        inbox: inbox,
        referral: referral
      ).perform
    end
  rescue StandardError => e
    Rails.logger.warn("[FacebookAdReferralJob] #{e.class}: #{e.message}")
  end

  private

  def find_or_create_conversation(inbox, sender_id)
    contact_inbox = ContactInboxWithContactBuilder.new(
      source_id: sender_id,
      inbox: inbox,
      contact_attributes: {
        account_id: inbox.account_id,
        name: contact_name(inbox, sender_id)
      }
    ).perform

    scope = Conversation.where(inbox_id: inbox.id, contact_inbox_id: contact_inbox.id)
    scope = scope.where.not(status: :resolved) unless inbox.lock_to_single_conversation

    scope.order(created_at: :desc).first || create_conversation(inbox, contact_inbox)
  end

  def create_conversation(inbox, contact_inbox)
    Conversation.create!(
      account_id: inbox.account_id,
      inbox_id: inbox.id,
      contact_id: contact_inbox.contact_id,
      contact_inbox_id: contact_inbox.id
    )
  end

  def contact_name(inbox, sender_id)
    FacebookContactNameLookup.name_for(inbox, sender_id).presence ||
      "ลูกค้า #{sender_id.to_s.last(6)}"
  end
end

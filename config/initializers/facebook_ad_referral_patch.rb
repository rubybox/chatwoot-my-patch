# frozen_string_literal: true

# ---------------------------------------------------------------------------
# Patch: เก็บข้อมูล "ลูกค้ามาจากโฆษณาไหน" (Messenger referral)
#
# Chatwoot 4.20.x ไม่รองรับ referral เลย ทั้งที่ Facebook ส่งมาใน webhook
# ไฟล์นี้ทำ 3 อย่าง
#   1. เปิด event `referral` ของ gem facebook-messenger → enqueue job
#   2. อ่าน referral ที่แนบมากับ message/postback ปกติ
#   3. เขียนบันทึก + label ลงในบทสนทนา
# ---------------------------------------------------------------------------
module FacebookReferralParserPatch
  # referral มากับ messaging.referral หรือ postback.referral
  def referral
    @messaging['referral'] || @messaging.dig('postback', 'referral')
  end
end

module FacebookReferralMessagePatch
  def perform
    result = super
    capture_referral
    result
  end

  private

  def capture_referral
    return if @outgoing_echo
    return if @contact_inbox.nil?

    referral = @response.respond_to?(:referral) ? @response.referral : nil
    return if referral.blank?

    convo = conversation
    return if convo.nil?

    FacebookAdReferral.new(
      conversation: convo,
      inbox: @inbox,
      referral: referral
    ).perform
  rescue StandardError => e
    Rails.logger.warn("[FacebookReferralMessagePatch] #{e.class}: #{e.message}")
  end
end

Rails.application.config.to_prepare do
  Integrations::Facebook::MessageParser.prepend(FacebookReferralParserPatch)
  Messages::Facebook::MessageBuilder.prepend(FacebookReferralMessagePatch)

  # event ชนิด referral (ไม่มีข้อความ) — gem รองรับแต่ Chatwoot ไม่ได้ลงทะเบียนไว้
  Facebook::Messenger::Bot.on :referral do |referral|
    Webhooks::FacebookAdReferralJob.perform_later(referral.to_json)
  end
end

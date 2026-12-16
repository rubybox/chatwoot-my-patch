# frozen_string_literal: true

# ---------------------------------------------------------------------------
# Patch: ไม่ให้ "ตอบจาก Facebook Page / Meta Business Suite" เด้งเตือนใน Chatwoot
#
# เมื่อทีมตอบลูกค้าจากหน้า Facebook Page หรือ Meta Business Suite โดยตรง
# Meta จะส่ง event `message_echoes` เข้ามา แล้ว Chatwoot สร้างเป็นข้อความ
# outgoing ที่มี sender = nil และ content_attributes['external_echo'] = true
#
# Chatwoot นับข้อความ outgoing เป็น notifiable? จึงยิง notification
#   - assigned_conversation_new_message       -> ผู้รับผิดชอบบทสนทนา
#   - participating_conversation_new_message  -> ผู้ร่วมบทสนทนา
# ทั้งที่ข้อความนั้นทีมตอบเองแล้ว (และคนที่ตอบมักเป็นคนเดียวกัน)
#
# patch นี้ทำ 4 อย่าง
#   1) ข้าม notification สำหรับข้อความ external_echo
#   2) ให้ echo ต่อท้ายบทสนทนาล่าสุดของลูกค้ารายนั้นเสมอ แม้บทสนทนาจะ resolved
#      เดิม Chatwoot จะสร้างบทสนทนาใหม่ + แจ้ง conversation_creation ให้ทุกคนใน inbox
#   3) ถ้าบทสนทนานั้น resolved อยู่ ให้เปิดเป็น open หลังมีข้อความตอบจากเพจ
#   4) ถ้าบทสนทนาใหม่ถูกสร้างจาก echo (ลูกค้าใหม่ที่เพจเริ่มคุยก่อน) ไม่ต้องแจ้ง
#      conversation_creation
#
# ผลลัพธ์: ตอบจาก Business Suite ได้ตามปกติ ข้อความยัง sync เข้า Chatwoot
# แต่จะไม่เด้งเป็นแชทใหม่/ไม่แจ้งเตือนซ้ำ
# ---------------------------------------------------------------------------
module FacebookEchoNotificationPatch
  def perform
    return if external_echo_message?

    super
  end

  private

  def external_echo_message?
    attrs = message.content_attributes
    attrs.present? && attrs.with_indifferent_access[:external_echo].present?
  end
end

module FacebookEchoConversationPatch
  private

  def find_or_build_for_multiple_conversations
    if @outgoing_echo
      last_conversation = Conversation.where(conversation_params).order(created_at: :desc).first
      return last_conversation if last_conversation.present?
    end

    super
  end
end

module FacebookEchoReopenPatch
  private

  def reopen_conversation
    return super unless external_echo?
    return if conversation.muted?

    conversation.open! if conversation.resolved?
  end

  def external_echo?
    attrs = content_attributes
    attrs.present? && attrs.with_indifferent_access[:external_echo].present?
  end
end

module FacebookEchoConversationCreationPatch
  def conversation_created(event)
    conversation, = extract_conversation_and_account(event)
    first_message = conversation.messages.reorder(:id).first
    return if first_message&.content_attributes&.with_indifferent_access&.dig(:external_echo).present?

    super
  end
end

Rails.application.config.to_prepare do
  Messages::NewMessageNotificationService.prepend(FacebookEchoNotificationPatch)
  Messages::Facebook::MessageBuilder.prepend(FacebookEchoConversationPatch)
  Message.prepend(FacebookEchoReopenPatch)
  NotificationListener.prepend(FacebookEchoConversationCreationPatch)
end

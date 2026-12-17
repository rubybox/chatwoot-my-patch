# frozen_string_literal: true

# ---------------------------------------------------------------------------
# Patch: ส่งรูป/ไฟล์หลายรายการผ่าน LINE ได้
#
# LINE Messaging API รับได้สูงสุด 5 message objects ต่อ 1 request
# (ข้อความ 1 + รูป 5 = 6 objects จะโดน error 400)
# และ Chatwoot เดิมจะส่ง attachment ที่ไม่ใช่รูป/วิดีโอเป็น nil ปนไปใน array
#
# patch นี้แบ่ง payload เป็นชุดละไม่เกิน 5 objects แล้ว push ต่อกัน
# ถ้าชุดไหนล้มเหลว จะ mark ข้อความว่า failed พร้อม error จาก LINE
# ---------------------------------------------------------------------------
module LineMultiAttachmentPatch
  MAX_MESSAGES_PER_PUSH = 5

  def perform_reply
    batches = payload_batches

    if batches.empty?
      Messages::StatusUpdateService.new(message, 'failed', 'No supported LINE message content').perform
      return
    end

    errors = batches.filter_map { |batch| push_batch(batch) }

    if errors.empty?
      Messages::StatusUpdateService.new(message, 'delivered').perform
    else
      Messages::StatusUpdateService.new(message, 'failed', errors.uniq.join('; ')).perform
    end
  end

  # คืน array ของชุดข้อความ ชุดละไม่เกิน MAX_MESSAGES_PER_PUSH
  def payload_batches
    payload = build_payload
    messages = payload.is_a?(Array) ? payload.compact : [payload].compact
    messages.each_slice(MAX_MESSAGES_PER_PUSH).to_a
  end

  private

  # ส่ง 1 ชุด คืน error message ถ้า LINE ตอบไม่ใช่ 200
  def push_batch(batch)
    response = channel.client.push_message(contact_inbox.source_id, batch)
    return if response.blank?
    return if response.code == '200'

    parsed_json = JSON.parse(response.body)
    external_error(parsed_json)
  rescue JSON::ParserError
    "LINE error (HTTP #{response&.code})"
  end
end

Rails.application.config.to_prepare do
  Line::SendOnLineService.prepend(LineMultiAttachmentPatch)
end

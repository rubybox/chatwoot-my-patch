# frozen_string_literal: true

# ---------------------------------------------------------------------------
# บันทึกข้อมูลว่าแชทนี้มาจากโฆษณา (หรือลิงก์ m.me) ตัวไหน
#
# Chatwoot 4.20.x ไม่รองรับ referral ของ Messenger เลย (ไม่มีโค้ดส่วนนี้)
# คลาสนี้จึงรับ referral ที่ดักได้จาก webhook แล้ว
#   1. เก็บลง conversation.custom_attributes (fb_ad_id / fb_ad_title / ฯลฯ)
#   2. ติด label "facebook-ads" เพื่อกรองดูย้อนหลัง
#   3. เขียน private note ไว้บนสุดของแชท ให้ agent เห็นทันที
# ---------------------------------------------------------------------------
class FacebookAdReferral
  LABEL = 'facebook-ads'

  def initialize(conversation:, inbox:, referral:)
    @conversation = conversation
    @inbox = inbox
    @referral = (referral || {}).to_h.with_indifferent_access
  end

  def perform
    return if @conversation.nil? || @referral.blank?
    return unless meaningful?
    return if already_captured?

    @conversation.update!(custom_attributes: merged_attributes)
    apply_label
    create_note
  rescue StandardError => e
    Rails.logger.warn("[FacebookAdReferral] #{e.class}: #{e.message}")
  end

  private

  def ad_id
    @referral[:ad_id].presence&.to_s
  end

  def ref
    @referral[:ref].presence&.to_s
  end

  def ad_title
    @referral.dig(:ads_context_data, :ad_title).presence&.to_s
  end

  def photo_url
    @referral.dig(:ads_context_data, :photo_url).presence&.to_s
  end

  def video_url
    @referral.dig(:ads_context_data, :video_url).presence&.to_s
  end

  def post_id
    @referral.dig(:ads_context_data, :post_id).presence&.to_s
  end

  def source
    @referral[:source].presence&.to_s
  end

  def meaningful?
    ad_id.present? || ref.present? || ad_title.present?
  end

  def captured_attributes
    (@conversation.custom_attributes || {}).to_h.with_indifferent_access
  end

  # กันการเขียนซ้ำเมื่อ webhook ส่ง referral เดิมมาหลายครั้ง
  def already_captured?
    existing = captured_attributes
    if ad_id.present?
      existing[:fb_ad_id].to_s == ad_id
    else
      existing[:fb_ad_ref].to_s.present? && existing[:fb_ad_ref].to_s == ref.to_s
    end
  end

  def merged_attributes
    captured_attributes.merge(
      'fb_ad_id' => ad_id,
      'fb_ad_ref' => ref,
      'fb_ad_title' => ad_title,
      'fb_ad_source' => source,
      'fb_ad_post_id' => post_id,
      'fb_ad_captured_at' => Time.current.iso8601
    ).compact
  end

  def apply_label
    @conversation.add_labels([LABEL])
  rescue StandardError => e
    Rails.logger.warn("[FacebookAdReferral] label failed: #{e.class}: #{e.message}")
  end

  def create_note
    photo = FacebookAdPhoto.fetch(photo_url)

    message = @conversation.messages.create!(
      account_id: @conversation.account_id,
      inbox_id: @conversation.inbox_id,
      message_type: :outgoing,
      private: true,
      content: note_content(photo_attached: photo.present?)
    )

    attach_photo(message, photo) if photo
    message
  end

  # แนบรูปโฆษณาเข้า private note เพื่อให้เห็นรูปได้เลยในแชท
  def attach_photo(message, photo)
    message.attachments.new(
      account_id: @conversation.account_id,
      file_type: :image,
      file: photo
    )
    message.save!
  rescue StandardError => e
    Rails.logger.warn("[FacebookAdReferral] attach photo failed: #{e.class}: #{e.message}")
  end

  def note_content(photo_attached: false)
    lines = ['**📣 ลูกค้ามาจากโฆษณา Facebook**', '']

    lines << "- **ชื่อโฆษณา:** #{ad_title}" if ad_title.present?
    lines << "- **Ad ID:** `#{ad_id}`" if ad_id.present?
    lines << "- **Ref:** `#{ref}`" if ref.present?
    lines << "- **Post ID:** `#{post_id}`" if post_id.present?
    lines << "- **ที่มา:** #{source_label}"
    lines << photo_note(photo_attached) if photo_url.present?
    lines << "- **วิดีโอ:** [เปิดวิดีโอ](#{video_url})" if video_url.present?

    lines.join("\n")
  end

  def photo_note(photo_attached)
    return '- **รูปโฆษณา:** แนบไว้ด้านล่าง' if photo_attached

    "- **รูปโฆษณา:** [เปิดรูป](#{photo_url})"
  end

  def source_label
    case source
    when 'ADS' then 'โฆษณา Facebook (Click to Messenger)'
    when 'SHORTLINK' then 'ลิงก์ m.me'
    else source.presence || 'ไม่ระบุ'
    end
  end
end

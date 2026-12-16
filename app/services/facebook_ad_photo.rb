# frozen_string_literal: true

# ---------------------------------------------------------------------------
# ดาวน์โหลดรูปโฆษณา (ads_context_data.photo_url) มาเก็บไว้ในเครื่อง
#
# ลิงก์รูปของ Facebook เป็น signed URL ที่หมดอายุ จึงต้องโหลดเก็บทันที
# แล้วแนบเข้า private note ในบทสนทนา ไม่งั้นทีมเปิดดูย้อนหลังจะเห็นรูปแตก
# ---------------------------------------------------------------------------
class FacebookAdPhoto
  MAX_BYTES = 10.megabytes
  TIMEOUT = 10
  USER_AGENT = 'Mozilla/5.0 (compatible; ThepBikeChatwoot/1.0)'

  CONTENT_TYPES = {
    'image/jpeg' => 'jpg',
    'image/jpg' => 'jpg',
    'image/png' => 'png',
    'image/webp' => 'webp',
    'image/gif' => 'gif'
  }.freeze

  def self.fetch(url)
    new(url).fetch
  end

  def initialize(url)
    @url = url.to_s
  end

  # คืนค่า hash พร้อมใช้กับ attachment หรือ nil ถ้าโหลดไม่ได้
  def fetch
    return if @url.blank? || !@url.start_with?('http')

    response = HTTParty.get(
      @url,
      timeout: TIMEOUT,
      follow_redirects: true,
      headers: { 'User-Agent' => USER_AGENT }
    )
    return unless response.success?

    body = response.body
    return if body.blank? || body.bytesize > MAX_BYTES

    content_type = detect_content_type(response.headers['content-type'], body)
    return if content_type.nil?

    {
      io: StringIO.new(body),
      filename: "facebook-ad.#{CONTENT_TYPES[content_type]}",
      content_type: content_type
    }
  rescue StandardError => e
    Rails.logger.warn("[FacebookAdPhoto] #{e.class}: #{e.message}")
    nil
  end

  private

  def detect_content_type(header, body)
    type = header.to_s.split(';').first.to_s.strip.downcase
    return type if CONTENT_TYPES.key?(type)

    sniff_content_type(body)
  end

  # fbcdn บางครั้งส่ง content-type มาเป็น application/octet-stream
  def sniff_content_type(body)
    bytes = body.byteslice(0, 12).to_s

    return 'image/jpeg' if bytes.start_with?("\xFF\xD8\xFF".b)
    return 'image/png' if bytes.start_with?("\x89PNG".b)
    return 'image/gif' if bytes.start_with?('GIF8')
    return 'image/webp' if bytes.start_with?('RIFF') && bytes.include?('WEBP')

    nil
  end
end

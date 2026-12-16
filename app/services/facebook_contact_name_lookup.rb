# frozen_string_literal: true

require 'json'
require 'net/http'
require 'uri'

# ---------------------------------------------------------------------------
# ดึงชื่อผู้ติดต่อ Facebook (Messenger) จาก Page Conversations API
#
# ทำไมต้องมี:
#   Chatwoot 4.20.x เรียก Graph API ที่ /<PSID>?fields=name,picture ซึ่งต้องใช้
#   สิทธิ์ business_asset_user_profile_access (ต้องผ่าน App Review + Business
#   Verification) ผลลัพธ์จึงว่าง แล้วตกไปใช้ชื่อสำรอง "John Doe"
#
#   Page Conversations API (/<page-id>/conversations) ใช้สิทธิ์ pages_messaging
#   ที่มีอยู่แล้ว และคืนชื่อจริงของผู้ร่วมบทสนทนามาให้
#
# หมายเหตุ: API นี้ไม่ให้รูปโปรไฟล์ — รูปยังต้องพึ่งสิทธิ์ข้างต้นเท่านั้น
# ---------------------------------------------------------------------------
class FacebookContactNameLookup
  GRAPH_VERSION = 'v21.0'
  PAGE_SIZE = 100
  MAX_PAGES = 10
  CACHE_TTL = 2.minutes

  class << self
    # คืนชื่อของ psid หรือ nil ถ้าไม่พบ
    def name_for(inbox, psid)
      return nil unless inbox&.facebook?

      channel = inbox.channel
      psid = psid.to_s
      return nil if psid.blank? || psid == channel.page_id.to_s

      cache_key = cache_key_for(channel)

      # ปกติบทสนทนาใหม่จะอยู่หน้าแรก (เรียงตาม updated_time)
      names = cached_participants(channel, cache_key, pages: 1)
      return names[psid] if names[psid].present?

      # ไม่พบ → อาจเก่ากว่า 100 บทสนทนาล่าสุด ล้าง cache แล้วค้นลึกขึ้น
      Rails.cache.delete(cache_key)
      cached_participants(channel, cache_key, pages: MAX_PAGES)[psid]
    end

    private

    def cache_key_for(channel)
      "fb_conversation_participants/#{channel.page_id}"
    end

    def cached_participants(channel, cache_key, pages:)
      Rails.cache.fetch(cache_key, expires_in: CACHE_TTL) do
        fetch_participants(channel, pages)
      end
    end

    def fetch_participants(channel, max_pages)
      page_id = channel.page_id.to_s
      url = build_url(channel, page_id)
      names = {}

      max_pages.times do
        data = get_json(url)
        break if data['error']

        Array(data['data']).each do |conversation|
          Array(conversation.dig('participants', 'data')).each do |participant|
            id = participant['id'].to_s
            name = participant['name'].to_s.strip
            next if id.empty? || id == page_id || name.empty?

            names[id] = name
          end
        end

        url = data.dig('paging', 'next').to_s
        break if url.empty?
      end

      names
    rescue StandardError => e
      Rails.logger.warn("[FacebookContactNameLookup] #{e.class}: #{e.message}")
      {}
    end

    def build_url(channel, page_id)
      token = URI.encode_www_form_component(channel.page_access_token.to_s)
      "https://graph.facebook.com/#{GRAPH_VERSION}/#{page_id}/conversations" \
        "?fields=participants&limit=#{PAGE_SIZE}&access_token=#{token}"
    end

    def get_json(url)
      uri = URI(url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
        http.get(uri.request_uri)
      end
      JSON.parse(response.body)
    end
  end
end

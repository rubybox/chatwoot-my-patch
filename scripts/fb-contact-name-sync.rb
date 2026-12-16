# frozen_string_literal: true

# ---------------------------------------------------------------------------
# ซิงก์ชื่อผู้ติดต่อ Facebook (Messenger) จาก Page Conversations API
#
# ทำไมต้องมี:
#   Chatwoot 4.20.x เรียก Graph API ที่ /<PSID>?fields=name,... ซึ่งต้องใช้สิทธิ์
#   business_asset_user_profile_access — แต่ Chatwoot ไม่ได้ขอสิทธิ์นี้ตอน login
#   ทำให้ผลลัพธ์ว่าง แล้วตกไปใช้ชื่อสำรอง "John Doe" (ดู message_builder.rb:136)
#
#   ทางออก: อ่านชื่อจาก /<page-id>/conversations?fields=participants
#   ซึ่งใช้สิทธิ์ pages_messaging ที่มีอยู่แล้ว
#
# รัน:
#   docker compose exec -T chatwoot bundle exec rails runner /tmp/fb-contact-name-sync.rb
#
# ปลอดภัย: เปลี่ยนชื่อเฉพาะรายที่ยังเป็น "John Doe" หรือชื่อว่างเท่านั้น
# ---------------------------------------------------------------------------

require 'net/http'
require 'json'
require 'uri'

API_BASE   = 'https://graph.facebook.com/v21.0'
MAX_PAGES  = 25
PLACEHOLDER = 'John Doe'

def http_get_json(url)
  uri = URI(url)
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
    http.get(uri.request_uri)
  end
  JSON.parse(res.body)
rescue StandardError => e
  { 'error' => { 'message' => "http: #{e.class}: #{e.message}" } }
end

def fetch_page_participant_names(page_id, token)
  names = {}
  url = "#{API_BASE}/#{page_id}/conversations?fields=participants,updated_time&limit=100"
  url += "&access_token=#{URI.encode_www_form_component(token)}"

  MAX_PAGES.times do
    data = http_get_json(url)

    if data['error']
      warn "  graph error: #{data['error']['message']}"
      break
    end

    Array(data['data']).each do |conv|
      Array(conv.dig('participants', 'data')).each do |participant|
        id = participant['id'].to_s
        name = participant['name'].to_s.strip
        next if id.empty? || id == page_id.to_s || name.empty?

        names[id] = name
      end
    end

    url = data.dig('paging', 'next')
    break if url.to_s.empty?
  end

  names
end

total_updated = 0
total_mapped  = 0

Channel::FacebookPage.find_each do |channel|
  page_id  = channel.page_id.to_s
  inbox    = channel.inbox
  next if inbox.nil?

  puts "PAGE #{page_id} #{inbox.name}"

  names = fetch_page_participant_names(page_id, channel.page_access_token)
  total_mapped += names.size
  puts "  participants mapped: #{names.size}"

  inbox.contact_inboxes.where.not(source_id: nil).find_each do |contact_inbox|
    name = names[contact_inbox.source_id.to_s]
    next if name.blank?

    contact = contact_inbox.contact
    next if contact.nil?
    next unless contact.name.blank? || contact.name == PLACEHOLDER

    begin
      contact.update!(name: name)
      total_updated += 1
      puts "  updated contact=#{contact.id} -> #{name.inspect}"
    rescue StandardError => e
      warn "  update failed contact=#{contact.id}: #{e.message}"
    end
  end
end

puts "DONE updated=#{total_updated} mapped=#{total_mapped} at=#{Time.now.utc.iso8601}"

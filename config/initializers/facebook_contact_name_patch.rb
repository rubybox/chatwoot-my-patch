# frozen_string_literal: true

# ---------------------------------------------------------------------------
# Patch: เติมชื่อผู้ติดต่อ Facebook แทนค่าเริ่มต้น "John Doe"
#
# Chatwoot 4.20.x สร้างชื่อผู้ติดต่อจาก Graph API /<PSID>?fields=name
# ซึ่งต้องใช้สิทธิ์ business_asset_user_profile_access (ต้องผ่าน App Review)
# เมื่อดึงไม่ได้จะตกไปใช้ "John Doe" (app/builders/messages/facebook/message_builder.rb)
#
# patch นี้เติมชื่อจาก FacebookContactNameLookup (Page Conversations API)
# เฉพาะตอนสร้างผู้ติดต่อใหม่ และไม่ทับชื่อที่ทีมแก้ไว้เอง
# ---------------------------------------------------------------------------
module FacebookContactNamePatch
  PLACEHOLDER_NAME = 'John Doe'

  def process_contact_params_result(result)
    params = super

    return params if @outgoing_echo
    return params if params[:name].present? && params[:name] != PLACEHOLDER_NAME
    return params if existing_contact_inbox?

    name = FacebookContactNameLookup.name_for(@inbox, @sender_id)
    params[:name] = name if name.present?

    params
  end

  private

  # มี contact_inbox อยู่แล้ว = builder จะไม่สร้างผู้ติดต่อใหม่ (ไม่มีการอัปเดตชื่อ)
  # งานซิงก์ชื่อย้อนหลังเป็นหน้าที่ของ scripts/fb-contact-name-sync.rb
  def existing_contact_inbox?
    @inbox.contact_inboxes.exists?(source_id: @sender_id)
  end
end

Rails.application.config.to_prepare do
  Messages::Facebook::MessageBuilder.prepend(FacebookContactNamePatch)
end

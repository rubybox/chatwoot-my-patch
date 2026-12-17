# Thep Bike Chatwoot patches

Standalone repository for the Facebook/Messenger customizations used by
Thep Bike's self-hosted Chatwoot inbox. It has no relation to any upstream
fork: nothing here can affect the Chatwoot upstream repository or its history.

Every patch is layered on top of stock Chatwoot with `Module#prepend` from an
initializer, so no core file is modified. Delete a file to disable its patch.

All patches target Chatwoot 4.20.x. Re-test them after upgrading, since they
hook into classes that Chatwoot may refactor.

## Contents

| Path | Purpose |
|---|---|
| `config/initializers/facebook_contact_name_patch.rb` | Fill the contact name from the Page Conversations API instead of the `John Doe` fallback. |
| `app/services/facebook_contact_name_lookup.rb` | Graph API lookup used by the name patch and the sync script. |
| `config/initializers/facebook_echo_patch.rb` | Keep replies sent from the Page / Meta Business Suite on the latest conversation and suppress duplicate notifications. |
| `config/initializers/facebook_ad_referral_patch.rb` | Capture Messenger `referral` data (ad or m.me link) from webhook events. |
| `app/jobs/webhooks/facebook_ad_referral_job.rb` | Handle referral-only events by finding or creating the contact and conversation. |
| `app/services/facebook_ad_referral.rb` | Store referral data on the conversation, add the `facebook-ads` label and post a private note. |
| `app/services/facebook_ad_photo.rb` | Download the ad image before the signed Facebook URL expires and attach it to the note. |
| `scripts/fb-contact-name-sync.rb` | Backfill contact names for existing conversations (run from cron). |
| `config/initializers/line_multi_attachment_patch.rb` | Split LINE pushes into batches of at most 5 message objects so several images can be sent at once. |
| `scripts/patch_vite_assets.sh` | Patch the prebuilt dashboard bundle so LINE and Facebook inboxes allow selecting multiple files. |

## 1. Contact names instead of `John Doe`

**Problem.** Chatwoot builds a Facebook contact name from
`GET /<PSID>?fields=name`, which requires the
`business_asset_user_profile_access` permission. Chatwoot does not request that
permission, so the call fails and the builder falls back to `John Doe`.

**Solution.** Read names from the Page Conversations API
(`/<page-id>/conversations?fields=participants`), which works with the
`pages_messaging` permission we already have.

The initializer prepends
`Messages::Facebook::MessageBuilder#process_contact_params_result` and fills the
name only when a new contact is created with a blank or placeholder name. The
sync script handles contacts created before the patch and only renames contacts
whose name is blank or `John Doe`, so names edited by the team are never
overwritten.

**Limitations.** Profile pictures are not available without App Review, so
Chatwoot shows initials instead.

## 2. Replies sent from the Page or Meta Business Suite

**Problem.** When the team replies from the Facebook Page or Meta Business
Suite, Meta sends a `message_echoes` event. Chatwoot stores it as an outgoing
message (`sender = nil`, `content_attributes['external_echo'] = true`) and
treats it as notifiable, so the assignee and participants get a notification
for a message the team sent themselves. If the conversation was resolved,
Chatwoot also opens a new conversation and notifies everyone about
`conversation_creation`.

**Solution.** `config/initializers/facebook_echo_patch.rb` prepends four
classes:

1. `Messages::NewMessageNotificationService` - skip notifications for
   `external_echo` messages.
2. `Messages::Facebook::MessageBuilder` - append echoes to the latest
   conversation of that contact even when it is resolved.
3. `Message#reopen_conversation` - reopen a resolved conversation after a page
   reply instead of creating a duplicate.
4. `NotificationListener#conversation_created` - do not announce a
   conversation that was created from an echo.

The echo still appears in Chatwoot; only duplicate notifications and duplicate
conversations are suppressed.

## 3. Messenger ad referrals

**Problem.** Chatwoot 4.20.x ignores the Messenger `referral` payload entirely,
so there is no way to tell which ad brought a customer in.

The referral patch reads `referral` from message, postback and standalone
events, registers the gem's `referral` event, and calls the service. The job
handles referral-only events (no message) by finding or creating the contact and
conversation first.

**Custom attributes stored on the conversation**

| Attribute | Meaning |
|---|---|
| `fb_ad_id` | Ad ID |
| `fb_ad_title` | Ad title (`ads_context_data.ad_title`) |
| `fb_ad_ref` | `ref` value from an m.me link |
| `fb_ad_source` | `ADS` for an ad, `SHORTLINK` for an m.me link |
| `fb_ad_post_id` | Post used for the ad |
| `fb_ad_captured_at` | Time the referral was captured |

The conversation also gets the `facebook-ads` label and a private note with the
ad details, so the team sees it at the top of the chat. Duplicate deliveries of
the same referral are ignored.

**Why the photo is downloaded.** Facebook's `photo_url` is a signed URL that
expires. Storing only the link means the note shows a broken image a few days
later, so the image is fetched immediately (max 10 MB, type sniffed from magic
bytes) and stored as an Active Storage attachment. If the download fails, the
note falls back to the link.

**Required Meta configuration.** The page must be subscribed to
`messaging_referrals`:

```bash
curl -X POST "https://graph.facebook.com/v21.0/<PAGE_ID>/subscribed_apps" \
  -d "subscribed_fields=messages,messaging_postbacks,message_deliveries,message_reads,message_echoes,messaging_referrals" \
  -d "access_token=<PAGE_TOKEN>"
```

Re-subscribe after reconnecting the page in Chatwoot, because the UI resets the
subscribed fields.

**Limitations**

- Referrals received before the patch was deployed cannot be recovered.
- Only Click-to-Messenger ads and m.me links with `ref` produce referrals.
- No extra permission or App Review is needed.

## 4. Sending several images at once

**Problem.** The reply box only allows multi-file selection for Email, Web
Widget, API, WhatsApp and Telegram inboxes (`enableMultipleFileUpload` in
`ReplyBox.vue`), so LINE and Facebook users have to attach images one by one.

**Solution.**

1. `scripts/patch_vite_assets.sh` patches the prebuilt bundle
   (`/app/public/vite/assets/dashboard-*.js`) to include `isALineChannel` and
   `isAFacebookInbox`, then renames it to `dashboard-multiupload-patch.js`
   because assets are cached for a year, and updates every reference.
2. `config/initializers/line_multi_attachment_patch.rb` splits the LINE push
   into batches of at most 5 message objects (the LINE API limit) and drops
   attachments LINE does not support instead of sending `nil` entries.

**Limits.** Chatwoot allows up to 15 files per message. LINE accepts only
images and videos; Messenger shows several attachments as consecutive
messages. If a Chatwoot upgrade changes the bundle structure, the build fails
loudly in `patch_vite_assets.sh` instead of silently skipping the patch.

## Deployment

Copy the files into the Chatwoot image on top of the pinned upstream version:

```dockerfile
FROM chatwoot/chatwoot:v4.20.3
COPY config/initializers/facebook_*.rb /app/config/initializers/
COPY app/services/facebook_*.rb /app/app/services/
COPY app/jobs/webhooks/facebook_ad_referral_job.rb /app/app/jobs/webhooks/
COPY config/initializers/line_multi_attachment_patch.rb /app/config/initializers/
COPY scripts/patch_vite_assets.sh /tmp/patch_vite_assets.sh
RUN sh /tmp/patch_vite_assets.sh && rm /tmp/patch_vite_assets.sh
```

Then rebuild and restart the web and worker containers:

```bash
docker compose build chatwoot
docker compose up -d chatwoot chatwoot-worker
```

The contact name backfill can be scheduled with cron inside the container:

```bash
docker compose exec -T chatwoot bundle exec rails runner /path/to/fb-contact-name-sync.rb
```

## Testing

1. Send a signed webhook (HMAC-SHA1 of the body with the app secret in
   `X-Hub-Signature`) containing `entry[0].messaging[0].referral`, then check the
   conversation for the label, the note and the attached image.
2. Send a `message_echoes` event and confirm no notification is created.
3. Write to the page from a new user and confirm the contact gets a real name,
   not `John Doe`.

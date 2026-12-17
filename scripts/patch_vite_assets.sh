#!/bin/sh
# ---------------------------------------------------------------------------
# เปิดให้เลือกไฟล์หลายไฟล์พร้อมกันใน LINE และ Facebook inbox
#
# Chatwoot เปิด multiple ให้เฉพาะ Email, Web Widget, API, WhatsApp, Telegram
# ทำให้ช่อง LINE / Facebook เลือกได้ทีละไฟล์ (ต้องกดแนบซ้ำทีละรูป)
#
# patch นี้แก้ bundle ที่ build แล้ว (ไม่มี node_modules ใน production image)
# โดยเพิ่ม isALineChannel / isAFacebookInbox ใน computed enableMultipleFileUpload
# แล้วเปลี่ยนชื่อไฟล์เพื่อกัน browser cache (asset ถูก cache 1 ปี)
#
# ถ้า Chatwoot อัปเวอร์ชันแล้วโครงสร้าง bundle เปลี่ยน สคริปต์นี้จะ fail
# เพื่อให้เห็นตอน build ไม่ใช่ปล่อยผ่านเงียบ ๆ
# ---------------------------------------------------------------------------
set -eu

cd /app/public/vite/assets

DASH=$(ls dashboard-*.js | grep -v '\.map$' | head -n 1)
[ -n "$DASH" ] || { echo "patch_vite_assets: dashboard chunk not found"; exit 1; }

BEFORE='enableMultipleFileUpload(){return this.isAnEmailChannel||this.isAWebWidgetInbox||this.isAPIInbox||this.isAWhatsAppChannel||this.isATelegramChannel}'
AFTER='enableMultipleFileUpload(){return this.isAnEmailChannel||this.isAWebWidgetInbox||this.isAPIInbox||this.isAWhatsAppChannel||this.isATelegramChannel||this.isALineChannel||this.isAFacebookInbox}'

grep -qF "$BEFORE" "$DASH"
sed -i "s#${BEFORE}#${AFTER}#" "$DASH"
grep -qF "$AFTER" "$DASH"

NEW="dashboard-multiupload-patch.js"
mv "$DASH" "$NEW"
if [ -f "$DASH.map" ]; then
  mv "$DASH.map" "$NEW.map"
fi

for f in *.js *.map; do
  [ -f "$f" ] || continue
  sed -i "s#${DASH}#${NEW}#g" "$f"
done

# Vite manifest (ใช้ตอน Rails render หน้า dashboard)
MANIFEST="../.vite/manifest.json"
if [ -f "$MANIFEST" ]; then
  sed -i "s#${DASH}#${NEW}#g" "$MANIFEST"
fi

for f in *.js *.map; do
  [ -f "$f" ] || continue
  if grep -qF "$DASH" "$f"; then
    echo "patch_vite_assets: stale reference to $DASH in $f"
    exit 1
  fi
done

if [ -f "$MANIFEST" ] && grep -qF "$DASH" "$MANIFEST"; then
  echo "patch_vite_assets: stale reference to $DASH in $MANIFEST"
  exit 1
fi

echo "patch_vite_assets: patched $NEW"

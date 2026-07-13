#!/usr/bin/env bash
# Stop CRM on VPS and remove app folder (keeps .env.production backup).
#
# Usage on VPS:
#   sudo bash scripts/vps-wipe-crm.sh
#
# Optional: also drop MongoDB database "crm"
#   WIPE_MONGO=1 sudo bash scripts/vps-wipe-crm.sh

set -euo pipefail

APP_DIR="${APP_DIR:-/var/www/crm}"
PM2_NAME="${PM2_NAME:-crm}"
BACKUP_ENV="/tmp/crm.env.production.bak.$(date +%s)"

echo "==> Stop PM2 process: $PM2_NAME"
pm2 delete "$PM2_NAME" 2>/dev/null || true
pm2 save 2>/dev/null || true

if [[ -f "$APP_DIR/.env.production" ]]; then
  cp "$APP_DIR/.env.production" "$BACKUP_ENV"
  echo "==> Backed up .env.production to $BACKUP_ENV"
fi

if [[ -d "$APP_DIR" ]]; then
  echo "==> Removing $APP_DIR"
  rm -rf "$APP_DIR"
fi

mkdir -p "$APP_DIR"

if [[ -f "$BACKUP_ENV" ]]; then
  cp "$BACKUP_ENV" "$APP_DIR/.env.production"
  echo "==> Restored .env.production into fresh folder"
fi

if [[ "${WIPE_MONGO:-0}" == "1" ]] && command -v mongosh >/dev/null 2>&1; then
  echo "==> Dropping MongoDB database: crm"
  mongosh "mongodb://127.0.0.1:27017/crm" --quiet --eval 'db.dropDatabase()'
fi

echo ""
echo "Done. Next: bash scripts/vps-deploy.sh  (or scripts/vps-fresh-install.sh)"

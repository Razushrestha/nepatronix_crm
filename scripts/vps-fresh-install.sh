#!/usr/bin/env bash
# Fresh CRM install on VPS (port 3005 by default).
#
# Prerequisites: Node 20+, PM2, MongoDB, git, ufw allow 3005/tcp
#
# Usage:
#   sudo bash scripts/vps-fresh-install.sh
#   — or full deploy with MongoDB check:
#   sudo bash scripts/vps-deploy.sh
#
# After install, open: http://YOUR_SERVER_IP:3005/login
# Default admin: admin@etg.com / Admin@123

set -euo pipefail

APP_DIR="${APP_DIR:-/var/www/crm}"
PM2_NAME="${PM2_NAME:-crm}"
CRM_REPO="${CRM_REPO:-https://github.com/Razushrestha/nepatronix_crm.git}"
CRM_BRANCH="${CRM_BRANCH:-main}"
SERVER_IP="${SERVER_IP:-$(curl -4 -s ifconfig.me 2>/dev/null || echo "127.0.0.1")}"

mkdir -p "$APP_DIR"
cd "$APP_DIR"

if [[ ! -d .git ]]; then
  echo "==> Clone $CRM_REPO"
  git clone "$CRM_REPO" .
else
  echo "==> git pull"
  git pull origin "$CRM_BRANCH"
fi

if [[ ! -f .env.production ]]; then
  echo "==> Create .env.production from example"
  cp .env.production.example .env.production
  NEXTAUTH_SECRET="$(openssl rand -base64 32)"
  CRON_SECRET="$(openssl rand -hex 16)"
  sed -i "s|generate-with-openssl-rand-base64-32|$NEXTAUTH_SECRET|" .env.production
  sed -i "s|your-cron-secret-here|$CRON_SECRET|" .env.production
  sed -i "s|mongodb://crmuser:YOUR_PASSWORD@127.0.0.1:27017/crm?authSource=crm|mongodb://127.0.0.1:27017/crm|" .env.production
  sed -i "s|http://YOUR_SERVER_IP:3005|http://${SERVER_IP}:3005|" .env.production
  echo ""
  echo "EDIT REQUIRED: nano $APP_DIR/.env.production"
  echo "  - Set BLOB_READ_WRITE_TOKEN if you use file uploads"
  echo "  - Set SMTP_* if you need email"
fi

# Ensure NEXTAUTH_URL matches PORT 3005 when using IP deploy
if ! grep -q '^PORT=' .env.production; then
  echo "PORT=3005" >> .env.production
fi
if ! grep -q '^AUTH_TRUST_HOST=' .env.production; then
  echo "AUTH_TRUST_HOST=true" >> .env.production
fi
if ! grep -q '^DISABLE_DISTRIBUTED_RATE_LIMIT=' .env.production; then
  echo "DISABLE_DISTRIBUTED_RATE_LIMIT=true" >> .env.production
fi

echo "==> npm ci"
npm ci

echo "==> MongoDB ping"
mongosh "mongodb://127.0.0.1:27017/crm" --quiet --eval 'db.runCommand({ping:1})' || {
  echo "MongoDB not reachable at mongodb://127.0.0.1:27017/crm"
  exit 1
}

echo "==> Create admin user"
npx tsx --env-file=.env.production scripts/reset-admin-password.ts

echo "==> Build"
npm run build

echo "==> PM2 start"
pm2 delete "$PM2_NAME" 2>/dev/null || true
pm2 start ecosystem.config.cjs
pm2 save

echo ""
echo "============================================"
echo " CRM installed on port 3005"
echo " URL:  http://${SERVER_IP}:3005/login"
echo " User: admin@etg.com"
echo " Pass: Admin@123"
echo ""
echo " NEXTAUTH_URL=$(grep '^NEXTAUTH_URL=' .env.production | cut -d= -f2-)"
echo " Test: npx tsx --env-file=.env.production scripts/test-auth.ts"
echo "============================================"

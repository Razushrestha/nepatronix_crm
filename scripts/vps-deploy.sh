#!/usr/bin/env bash
# Full VPS deploy: MongoDB + Nepatronix CRM on port 3005
#
# Repo: https://github.com/Razushrestha/nepatronix_crm
#
# Usage (on VPS as root or sudo):
#   curl -fsSL https://raw.githubusercontent.com/Razushrestha/nepatronix_crm/main/scripts/vps-deploy.sh | bash
#   — or after clone:
#   sudo bash scripts/vps-deploy.sh
#
# Options (env vars):
#   CRM_REPO     default https://github.com/Razushrestha/nepatronix_crm.git
#   APP_DIR      default /var/www/crm
#   SERVER_IP    auto-detected; used for NEXTAUTH_URL
#   INSTALL_MONGO=1   install MongoDB if missing (Ubuntu/Debian)
#   WIPE_APP=1        remove /var/www/crm before clone (keeps nothing)
#   WIPE_MONGO=1      drop crm database before install

set -euo pipefail

APP_DIR="${APP_DIR:-/var/www/crm}"
PM2_NAME="${PM2_NAME:-crm}"
CRM_REPO="${CRM_REPO:-https://github.com/Razushrestha/nepatronix_crm.git}"
CRM_BRANCH="${CRM_BRANCH:-main}"
PORT="${PORT:-3005}"
SERVER_IP="${SERVER_IP:-$(curl -4 -s ifconfig.me 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}' || echo "127.0.0.1")}"

echo "============================================"
echo " Nepatronix CRM deploy"
echo " Repo:     $CRM_REPO"
echo " App dir:  $APP_DIR"
echo " Port:     $PORT"
echo " Server:   $SERVER_IP"
echo "============================================"

ensure_mongosh() {
  command -v mongosh >/dev/null 2>&1
}

mongo_ping() {
  mongosh "mongodb://127.0.0.1:27017/crm" --quiet --eval 'db.runCommand({ping:1})' >/dev/null 2>&1
}

ensure_mongodb() {
  if mongo_ping; then
    echo "==> MongoDB OK (database: crm)"
    return 0
  fi

  echo "==> MongoDB not responding — trying to start mongod"
  if command -v systemctl >/dev/null 2>&1; then
    systemctl start mongod 2>/dev/null || systemctl start mongodb 2>/dev/null || true
    sleep 2
  fi

  if mongo_ping; then
    echo "==> MongoDB started"
    return 0
  fi

  if [[ "${INSTALL_MONGO:-0}" == "1" ]]; then
    echo "==> Installing MongoDB (Ubuntu/Debian)"
    apt-get update -qq
    apt-get install -y gnupg curl ca-certificates
    curl -fsSL https://www.mongodb.org/static/pgp/server-7.0.asc | gpg -o /usr/share/keyrings/mongodb-server-7.0.gpg --dearmor
    echo "deb [ signed-by=/usr/share/keyrings/mongodb-server-7.0.gpg ] https://repo.mongodb.org/apt/ubuntu jammy/mongodb-org/7.0 multiverse" \
      > /etc/apt/sources.list.d/mongodb-org-7.0.list
    apt-get update -qq
    apt-get install -y mongodb-org
    systemctl enable --now mongod
    sleep 3
  fi

  if ! mongo_ping; then
    echo ""
    echo "ERROR: MongoDB is not running at mongodb://127.0.0.1:27017"
    echo "Install manually, then re-run:"
    echo "  INSTALL_MONGO=1 sudo bash scripts/vps-deploy.sh"
    echo "Or on Ubuntu: sudo apt install mongodb-org && sudo systemctl start mongod"
    exit 1
  fi
  echo "==> MongoDB ready"
}

ensure_node() {
  if ! command -v node >/dev/null 2>&1; then
    echo "ERROR: Node.js not found. Install Node 20+ first."
    echo "  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -"
    echo "  apt-get install -y nodejs"
    exit 1
  fi
  local major
  major="$(node -p "process.versions.node.split('.')[0]")"
  if [[ "$major" -lt 18 ]]; then
    echo "ERROR: Node $major is too old. Use Node 20+."
    exit 1
  fi
  echo "==> Node $(node -v)"
}

ensure_pm2() {
  if ! command -v pm2 >/dev/null 2>&1; then
    echo "==> Installing PM2"
    npm install -g pm2
  fi
}

open_firewall() {
  if command -v ufw >/dev/null 2>&1; then
    ufw allow "${PORT}/tcp" 2>/dev/null || true
    echo "==> Firewall: allowed port $PORT/tcp"
  fi
}

if [[ "${WIPE_MONGO:-0}" == "1" ]] && ensure_mongosh; then
  echo "==> Dropping MongoDB database: crm"
  mongosh "mongodb://127.0.0.1:27017/crm" --quiet --eval 'db.dropDatabase()' || true
fi

if [[ "${WIPE_APP:-0}" == "1" ]]; then
  echo "==> Removing $APP_DIR"
  pm2 delete "$PM2_NAME" 2>/dev/null || true
  rm -rf "$APP_DIR"
fi

ensure_mongodb
ensure_node
ensure_pm2
open_firewall

mkdir -p "$APP_DIR"
cd "$APP_DIR"

if [[ ! -d .git ]]; then
  echo "==> Clone $CRM_REPO"
  git clone -b "$CRM_BRANCH" "$CRM_REPO" .
else
  echo "==> git pull"
  git fetch origin "$CRM_BRANCH"
  git checkout "$CRM_BRANCH"
  git pull origin "$CRM_BRANCH"
fi

if [[ ! -f .env.production ]]; then
  echo "==> Create .env.production"
  cp .env.production.example .env.production
  NEXTAUTH_SECRET="$(openssl rand -base64 32)"
  CRON_SECRET="$(openssl rand -hex 16)"
  sed -i "s|generate-with-openssl-rand-base64-32|$NEXTAUTH_SECRET|" .env.production
  sed -i "s|your-cron-secret-here|$CRON_SECRET|" .env.production
  sed -i "s|http://YOUR_SERVER_IP:${PORT}|http://${SERVER_IP}:${PORT}|" .env.production
fi

grep -q '^MONGODB_URI=' .env.production || echo "MONGODB_URI=mongodb://127.0.0.1:27017/crm" >> .env.production
grep -q '^PORT=' .env.production || echo "PORT=${PORT}" >> .env.production
grep -q '^AUTH_TRUST_HOST=' .env.production || echo "AUTH_TRUST_HOST=true" >> .env.production
grep -q '^DISABLE_DISTRIBUTED_RATE_LIMIT=' .env.production || echo "DISABLE_DISTRIBUTED_RATE_LIMIT=true" >> .env.production

# NEXTAUTH_URL must match browser URL exactly (IP + port)
if grep -q '^NEXTAUTH_URL=' .env.production; then
  sed -i "s|^NEXTAUTH_URL=.*|NEXTAUTH_URL=http://${SERVER_IP}:${PORT}|" .env.production
else
  echo "NEXTAUTH_URL=http://${SERVER_IP}:${PORT}" >> .env.production
fi

echo "==> npm ci"
npm ci

echo "==> Seed admin user + branch"
npx tsx --env-file=.env.production scripts/reset-admin-password.ts

echo "==> Build"
npm run build

echo "==> PM2 start on port $PORT"
pm2 delete "$PM2_NAME" 2>/dev/null || true
pm2 start ecosystem.config.cjs
pm2 save

echo ""
echo "============================================"
echo " DEPLOY COMPLETE"
echo " URL:  http://${SERVER_IP}:${PORT}/login"
echo " User: admin@etg.com"
echo " Pass: Admin@123"
echo ""
echo " MONGODB_URI=$(grep '^MONGODB_URI=' .env.production | cut -d= -f2-)"
echo " NEXTAUTH_URL=$(grep '^NEXTAUTH_URL=' .env.production | cut -d= -f2-)"
echo ""
echo " Verify: npx tsx --env-file=.env.production scripts/test-auth.ts"
echo " Logs:   pm2 logs $PM2_NAME --lines 30"
echo "============================================"

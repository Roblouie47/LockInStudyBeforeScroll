#!/usr/bin/env bash
set -euo pipefail

cd backend/referral_coupon_service || true

if [ -f package-lock.json ]; then
  npm ci
else
  npm install
fi

echo "=== NODE VERSION ==="
node -v

echo "=== NPM VERSION ==="
npm -v

echo "=== service root pwd ==="
pwd

echo "=== list package.json in service root ==="
ls -la package.json || true
cat package.json || true

echo "=== google-auth-library files ==="
ls -la node_modules/google-auth-library || ls -la /opt/render/project/src/node_modules/google-auth-library || true

echo "=== package.json content for google-auth-library ==="
cat node_modules/google-auth-library/package.json || cat /opt/render/project/src/node_modules/google-auth-library/package.json || true

echo "=== show main and exports fields ==="
node -e "const p=require('./node_modules/google-auth-library/package.json'); console.log('main:',p.main); console.log('exports:',p.exports||'none');" || true

echo "=== quick import test ==="
node -e "import('google-auth-library').then(()=>console.log('IMPORT OK')).catch(e=>{console.error('IMPORT ERROR:'); console.error(e); process.exit(1)})" || true

npm run build || true

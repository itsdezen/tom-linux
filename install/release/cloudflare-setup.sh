#!/bin/bash
# One-time Cloudflare setup for Tom's static release origin.
# Requires an authenticated `wrangler` (wrangler login or CLOUDFLARE_API_TOKEN
# + CLOUDFLARE_ACCOUNT_ID).
# Usage: CLOUDFLARE_R2_BUCKET=tom-release TOM_RELEASE_DOMAIN=tom.example.com \
#        CLOUDFLARE_ZONE_ID=... install/release/cloudflare-setup.sh
set -euo pipefail

bucket=${CLOUDFLARE_R2_BUCKET:-tom-release}
domain=${TOM_RELEASE_DOMAIN:?set TOM_RELEASE_DOMAIN to the public hostname, e.g. tom.example.com}
zone=${CLOUDFLARE_ZONE_ID:-}
min_tls=${TOM_RELEASE_MIN_TLS:-1.2}

if ! command -v wrangler >/dev/null 2>&1; then
  echo "cloudflare-setup: wrangler not found in PATH" >&2
  exit 1
fi

if ! wrangler whoami >/dev/null 2>&1; then
  echo "cloudflare-setup: wrangler is not authenticated; run: wrangler login --device --browser=false" >&2
  exit 1
fi

if [[ $(wrangler r2 bucket list 2>/dev/null || true) =~ (^|[[:space:]]|│)$bucket([[:space:]]|$|│) ]]; then
  echo "bucket $bucket already exists"
else
  wrangler r2 bucket create "$bucket"
fi

if [[ $(wrangler r2 bucket domain list "$bucket" 2>/dev/null || true) == *"$domain"* ]]; then
  echo "custom domain $domain already connected to $bucket"
else
  if [[ -z $zone ]]; then
    echo "cloudflare-setup: CLOUDFLARE_ZONE_ID is required to add custom domain $domain" >&2
    exit 1
  fi
  wrangler r2 bucket domain add "$bucket" --domain "$domain" --zone-id "$zone" --min-tls "$min_tls" -y
fi
echo "Cloudflare release origin ready: bucket=$bucket domain=$domain"

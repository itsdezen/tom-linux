#!/bin/bash
# Deploy the static site + signed Tom repository to Cloudflare Pages.
# Usage: ci-deploy-pages.sh DIST_DIR [PROJECT]
# Requires wrangler auth (wrangler login or CLOUDFLARE_API_TOKEN + ACCOUNT_ID).
set -euo pipefail

DIST=${1:?usage: ci-deploy-pages.sh DIST_DIR [PROJECT]}
PROJECT=${2:-tom-release}
command -v wrangler >/dev/null 2>&1 || { echo "ci-deploy-pages: wrangler not found" >&2; exit 1; }
wrangler pages deploy "$DIST" --project-name "$PROJECT" --branch main --commit-dirty=true

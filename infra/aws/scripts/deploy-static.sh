#!/usr/bin/env bash
# Upload the web app (web/build/client) and the Storybook (web/storybook-static)
# to their S3 buckets with the Cache-Control web/firebase.json gives Firebase
# Hosting, then invalidate both CloudFront distributions:
#   - /assets/** (content-hashed): public, max-age=31536000, immutable;
#   - everything else (index.html, sw.js, manifest.webmanifest, ...): no-cache.
# The security headers, the SPA rewrite and the Storybook's X-Robots-Tag come
# from CloudFront (infra/aws/cloudfront.tf).
#
# Usage: deploy-static.sh   (from the repository root)
# Environment: the deploy role's session as AWS_ACCESS_KEY_ID /
# AWS_SECRET_ACCESS_KEY / AWS_SESSION_TOKEN with AWS_REGION, and from apply.sh:
# API_URL (the web build must have used it as VITE_API_BASE_URL), WEB_BUCKET,
# STORYBOOK_BUCKET, WEB_DISTRIBUTION_ID, STORYBOOK_DISTRIBUTION_ID.
set -euo pipefail

: "${API_URL:?API_URL is not set (scripts/apply.sh exports it)}"
: "${WEB_BUCKET:?WEB_BUCKET is not set (scripts/apply.sh exports it)}"
: "${STORYBOOK_BUCKET:?STORYBOOK_BUCKET is not set (scripts/apply.sh exports it)}"
: "${WEB_DISTRIBUTION_ID:?WEB_DISTRIBUTION_ID is not set (scripts/apply.sh exports it)}"
: "${STORYBOOK_DISTRIBUTION_ID:?STORYBOOK_DISTRIBUTION_ID is not set (scripts/apply.sh exports it)}"

fail() {
  echo "::error title=Static sites not deployed::$*"
  exit 1
}

web=web/build/client
if [[ ! -f $web/index.html ]]; then
  fail "$web/index.html is missing; build the web app first (VITE_API_BASE_URL=\$API_URL pnpm turbo run build --filter=web)."
fi
# The bundle must call the gateway's public origin. (It always contains the
# http://localhost:4000 fallback of web/src/lib/env.ts, so only the presence of
# API_URL is checked.)
if ! grep -rqsF "$API_URL" "$web/assets"; then
  fail "the built bundle does not contain $API_URL; build it with VITE_API_BASE_URL=$API_URL."
fi

storybook=web/storybook-static
if [[ ! -f $storybook/index.html || ! -f $storybook/iframe.html || ! -f $storybook/index.json ]]; then
  fail "$storybook is incomplete; build the Storybook first (pnpm turbo run build-storybook --filter=web)."
fi
# Stories use fixtures only and never call the gateway.
api_host=${API_URL#*://}
api_host=${api_host%%/*}
if grep -rqsF "$api_host" "$storybook"; then
  fail "the Storybook build names the gateway's host $api_host; stories must not call the gateway."
fi

# upload DIR BUCKET: hashed assets first, so a page never names an asset that
# isn't there yet; then the rest, deleting what the release no longer has.
upload() {
  local dir=$1 bucket=$2
  if [[ -d $dir/assets ]]; then
    aws s3 sync "$dir/assets" "s3://$bucket/assets" --only-show-errors \
      --cache-control "public, max-age=31536000, immutable"
  fi
  aws s3 sync "$dir" "s3://$bucket" --only-show-errors --delete \
    --exclude "assets/*" --exclude ".*" --exclude "*/.*" \
    --cache-control "no-cache"
  # Old hashed assets are kept for pages and service workers still holding
  # the previous release; the sync above never deletes under assets/.
}

upload "$web" "$WEB_BUCKET"
# S3 guesses no type for .webmanifest; the PWA install needs it.
if [[ -f $web/manifest.webmanifest ]]; then
  aws s3 cp "$web/manifest.webmanifest" "s3://$WEB_BUCKET/manifest.webmanifest" --only-show-errors \
    --cache-control "no-cache" --content-type "application/manifest+json"
fi
upload "$storybook" "$STORYBOOK_BUCKET"

# Pages are no-cache, so CloudFront revalidates them within a second anyway;
# the invalidation makes the release visible at once.
for distribution in "$WEB_DISTRIBUTION_ID" "$STORYBOOK_DISTRIBUTION_ID"; do
  aws cloudfront create-invalidation --distribution-id "$distribution" --paths "/*" \
    --query 'Invalidation.Id' --output text
done

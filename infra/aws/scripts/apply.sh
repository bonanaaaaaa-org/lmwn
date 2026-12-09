#!/usr/bin/env bash
# Plan and apply infra/aws, then export the outputs the later deploy steps need
# to $GITHUB_ENV (API_URL, WEB_URL, STORYBOOK_URL, WEB_CLOUDFRONT_URL,
# WEB_BUCKET, STORYBOOK_BUCKET, WEB_DISTRIBUTION_ID, STORYBOOK_DISTRIBUTION_ID),
# so they need no state access themselves. None of them is secret.
#
# Usage: apply.sh <terraform-dir> <var-file relative to it>
# Run after infra/scripts/backend-init.sh and build-image.sh, with the R2 key
# pair as AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (state), the deploy role's
# session as TF_VAR_aws_*, CLOUDFLARE_API_TOKEN, TF_VAR_region and
# TF_VAR_api_image. The session variables are ephemeral: Terraform reads them
# again for the apply and never writes them to the saved plan.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <terraform-dir> <var-file>" >&2
  exit 2
fi
tf_dir=$1
var_file=$2

# The saved plan is private to this runner and removed on exit.
umask 077
plan=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/tfplan.XXXXXX")
trap 'rm -f "$plan"' EXIT

terraform -chdir="$tf_dir" plan -input=false -lock-timeout=5m -no-color \
  -var-file="$var_file" -out="$plan"
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  {
    echo "### Terraform changes (infra/aws, $var_file)"
    echo '```'
    terraform -chdir="$tf_dir" show -json "$plan" |
      jq -r '[.resource_changes[]? | select(.change.actions != ["no-op"])] |
        if length == 0 then "No changes." else .[] | "\(.change.actions | join(",")) \(.address)" end'
    echo '```'
  } >>"$GITHUB_STEP_SUMMARY"
fi
terraform -chdir="$tf_dir" apply -input=false -lock-timeout=5m -no-color "$plan"

out=${GITHUB_ENV:-/dev/stdout}
# One NAME=value line per output; values never contain a newline, which would
# break $GITHUB_ENV's format.
terraform -chdir="$tf_dir" output -json | jq -r '
  {
    API_URL: .api_url.value,
    WEB_URL: .web_url.value,
    STORYBOOK_URL: .storybook_url.value,
    WEB_CLOUDFRONT_URL: .web_cloudfront_url.value,
    WEB_BUCKET: .web_bucket.value,
    STORYBOOK_BUCKET: .storybook_bucket.value,
    WEB_DISTRIBUTION_ID: .web_distribution_id.value,
    STORYBOOK_DISTRIBUTION_ID: .storybook_distribution_id.value
  }
  | to_entries[]
  | (if .value == null then "" else .value end | tostring | gsub("[\r\n]"; "")) as $v
  | "\(.key)=\($v)"
' >>"$out"

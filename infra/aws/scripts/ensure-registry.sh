#!/usr/bin/env bash
# Make sure the ECR repository exists before the deploy job pushes the image to
# it. On the first deploy this creates it; after that it changes nothing. The
# full plan and apply (apply.sh) follow the push, because the Lambda function
# needs the image to exist.
#
# Usage: ensure-registry.sh <terraform-dir> <var-file relative to it>
# Run after infra/scripts/backend-init.sh, with the R2 key pair as
# AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (state), the deploy role's session
# as TF_VAR_aws_access_key_id / TF_VAR_aws_secret_access_key /
# TF_VAR_aws_session_token, TF_VAR_region and TF_VAR_api_image.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <terraform-dir> <var-file>" >&2
  exit 2
fi
tf_dir=$1
var_file=$2

# -target is Terraform's tool for exactly this bootstrap step; the next apply
# plans everything. CLOUDFLARE_API_TOKEN isn't needed here, but the provider
# still configures, so give it a placeholder when the step has none.
CLOUDFLARE_API_TOKEN=${CLOUDFLARE_API_TOKEN:-unused-by-a-targeted-apply} \
  terraform -chdir="$tf_dir" apply -input=false -lock-timeout=5m -no-color -auto-approve \
  -var-file="$var_file" \
  -target=aws_ecr_repository.api \
  -target=aws_ecr_lifecycle_policy.api

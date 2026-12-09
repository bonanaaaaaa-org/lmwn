#!/usr/bin/env bash
# Build and push the image the Lambda function runs (api-gateway/lambda.Dockerfile),
# tagged with the commit, to TF_VAR_api_image. An image whose tag is already in
# ECR (a re-run of the same commit) is not rebuilt, so the re-run's plan sees
# the same image and changes nothing. (The repository's tags are immutable, so
# a rebuild could not be pushed anyway.)
#
# Usage: build-image.sh   (from the repository root)
# Environment: TF_VAR_api_image, GITHUB_SHA, and the deploy role's session as
# AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_SESSION_TOKEN with AWS_REGION.
set -euo pipefail

for name in TF_VAR_api_image GITHUB_SHA AWS_REGION; do
  if [[ -z ${!name:-} ]]; then
    echo "build-image: $name is not set" >&2
    exit 2
  fi
done
image=${TF_VAR_api_image:-}

# <account>.dkr.ecr.<region>.amazonaws.com/<repository>:<tag>
registry=${image%%/*}
repository=${image#*/}
repository=${repository%:*}
tag=${image##*:}

aws ecr get-login-password --region "$AWS_REGION" |
  docker login --username AWS --password-stdin "$registry"

if aws ecr describe-images --region "$AWS_REGION" --repository-name "$repository" \
  --image-ids "imageTag=$tag" >/dev/null 2>&1; then
  echo "$image is already in ECR; not rebuilt."
else
  # Lambda runs x86_64 here (the data server's mongod has no arm64 build), as
  # do the CI runners; a Mac may be arm64. Without provenance the push is one
  # plain image manifest, which Lambda accepts.
  docker buildx build --pull --push --provenance=false \
    --platform linux/amd64 \
    --label "org.opencontainers.image.revision=$GITHUB_SHA" \
    --label "org.opencontainers.image.source=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}" \
    -f api-gateway/lambda.Dockerfile -t "$image" .
fi

if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  {
    echo "### Image"
    echo "- \`$image\`"
  } >>"$GITHUB_STEP_SUMMARY"
fi

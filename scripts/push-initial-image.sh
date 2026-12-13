#!/usr/bin/env bash
# Build and push the first image (v1) before the service exists.
# Usage: scripts/push-initial-image.sh <ecr-repository-url> [aws-profile]
set -euo pipefail
repo="${1:?ECR repository URL}"
profile="${2:-${AWS_PROFILE:-default}}"
registry="${repo%%/*}"
region="$(echo "$registry" | cut -d. -f4)"

aws ecr get-login-password --region "$region" --profile "$profile" \
  | docker login --username AWS --password-stdin "$registry"
docker build --platform linux/arm64 --build-arg VERSION=v1 -t "$repo:v1" "$(dirname "$0")/../app"
docker push "$repo:v1"
echo "pushed $repo:v1"

#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$PROJECT_DIR/.env"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  source "$ENV_FILE"
  set +a
fi

REGION="${AWS_REGION:-ap-south-1}"
ROLE_NAME="${LAMBDA_ROLE_NAME:-ssa-lambda-role}"
: "${S3_BUCKET:?Set S3_BUCKET in .env or the environment}"

CALLER_ACCOUNT_ID="$(aws sts get-caller-identity \
  --query Account \
  --output text \
  --region "$REGION")"

if [[ -n "${AWS_ACCOUNT_ID:-}" && "$AWS_ACCOUNT_ID" != "$CALLER_ACCOUNT_ID" ]]; then
  echo "AWS_ACCOUNT_ID does not match the account for the configured AWS credentials." >&2
  exit 1
fi

ROLE_ARN="arn:aws:iam::${CALLER_ACCOUNT_ID}:role/${ROLE_NAME}"

deploy_lambda() {
  local NAME="$1"
  local ZIP="$SCRIPT_DIR/$2"

  echo "Deploying $NAME..."

  if [[ ! -f "$ZIP" ]]; then
    echo "Missing deployment package: $ZIP" >&2
    exit 1
  fi

  # Check if exists — update or create
  if aws lambda get-function --function-name "$NAME" --region "$REGION" >/dev/null 2>&1; then
    aws lambda update-function-code \
      --function-name "$NAME" \
      --zip-file "fileb://$ZIP" \
      --region "$REGION"
    aws lambda wait function-updated \
      --function-name "$NAME" \
      --region "$REGION"
    aws lambda update-function-configuration \
      --function-name "$NAME" \
      --environment "Variables={S3_BUCKET=$S3_BUCKET}" \
      --region "$REGION"
  else
    aws lambda create-function \
      --function-name "$NAME" \
      --runtime python3.11 \
      --role "$ROLE_ARN" \
      --handler lambda_function.lambda_handler \
      --zip-file "fileb://$ZIP" \
      --timeout 60 \
      --memory-size 256 \
      --environment "Variables={S3_BUCKET=$S3_BUCKET}" \
      --region "$REGION"
  fi

  echo "$NAME deployed."
}

deploy_lambda "ssa-extract-celestrak" "lambda_celestrak/function.zip"
deploy_lambda "ssa-extract-nasa-neows" "lambda_nasa/function.zip"
deploy_lambda "ssa-extract-noaa-goes"  "lambda_noaa/function.zip"

echo "All 3 Lambdas deployed."

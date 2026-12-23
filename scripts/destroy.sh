#!/usr/bin/env bash
# Delete everything scripts/deploy.sh created (and the log groups AgentCore made).
set -euo pipefail
source "$(dirname "$0")/env.sh"
start_log destroy "Delete stacks $RUNTIME_STACK and $BUILD_STACK, their source bucket, AgentCore log groups and local files"

RUNTIME_ID=$(stack_output "$RUNTIME_STACK" RuntimeId 2>/dev/null || true)
echo "[step 1/4] Delete runtime stack (runtime ${RUNTIME_ID:-not found})"
aws cloudformation delete-stack --stack-name "$RUNTIME_STACK"
aws cloudformation wait stack-delete-complete --stack-name "$RUNTIME_STACK"

echo "[step 2/4] Empty and delete build stack (source bucket, ECR, CodeBuild)"
BUCKET=$(stack_output "$BUILD_STACK" SourceBucket 2>/dev/null || true)
[[ -n $BUCKET ]] && aws s3 rm "s3://$BUCKET" --recursive
aws cloudformation delete-stack --stack-name "$BUILD_STACK"
aws cloudformation wait stack-delete-complete --stack-name "$BUILD_STACK"

echo "[step 3/4] Delete AgentCore runtime log groups"
if [[ -n $RUNTIME_ID ]]; then
  for g in $(aws logs describe-log-groups --log-group-name-prefix "/aws/bedrock-agentcore/runtimes/$RUNTIME_ID" \
      --query 'logGroups[].logGroupName' --output text); do
    echo "  deleting $g"
    aws logs delete-log-group --log-group-name "$g"
  done
fi
echo "[step 4/4] Remove local generated files"
rm -f "$ROOT/resources.json"
rm -rf "$ROOT/build"
echo "Teardown complete."

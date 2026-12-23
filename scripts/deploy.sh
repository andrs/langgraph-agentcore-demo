#!/usr/bin/env bash
# Build the ARM64 image in CodeBuild and deploy both stacks. Safe to re-run.
# Optional: NOVA_ACT_SECRET_ARN=<arn> to enable the Nova Act sub-agent.
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$ROOT"
start_log deploy "Build the ARM64 image in CodeBuild, then create or update stacks $BUILD_STACK and $RUNTIME_STACK"

echo "[step 1/4] Build stack: ECR, S3 source bucket, CodeBuild project"
aws cloudformation deploy --stack-name "$BUILD_STACK" --template-file infra/build.yaml \
  --capabilities CAPABILITY_IAM --no-fail-on-empty-changeset --tags project=supertron-ch9

# Zip only what the image needs, and derive the tag from the content.
mkdir -p build
TAG=$(python3 - <<'PY'
import hashlib, pathlib, zipfile
files = ["Dockerfile", ".dockerignore", "requirements.lock",
         *sorted(str(p) for p in pathlib.Path("agent").rglob("*.py"))]
digest = hashlib.sha256()
with zipfile.ZipFile("build/source.zip", "w") as z:
    for f in files:
        digest.update(f.encode() + pathlib.Path(f).read_bytes())
        z.write(f)
print(digest.hexdigest()[:12])
PY
)
REPO_URI=$(stack_output "$BUILD_STACK" RepositoryUri)
echo "[step 2/4] Image tag $TAG -> $REPO_URI"

if aws ecr describe-images --repository-name supertron-web-agent --image-ids imageTag="$TAG" >/dev/null 2>&1; then
  echo "Image $TAG already in ECR; skipping build."
else
  aws s3 cp build/source.zip "s3://$(stack_output "$BUILD_STACK" SourceBucket)/source.zip"
  BUILD_ID=$(aws codebuild start-build --project-name "$(stack_output "$BUILD_STACK" BuildProject)" \
    --environment-variables-override name=IMAGE_TAG,value="$TAG" --query build.id --output text)
  echo "CodeBuild started: $BUILD_ID (log group /aws/codebuild/supertron-web-agent)"
  while :; do
    STATUS=$(aws codebuild batch-get-builds --ids "$BUILD_ID" --query 'builds[0].buildStatus' --output text)
    [[ $STATUS == IN_PROGRESS ]] || break
    sleep 15
  done
  [[ $STATUS == SUCCEEDED ]] || { echo "Build $STATUS; see log group /aws/codebuild/supertron-web-agent"; exit 1; }
fi

echo "[step 3/4] Runtime stack: Browser, Memory, execution role, AgentCore Runtime"
aws cloudformation deploy --stack-name "$RUNTIME_STACK" --template-file infra/runtime.yaml \
  --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset --tags project=supertron-ch9 \
  --parameter-overrides ImageUri="$REPO_URI:$TAG" NovaActSecretArn="${NOVA_ACT_SECRET_ARN:-}"

# resources.json lets `python run_agent.py` use the same Browser and Memory locally.
cat > resources.json <<JSON
{
  "region": "$AWS_REGION",
  "browser_id": "$(stack_output "$RUNTIME_STACK" BrowserId)",
  "memory_arn": "$(stack_output "$RUNTIME_STACK" MemoryArn)",
  "memory_id": "$(stack_output "$RUNTIME_STACK" MemoryId)"
}
JSON

LOG_GROUP="/aws/bedrock-agentcore/runtimes/$(stack_output "$RUNTIME_STACK" RuntimeId)-DEFAULT"
aws logs create-log-group --log-group-name "$LOG_GROUP" 2>/dev/null || true
aws logs put-retention-policy --log-group-name "$LOG_GROUP" --retention-in-days 14

echo "[step 4/4] Done"
echo "Runtime ARN: $(stack_output "$RUNTIME_STACK" RuntimeArn)"
echo "Log group:   $LOG_GROUP"

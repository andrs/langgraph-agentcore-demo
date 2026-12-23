# Shared settings, sourced by the other scripts.
# The code and IAM policies are pinned to eu-west-1 (eu.* inference profile),
# so this deliberately ignores AWS_DEFAULT_REGION.
export PATH="$HOME/.local/bin:$PATH"
export AWS_REGION=eu-west-1 AWS_DEFAULT_REGION=eu-west-1 AWS_PAGER=""
BUILD_STACK=supertron-web-agent-build
RUNTIME_STACK=supertron-web-agent-runtime
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# start_log <name> <description>
# Mirrors everything the script prints to logs/<name>-<UTC time>.log and writes a
# header (what is running, which account and commit) and a footer (exit code,
# duration) so each run can be audited later.
start_log() {
  local name=$1 description=$2 ts
  ts=$(date -u +%Y%m%dT%H%M%SZ)
  mkdir -p "$ROOT/logs"
  LOG_FILE="$ROOT/logs/$name-$ts.log"
  exec > >(tee -a "$LOG_FILE") 2>&1
  SCRIPT_START=$(date +%s)
  local account arn commit
  account=$(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo unknown)
  arn=$(aws sts get-caller-identity --query Arn --output text 2>/dev/null || echo unknown)
  commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo none)
  echo "=================================================================="
  echo "START    $name  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "What     $description"
  echo "Account  $account   Identity: $arn"
  echo "Region   $AWS_REGION   Commit: $commit"
  echo "Log      $LOG_FILE"
  echo "=================================================================="
  trap "rc=\$?; echo '=================================================================='; \
    echo \"END      $name  \$(date -u +%Y-%m-%dT%H:%M:%SZ)  exit=\$rc  duration=\$(( \$(date +%s) - SCRIPT_START ))s\"; \
    echo \"Result   \$([ \$rc -eq 0 ] && echo SUCCESS || echo FAILED)\"; \
    echo '=================================================================='" EXIT
}

stack_output() { # stack key
  aws cloudformation describe-stacks --stack-name "$1" \
    --query "Stacks[0].Outputs[?OutputKey=='$2'].OutputValue" --output text
}

# Chapter 9: Agentic Browser Automation with Amazon Bedrock AgentCore

Deployment guide for this folder. It is a copy of `Ch9Files/src` from the book repo (there is no
`chapter09` folder) plus a container build and CloudFormation. `README.md` is the project overview.

## 1. Architecture and design

**Business problem.** Supertron's hardware engineers spend hours checking memory-vendor catalogs by hand.
The sites are JavaScript applications with no parts API.

**Objective.** Take a plain-English part specification, search six vendor sites in parallel in real
browsers, and return one consolidated comparison table.

```mermaid
flowchart LR
    U[run_agent.py] -->|InvokeAgentRuntime| R
    subgraph AWS["AWS eu-west-1"]
      R["AgentCore Runtime<br/>LangGraph orchestrator<br/>(ARM64 container)"]
      R -->|Send fan-out x6| S[Vendor sub-agents]
      S -->|CDP over SigV4 WebSocket| B[AgentCore Browser]
      S -->|run parsing code| CI[AgentCore Code Interpreter]
      S -->|reason| M[Bedrock: Claude Sonnet 4.6]
      S -->|vendor_results| Y[synthesize node]
      Y --> M
      R -->|checkpoints| MEM[AgentCore Memory]
      R --> CW[CloudWatch Logs]
      SRC[S3 source zip] --> CB[CodeBuild ARM64] --> ECR[ECR] --> R
    end
    B -->|public internet| V[Vendor catalog sites]
    Y -->|JSON + markdown| U
```

| Service | Role |
|---|---|
| AgentCore Runtime | Hosts the orchestrator (`POST /invocations`, `GET /ping` on 8080) |
| AgentCore Browser | Isolated Chromium session per vendor |
| AgentCore Code Interpreter | Runs model-written parsing code (Claude sub-agent only) |
| AgentCore Memory | LangGraph checkpoints, 30-day expiry |
| Amazon Bedrock | `eu.anthropic.claude-sonnet-4-6` for navigation and synthesis |
| Nova Act (optional) | Vision-based sub-agent; needs its own API key from nova.amazon.com/act |
| CloudFormation, CodeBuild, ECR, S3 | Build and deploy |
| IAM, CloudWatch, Secrets Manager (optional) | Permissions, logs, Nova Act key |

Amazon Nova models are not invoked through Bedrock here. Lambda is not used.

**Prerequisites**
- Region `eu-west-1`. It is hardcoded in `agent/config.py` and the IAM policies.
- Bedrock access to Claude Sonnet 4.6.
- Deployer permissions for CloudFormation, IAM role creation, ECR, S3, CodeBuild, CloudWatch Logs and
  Bedrock AgentCore. `iam_caller_policy.json` covers running the agent, not deploying these stacks.
- Python 3.11+ (3.12 used), `uv`, AWS CLI v2. Docker is **not** needed.

## 2. Deployment

```bash
cd /home/ubuntu/langgraph-agentcore-demo
export PATH="$HOME/.local/bin:$PATH"

# Local environment
uv venv -p 3.12 .venv
uv pip install -p .venv -r requirements.lock
source .venv/bin/activate

# Credentials: env vars, `aws configure --profile <name>` + `export AWS_PROFILE=<name>`, or SSO
export AWS_REGION=eu-west-1 AWS_DEFAULT_REGION=eu-west-1
aws sts get-caller-identity

# Deploy (idempotent)
./scripts/deploy.sh
```

`deploy.sh` creates two stacks: `supertron-web-agent-build` (`infra/build.yaml`) and
`supertron-web-agent-runtime` (`infra/runtime.yaml`). It also writes `resources.json`.

**Configuration**

| Setting | Where | Notes |
|---|---|---|
| Vendor URLs, model ID, region | `agent/config.py` | Redeploy after editing. A model or region change also needs the IAM ARNs in `infra/runtime.yaml` |
| `NOVA_ACT_SECRET_ARN` | env var for `deploy.sh` | Optional, see below |
| `NOVA_ACT_API_KEY` | `.env` (from `.env.example`) | Local Nova Act runs only |
| `AGENTCORE_MEMORY_ID` | `.env` | Local runs only; CloudFormation sets it on the runtime |

To enable Nova Act (keeps the key out of shell history and environment variables on the runtime):

```bash
read -rs KEY && printf %s "$KEY" > /dev/shm/nova && unset KEY
export NOVA_ACT_SECRET_ARN=$(aws secretsmanager create-secret --name supertron/nova-act-key \
  --secret-string file:///dev/shm/nova --query ARN --output text)
rm /dev/shm/nova
./scripts/deploy.sh      # keep NOVA_ACT_SECRET_ARN exported on later deploys
```

**Run**

```bash
source scripts/env.sh
ARN=$(stack_output "$RUNTIME_STACK" RuntimeArn)
python run_agent.py --runtime-arn "$ARN" --sub-agent claude --output output/run1

# or run the orchestrator locally against the same Browser and Memory
python run_agent.py --sub-agent claude
```

Always pass `--sub-agent claude` unless Nova Act is configured; the CLI default is `nova-act`.

Do not use `setup_resources.py` or `deploy.py` with this deployment. CloudFormation replaces both, and
`setup_resources.py --destroy` would delete stack-owned resources.

## 3. Testing and validation

**Smoke test** (credentials, model, browser, Code Interpreter, runtime status):

```bash
python tests/smoke_test.py
```

Expect five `PASS` lines. It runs under *your* credentials, so it does not test the runtime's role.

**Functional test** (about $2 per the book):

```bash
python run_agent.py --runtime-arn "$ARN" --sub-agent claude \
  --mission "Find all DDR4 SDRAM components matching: 8Gb density, 3200 MT/s or faster, 78-ball FBGA package." \
  --output output/test1
```

Output: `output/test1.md` (mission, table of Vendor / Part Number / Speed / Package / Detail Page /
Datasheet, sometimes more; gap assessment) and `output/test1.json`:

```json
{"final_result": "<markdown>",
 "vendor_results": [{"vendor_url": "...", "raw": "<JSON parts array or no-match object>"},
                    {"vendor_url": "...", "error": "..."}],
 "thread_id": "..."}
```

A zero exit code does **not** mean vendors succeeded. Check per-vendor errors:

```bash
python -c 'import json;[print(r["vendor_url"], r.get("error","ok")) for r in json.load(open("output/test1.json"))["vendor_results"]]'
```

**Measured on 2026-12-22** (`output/run2.*`): 201 s; 5 of 6 vendors returned data (26 rows); Etron hit the
50-step `recursion_limit`. Spot checks found errors in that output:

- The Micron datasheet link (used on all 8 Micron rows) returns 404.
- `H5AN8G6NCJR-XNC` and `H5AN8G6NDJR-XNC` are x16 parts by their numbering. x16 DDR4 normally uses a
  96-ball package, so they likely do not meet the 78-ball requirement.
- The 9 Nanya detail links cannot be confirmed: an invented part number returns the same page. The agent
  reported finding no detail links, so it appears to have constructed these.

Treat the table as a list of leads and verify each part against its datasheet.

**Observability**

```bash
LOG_GROUP="/aws/bedrock-agentcore/runtimes/$(stack_output "$RUNTIME_STACK" RuntimeId)-DEFAULT"
aws logs tail "$LOG_GROUP" --since 30m --format short | grep -v "GET /ping"
aws logs tail "$LOG_GROUP" --since 30m --format short | grep -E "Token usage|ERROR|Synthesis complete"
aws logs tail /aws/codebuild/supertron-web-agent --since 1h     # image build
```

Bedrock model invocation logging is an account-wide, per-region setting that records prompts for every
workload, so these scripts leave it alone. Enable it in the Bedrock console under Settings if you want it.

**Troubleshooting**

| Symptom | Fix |
|---|---|
| `AccessDeniedException` on `InvokeModel` / `Converse` | Check Claude access in the Bedrock console; the policy needs the inference-profile ARN and all three US foundation-model ARNs |
| `Connection closed while reading from the driver` | Playwright's Node driver crashed. On slim ARM64 images this is missing `libatomic1` (fixed in `Dockerfile`; hit during this deployment) |
| `browser_id not found` / `ResourceNotFoundException` | Wrong region, or not deployed. Use `eu-west-1`; run `deploy.sh` |
| `ReadTimeoutError` after 15 min | The synchronous invoke limit. Nova Act runs can take about 20 min per the book; use the Claude sub-agent |
| Nova Act sub-agents all fail | No API key. Use `--sub-agent claude` or configure the secret |
| `Recursion limit of 50 reached` | One vendor ran out of steps. Re-run, or raise `recursion_limit` in `agent/claude_vendor_agent.py` (costs more) |
| One vendor returns CAPTCHA, step-limit or no match | Expected on live sites; check the URL in `agent/config.py`. Respect each site's terms of use |

## 4. Cleanup

```bash
./scripts/destroy.sh
# only if you created the Nova Act secret:
aws secretsmanager delete-secret --region eu-west-1 --secret-id supertron/nova-act-key --force-delete-without-recovery
```

Idle cost is small (ECR image and log storage). Usage cost comes from model tokens, browser and Code
Interpreter session time, runtime compute and CodeBuild minutes.

## Changes from the book code, and known limits

Changed: added `Dockerfile`, `infra/`, `scripts/`, `tests/`, `requirements.lock`; `agent/config.py` reads
`BROWSER_ID` from the environment and the Nova Act key from Secrets Manager; `run_agent.py` waits 15 min
and does not retry the invoke.

Not changed, worth knowing:
- **Resume:** reusing `--thread-id` on a finished run searches again and appends to the old
  `vendor_results` (the graph is re-invoked with fresh input). The book says it returns the cached result.
  This is from reading the code; I did not test it.
- **Shared Code Interpreter session:** parallel vendor agents share variables and `/tmp`.
- **Prompt injection:** the model reads untrusted web pages and writes code that runs in the sandbox.
  Treat results as unverified, and do not give the execution role broader access.

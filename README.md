<div align="center">

# 🔎 Multi-Vendor Component Search Agent

**Describe a memory part in plain English. Get one comparison table from six vendor catalogs in minutes.**

[![Python](https://img.shields.io/badge/Python-3.11+-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![LangGraph](https://img.shields.io/badge/LangGraph-1.3-1C3C3C?logo=langchain&logoColor=white)](https://langchain-ai.github.io/langgraph/)
[![Bedrock AgentCore](https://img.shields.io/badge/Amazon_Bedrock-AgentCore-FF9900)](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/)
[![Claude](https://img.shields.io/badge/Claude-Sonnet_4.6-D97757?logo=anthropic&logoColor=white)](https://aws.amazon.com/bedrock/claude/)
[![Playwright](https://img.shields.io/badge/Playwright-1.66-2EAD33)](https://playwright.dev/python/)
[![CloudFormation](https://img.shields.io/badge/IaC-CloudFormation-E7157B)](infra/)
[![License](https://img.shields.io/badge/License-Freeware_(non--commercial)-lightgrey)](LICENSE.txt)

[Quick start](#-quick-start) · [Architecture](#%EF%B8%8F-architecture) · [Testing](#-testing) · [Troubleshooting](#-troubleshooting) · [Cleanup](#-cleanup)

</div>

---

Memory vendors publish their catalogs as JavaScript applications with no parts API, so comparing them means
a morning of tabs and spreadsheets. This agent opens a real browser on each vendor site in parallel, finds
the matching parts, and merges them into a single report.

It is a deployable version of the Chapter 9 solution from *Enterprise Innovation at Scale with AWS AI
Services*, with a container build, CloudFormation templates and a smoke test added.

> ⚠️ **Treat results as leads, not facts.** Test runs produced a dead datasheet link, unverifiable product
> links and two parts that probably have the wrong package. Check every part against its datasheet.

## ✨ Key features

- 🌐 **Real browsers:** one isolated AgentCore Chromium session per vendor
- ⚡ **Parallel search:** LangGraph fans out to six vendor agents, then merges their results
- 🧠 **Two interchangeable sub-agents:** Claude with Playwright (tested here) or Amazon Nova Act
- 🧮 **Sandboxed parsing:** model-written code runs only in AgentCore Code Interpreter
- 💾 **Checkpoints:** orchestrator state is saved to AgentCore Memory
- 💸 **Prompt caching:** most repeated input tokens are read from the Bedrock cache
- 🏗️ **No local Docker:** CodeBuild builds the ARM64 image

## 🏗️ Architecture

```mermaid
flowchart LR
    U([👤 run_agent.py]) -->|1 · mission| R

    subgraph AWS["☁️ AWS eu-west-1"]
        R["AgentCore Runtime<br/>LangGraph orchestrator"]
        R -->|2 · fan-out ×6| S["Vendor sub-agents"]
        S -->|3 · browse| B["AgentCore Browser"]
        S -->|4 · parse| CI["Code Interpreter"]
        S <-->|reason| M["Bedrock<br/>Claude Sonnet 4.6"]
        S -->|5 · results| Y["Synthesize"]
        Y <--> M
        R -.->|checkpoints| MEM[("AgentCore Memory")]
        R -.->|logs| CW["CloudWatch Logs"]
    end

    B <-->|HTTPS| V["🏭 Vendor catalogs"]
    Y -->|6 · report| U
```

**Deployment path:** `deploy.sh` → S3 source zip → CodeBuild (ARM64) → ECR → AgentCore Runtime

| CloudFormation stack | Template | Creates |
|---|---|---|
| `supertron-web-agent-build` | [`infra/build.yaml`](infra/build.yaml) | ECR repository, S3 source bucket, CodeBuild project, build role |
| `supertron-web-agent-runtime` | [`infra/runtime.yaml`](infra/runtime.yaml) | Browser, Memory, execution role, Runtime |

## 📋 Prerequisites

| Requirement | Notes |
|---|---|
| ☁️ AWS account | Permission to manage CloudFormation, IAM, ECR, S3, CodeBuild, CloudWatch Logs and AgentCore |
| 🧠 Bedrock model access | Claude Sonnet 4.6 in `eu-west-1` |
| 🐍 Python 3.11+ | 3.12 is used here and in the container |
| 📦 [`uv`](https://docs.astral.sh/uv/) | Creates the virtual environment |
| 🖥️ AWS CLI v2 | Used by the deploy and destroy scripts |
| 🔑 Nova Act API key | Optional; only for the Nova Act sub-agent |

> 💡 **Tip:** The scripts always use `eu-west-1`, whatever your default region is. The model ID and IAM
> policies are tied to it.

## 🚀 Quick start

Run everything from the repository root, in `bash`.

**1. Install dependencies**

```bash
uv venv -p 3.12 .venv
uv pip install -p .venv -r requirements.lock
source .venv/bin/activate
```

**2. Check your AWS credentials**

```bash
aws sts get-caller-identity
```

**3. Deploy** (safe to re-run)

```bash
./scripts/deploy.sh
```

**4. Run a search**

```bash
source scripts/env.sh
ARN=$(stack_output "$RUNTIME_STACK" RuntimeArn)

python run_agent.py --runtime-arn "$ARN" --sub-agent claude \
  --mission "Find all LPDDR5 components matching: 16Gb density, 6400 MT/s or faster." \
  --output output/lpddr5
```

The report is written to `output/lpddr5.md` and the raw data to `output/lpddr5.json`.

> 💸 **Cost:** each Claude run costs roughly $2–3 (estimated from token usage) and took about 3 minutes in
> testing. Idle cost is small.

## ⚙️ Configuration

**`run_agent.py` options**

| Option | Default | Purpose |
|---|---|---|
| `--runtime-arn` | none | Call the deployed runtime. Without it, the orchestrator runs on your machine |
| `--sub-agent` | `nova-act` | **Pass `claude`** unless you have configured Nova Act |
| `--mission` | DDR4 search | The part specification |
| `--output` | none | Base path for `.json` and `.md` files; also accepts `s3://bucket/key` |
| `--thread-id` | generated | Reuse a previous thread. Reusing a finished one searches again |

**Settings**

| Setting | Where | Notes |
|---|---|---|
| Vendor URLs, model ID | [`agent/config.py`](agent/config.py) | Redeploy after changes. A new model also needs new IAM ARNs in `infra/runtime.yaml` |
| `NOVA_ACT_SECRET_ARN` | Shell, before `deploy.sh` | Secrets Manager ARN of the Nova Act key. Setup is in [`GUIDE.md`](GUIDE.md) |
| `NOVA_ACT_API_KEY` | `.env` | Local Nova Act runs only |
| `AGENTCORE_MEMORY_ID` | `.env` | Local runs only; set automatically on the runtime |

> 🚫 **Don't run `setup_resources.py` or `deploy.py` with this deployment.** They are the book's original
> scripts. CloudFormation replaces both, and `setup_resources.py --destroy` would delete resources the
> stacks own.

## 🧪 Testing

**1. Smoke test:** checks credentials, model, browser, Code Interpreter and runtime status for a few cents
at most.

```bash
python tests/smoke_test.py
```

```text
PASS  credentials: arn:aws:iam::<account-id>:user/<name>
PASS  model: OK
PASS  browser: Example Domain
PASS  code_interpreter: 6 * 7 = 42
PASS  runtime: READY
```

It uses your credentials, so only a full run tests the runtime's own role.

**2. Full run:** the default DDR4 mission.

```bash
python run_agent.py --runtime-arn "$ARN" --sub-agent claude --output output/test1
```

**3. Check each vendor.** The command can exit with `0` even when vendors failed.

```python
import json

for r in json.load(open("output/test1.json"))["vendor_results"]:
    print(r["vendor_url"], r.get("error", "returned"))
```

**4. Follow the logs**

```bash
LOG_GROUP="/aws/bedrock-agentcore/runtimes/$(stack_output "$RUNTIME_STACK" RuntimeId)-DEFAULT"
aws logs tail "$LOG_GROUP" --follow --format short | grep --line-buffered -v "GET /ping"
```

## 🩺 Troubleshooting

| Symptom | Fix |
|---|---|
| `AccessDeniedException` from Bedrock | Check Claude Sonnet 4.6 access in `eu-west-1` |
| Every Nova Act sub-agent fails | No API key is configured. Use `--sub-agent claude` |
| `Recursion limit of 50 reached` | That vendor ran out of steps. Re-run, or raise `recursion_limit` in `agent/claude_vendor_agent.py` |
| Report stops mid-sentence | Probably the 4,096-token summary limit. Raise `max_tokens` in `agent/web_agent.py` and redeploy; the full data is in the `.json` file |
| `ReadTimeoutError` after 15 minutes | The run exceeded the client's wait limit. Nova Act runs can take about 20 minutes |

## 🔒 Security

- **Least privilege:** the runtime role is limited to this project's browser, memory and image repository,
  and to one model.
- **Secrets:** a deployed Nova Act key is read from Secrets Manager. Never commit `.env`.
- **Container:** runs as a non-root user; image tags are immutable and scanned on push.
- **Prompt injection:** the agent reads untrusted web pages. Keep its role narrow and its vendor list trusted.
- **Site terms:** check each vendor's terms of use before running searches regularly.

## 📁 Repository structure

```text
.
├── agent/
│   ├── web_agent.py              # Orchestrator and runtime entry point
│   ├── claude_vendor_agent.py    # Claude + Playwright sub-agent
│   ├── nova_vendor_agent.py      # Nova Act sub-agent
│   ├── config.py                 # Vendors, model, region
│   ├── state.py                  # Graph state types
│   └── tools/                    # Browser and Code Interpreter wrappers
├── infra/
│   ├── build.yaml                # Image build stack
│   └── runtime.yaml              # AgentCore stack
├── scripts/
│   ├── deploy.sh                 # Build and deploy
│   ├── destroy.sh                # Remove everything
│   └── env.sh                    # Shared settings
├── tests/smoke_test.py           # Dependency checks
├── run_agent.py                  # Command-line client
├── Dockerfile                    # ARM64 runtime image
├── requirements.txt              # Direct dependencies
├── requirements.lock             # Pinned versions used by the image
├── GUIDE.md                      # Detailed deployment guide
├── commands-test-agent.md        # Test command cheat sheet
├── iam_*.json                    # Book's reference IAM policies
└── setup_resources.py, deploy.py # Book's original scripts (not used here)
```

## 🧹 Cleanup

```bash
./scripts/destroy.sh
```

> ⚠️ This permanently deletes both stacks, the container images, saved checkpoints and the runtime logs. A
> Nova Act secret, if you created one, must be deleted separately (see [`GUIDE.md`](GUIDE.md)).

## 🤝 Contributing

1. Fork the repository and create a branch: `git checkout -b my-change`
2. Make the change, deploy it, and run `python tests/smoke_test.py`
3. Open a pull request that explains what changed and why

## 📄 License

Copyright © 2026 Premkumar Rangarajan. Released under a [freeware license](LICENSE.txt) that allows personal
use and modification. **Commercial use, and reuse in educational material such as books or blog posts,
requires the copyright holder's permission.**

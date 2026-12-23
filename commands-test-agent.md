# Commands to test the agent

## 1. Set up the shell (once per new terminal)

```bash
cd /home/ubuntu/langgraph-agentcore-demo
source .venv/bin/activate
source scripts/env.sh
ARN=$(stack_output "$RUNTIME_STACK" RuntimeArn)
```

If AWS reports missing credentials, export your access keys or run `aws configure`.

## 2. Smoke test (a few cents at most)

```bash
python tests/smoke_test.py
```

Expect five `PASS` lines.

## 3. Run the agent (roughly $2–3 and 3–4 minutes per run)

Default DDR4 search:

```bash
python run_agent.py --runtime-arn "$ARN" --sub-agent claude --output output/test1
```

Your own search:

```bash
python run_agent.py --runtime-arn "$ARN" --sub-agent claude \
  --mission "Find all LPDDR5 components matching: 16Gb density, 6400 MT/s or faster." \
  --output output/test2
```

Keep `--sub-agent claude`: the default (Nova Act) has no API key configured.

## 4. Check the results

The report is in `output/test1.md`. A run can exit successfully even when vendors failed:

```bash
python -c 'import json;[print(r["vendor_url"], r.get("error","returned")) for r in json.load(open("output/test1.json"))["vendor_results"]]'
```

"returned" only means that vendor's agent finished. It may have found no match, and any parts it lists
still need checking against the datasheet.

## 5. Watch the logs (second terminal, while step 3 runs)

```bash
cd /home/ubuntu/langgraph-agentcore-demo && source scripts/env.sh
aws logs tail "/aws/bedrock-agentcore/runtimes/$(stack_output "$RUNTIME_STACK" RuntimeId)-DEFAULT" \
  --follow --format short | grep --line-buffered -v "GET /ping"
```

## 6. Remove everything when finished

This deletes the deployed AWS resources and their logs.

```bash
./scripts/destroy.sh
```

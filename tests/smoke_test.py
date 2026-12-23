"""Cheap end-to-end checks of each dependency (a few cents at most).

Run from the repo root after scripts/deploy.sh:  python tests/smoke_test.py
"""

import asyncio
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import boto3

from agent.config import MODEL_ID, REGION
from agent.tools.browser import playwright_browser_session
from agent.tools.code_interpreter import _execute_code, new_session_id, stop_session


def credentials() -> str:
    return boto3.client("sts").get_caller_identity()["Arn"]


def model() -> str:
    response = boto3.client("bedrock-runtime", region_name=REGION).converse(
        modelId=MODEL_ID,
        messages=[{"role": "user", "content": [{"text": "Reply with OK"}]}],
        inferenceConfig={"maxTokens": 5},
    )
    return response["output"]["message"]["content"][0]["text"]


def browser() -> str:
    async def run() -> str:
        async with playwright_browser_session(label="smoke") as page:
            await page.goto("https://example.com")
            return await page.title()

    return asyncio.run(run())


def code_interpreter() -> str:
    session = new_session_id()
    try:
        result = _execute_code("print(6 * 7)", session)
        assert result["stdout"].strip() == "42", result
        return "6 * 7 = 42"
    finally:
        stop_session(session)


def runtime() -> str:
    client = boto3.client("bedrock-agentcore-control", region_name=REGION)
    for item in client.list_agent_runtimes()["agentRuntimes"]:
        if item["agentRuntimeName"] == "supertron_web_agent":
            assert item["status"] == "READY", item["status"]
            return "READY"
    raise AssertionError("runtime not found; run scripts/deploy.sh")


if __name__ == "__main__":
    failed = 0
    for check in (credentials, model, browser, code_interpreter, runtime):
        try:
            print(f"PASS  {check.__name__}: {check()}")
        except Exception as exc:
            failed += 1
            print(f"FAIL  {check.__name__}: {type(exc).__name__}: {exc}")
    sys.exit(1 if failed else 0)

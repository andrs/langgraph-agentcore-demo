# AgentCore Runtime requires linux/arm64; scripts/deploy.sh builds this in CodeBuild.
FROM public.ecr.aws/docker/library/python:3.12-slim

# DOCKER_CONTAINER makes BedrockAgentCoreApp bind 0.0.0.0 rather than 127.0.0.1.
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 DOCKER_CONTAINER=1
WORKDIR /app

# Playwright's bundled Node needs libatomic on arm64; slim images omit it.
RUN apt-get update && apt-get install -y --no-install-recommends libatomic1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.lock .
RUN pip install --no-cache-dir -r requirements.lock
# Fail the build, not a paid agent run, if the Playwright driver cannot start.
RUN python -c "from playwright.sync_api import sync_playwright; sync_playwright().start().stop()"

# No local Chromium: the browser runs in AgentCore and is reached over CDP.
COPY agent/ agent/

RUN useradd --create-home --uid 10001 agent
USER agent
EXPOSE 8080
CMD ["python", "-m", "agent.web_agent"]

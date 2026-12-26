# (#9859 Arm D) Synthetic Cloudflare Sandbox trial container image.
# Adapted from soleur-ai/cloudflare-soleur/Dockerfile:
# - Digest-pinned Node 22 slim base + pinned Claude Code CLI + git + gh + curl.
# - Drops Codex CLI, FD-3 credential shell, and Atlas demo UI.
# - Contains ONLY synthetic fixture data; zero real repositories or credentials.
FROM node:22-slim@sha256:4b150b48b4116e2a22f2c39cc27025fbf4f153e2078fd3b14d159fdb5c7279da

# Behind the production pin on purpose: a synthetic trial, not paired with production (#14551; test/claude-pin-lockstep.test.ts).
ARG CLAUDE_VERSION=2.1.321

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl git gh \
    && rm -rf /var/lib/apt/lists/*

RUN npm install --global --no-audit --no-fund "@anthropic-ai/claude-code@${CLAUDE_VERSION}" \
    && claude --version \
    && npm cache clean --force

# Synthetic fixture repository only (zero customer or production repository data).
RUN mkdir -p /opt/trial-fixture \
    && printf 'Synthetic Arm D trial workspace. No tenant data.\n' > /opt/trial-fixture/README.md \
    && git -C /opt/trial-fixture init -q -b main \
    && git -C /opt/trial-fixture add README.md \
    && git -C /opt/trial-fixture -c user.name="Trial Fixture" -c user.email="trial@example.invalid" \
       -c core.hooksPath=/dev/null commit -qm "Initialize synthetic fixture" \
    && chown -R node:node /opt/trial-fixture

ENV CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
    ENABLE_CLAUDEAI_MCP_SERVERS=false \
    NODE_USE_ENV_PROXY=1

USER node
WORKDIR /home/node
CMD ["sleep", "infinity"]

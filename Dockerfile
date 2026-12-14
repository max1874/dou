# Dou Core as a cloud service: what runs on a VM, and on the Mac mini in place of the Mac app (AGENTS.md, "Where Dou runs").
# Everything Dou keeps lives under its home, one volume: the notes clone (~/AI), state (~/.local/state/dou), plugin
# config (~/.config/dou) and the inbox (~/.cache/dou). Keys come from the environment.
FROM node:24-slim
RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates tini && rm -rf /var/lib/apt/lists/*
WORKDIR /dou
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY src src
COPY packages/dou-sdk packages/dou-sdk
COPY packages/dsh-sdk packages/dsh-sdk
COPY packages/claude-sdk packages/claude-sdk
COPY packages/codex-sdk packages/codex-sdk
COPY plugins plugins
COPY bin/dou-tool bin/dou-plugin bin/
# exec runs commands in a login shell, and Debian's /etc/profile resets PATH, dropping the task's /dou/bin.
RUN ln -s /dou/bin/dou-tool /dou/bin/dou-plugin /usr/local/bin/
USER node
ENV DOU_HTTP=0.0.0.0:8686
EXPOSE 8686
ENTRYPOINT ["tini", "--"]
CMD ["node", "src/client.ts", "--serve", "--workspace", "/home/node/AI"]

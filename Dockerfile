# Dou Core as a cloud service: what runs on a VM, and on the Mac mini in place of the Mac app (AGENTS.md, "Where Dou runs").
# Everything Dou keeps lives under its home, one volume: the notes clone (~/AI), state (~/.local/state/dou), plugin
# config (~/.config/dou) and the inbox (~/.cache/dou). Keys come from the environment.
FROM node:24-slim
# ImageMagick, pandoc and poppler read pictures and documents (src/images.ts); the rest are tools Dou's tasks run.
RUN apt-get update && apt-get install -y --no-install-recommends \
      git ca-certificates tini imagemagick libheif1 pandoc poppler-utils python3 openssh-client curl bash \
  && rm -rf /var/lib/apt/lists/* \
  && npm install -g --no-audit --no-fund @larksuite/cli@1.0.100 \
  # exec runs commands in a login shell: keep the PATH it is given instead of Debian's default.
  && sed -i 's|^\([[:space:]]*PATH=\)"\(.*\)"$|\1"${PATH:-\2}"|' /etc/profile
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
USER node
# /opt/bin is for commands a deployment adds, such as ones that run on the machine hosting the container.
ENV PATH=/dou/bin:/opt/bin:$PATH DOU_HTTP=0.0.0.0:8686
EXPOSE 8686
ENTRYPOINT ["tini", "--"]
CMD ["node", "src/client.ts", "--serve", "--workspace", "/home/node/AI"]

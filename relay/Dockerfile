FROM node:24-alpine
WORKDIR /relay
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts
COPY server.ts ./
USER node
CMD ["node", "server.ts"]

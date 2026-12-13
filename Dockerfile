FROM node:20-bookworm-slim

ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=3456 \
    PLAYWRIGHT_BROWSERS_PATH=/ms-playwright

WORKDIR /app

# Install Chromium runtime deps & FFmpeg so slideshow rendering, kinetic captions, and Shorts work out of the box.
# python3/make/g++ are kept so native modules (sqlite3, sharp) can compile from source whenever
# prebuilt binaries cannot be downloaded, which otherwise fails the whole npm ci step.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    ca-certificates \
    curl \
    python3 \
    make \
    g++ \
    fonts-liberation \
    fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*

COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npx playwright install chromium --with-deps

# Fail the build, not the runtime, if a native module did not get a working binary.
RUN node -e "require('sqlite3'); require('sharp'); console.log('native modules OK')"

COPY . .

RUN mkdir -p /app/data /app/config /app/logs /app/uploads /app/temp

EXPOSE 3456

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD curl -fsS http://127.0.0.1:${PORT}/health || exit 1

CMD ["node", "index.js"]

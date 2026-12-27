## Fectch binary dependencies
FROM --platform=$BUILDPLATFORM ubuntu:24.04 AS utils
ARG DEBIAN_FRONTEND=noninteractive
# Use script due to local build compatibility
RUN --mount=type=bind,source=docker-utils,target=/scripts \
    sh /scripts/fetch-twitchdownloader.sh && \
    sh /scripts/deno-fetch.sh


FROM --platform=$BUILDPLATFORM ubuntu:24.04 AS base
ARG DEBIAN_FRONTEND=noninteractive
ENV NO_UPDATE_NOTIFIER=true
ENV npm_config_cache=/root/.npm

# Install package dependencies
RUN groupadd -g 2000 youtube && \
    useradd --system -m -g youtube --uid 2000 youtube && \
    apt update && \
    apt upgrade -y && \
    apt install -y --no-install-recommends \
                atomicparsley \
                ca-certificates \
                curl \
                ffmpeg \
                libatomic1 \
                libicu74 \
                python-is-python3 \
                python3-minimal \
                python3-pip \
                tzdata && \
    pip install --break-system-packages \
                pycryptodomex \
                yt-dlp-ejs && \
    apt clean && \
    rm -rf /var/lib/apt/lists/*

# Install NodeJS
ENV NODE_VERSION=24.24.0

RUN NODE_TAR="node-v${NODE_VERSION}-linux-$(dpkg --print-architecture | sed 's/amd64/x64/').tar.gz" && \
    cd /tmp && \
    curl -fsSL --retry 5 --remote-name-all "https://nodejs.org/dist/v${NODE_VERSION}/{${NODE_TAR},SHASUMS256.txt}" && \
    grep " ${NODE_TAR}\$" SHASUMS256.txt | sha256sum -c - && \
    tar -xzf "${NODE_TAR}" -C /usr/local --strip-components=1 --no-same-owner && \
    rm "${NODE_TAR}" SHASUMS256.txt


FROM base AS frontend
WORKDIR /build
COPY package.json package-lock.json angular.json tsconfig.json ./
COPY src/ ./src/
RUN --mount=type=cache,target=/root/.npm \
    npm install && \
    npm run build && \
    rm -rf node_modules


FROM base AS backend
WORKDIR /app
COPY backend/ ./
RUN --mount=type=cache,target=/root/.npm \
    npm ci --omit=dev


# Final image
FROM base
WORKDIR /app

COPY --from=utils \
     /usr/local/bin/TwitchDownloaderCLI \
     /usr/local/bin/deno \
     /usr/local/bin/
COPY --from=backend /app/ /app/
COPY --from=frontend /build/backend/public/ /app/public/

# Drop npm/npx/corepack from the runtime image. Only `node app.js` runs here, and
# npm's bundled dependencies (tar, sigstore, glob, brace-expansion, ...) account
# for a large share of the image's reported CVEs.
RUN rm -rf /usr/local/lib/node_modules/npm \
           /usr/local/lib/node_modules/corepack \
           /usr/local/bin/npm \
           /usr/local/bin/npx \
           /usr/local/bin/corepack

# yt-dlp and deno cache here, a location that any user the container runs as can write to
ENV XDG_CACHE_HOME=/tmp/.cache

# The data folders are writable by everyone, so the container also works when started as another
# user. A new named volume takes over the owner and mode of the folder it is mounted on.
RUN mkdir -p appdata audio video subscriptions users && \
    chown -R youtube:youtube appdata audio video subscriptions users && \
    chmod -R a+rwX appdata audio video subscriptions users

USER youtube:youtube
EXPOSE 17442
CMD [ "node", "app.js" ]

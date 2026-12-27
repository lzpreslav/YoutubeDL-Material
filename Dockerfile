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
ENV NODE_VERSION=24.24.0 \
    NVM_VERSION=0.42.0 \
    NVM_DIR=/usr/local/nvm
ENV PATH="/usr/local/nvm/versions/node/v${NODE_VERSION}/bin/:${PATH}"

RUN mkdir -p "$NVM_DIR" && \
    curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v${NVM_VERSION}/install.sh | bash && \
    . "$NVM_DIR/nvm.sh" && \
    nvm install ${NODE_VERSION} && \
    nvm use v${NODE_VERSION} && \
    nvm alias default v${NODE_VERSION}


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
RUN NODE_DIR="/usr/local/nvm/versions/node/v${NODE_VERSION}" && \
    rm -rf "${NODE_DIR}/lib/node_modules/npm" \
           "${NODE_DIR}/lib/node_modules/corepack" \
           "${NODE_DIR}/bin/npm" \
           "${NODE_DIR}/bin/npx" \
           "${NODE_DIR}/bin/corepack"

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

# syntax=docker/dockerfile:1
#
# Always-on Claude Code for Unraid, reachable from any device via Remote Control.
# Runs as a normal user, keeps one tmux session with a "lobby" chat plus one chat per
# project folder, and keeps Claude Code self-updating inside the persisted home.
#
# Base: Node 22 on Debian 12. The major versions are pinned here; the weekly CI rebuild
# pulls the latest patch release of this base so OS security fixes arrive automatically.
FROM node:22-bookworm-slim

# Unraid's convention is nobody:users = 99:100, which also keeps files on the share
# readable over SMB. Override at build time if you need another owner.
ARG UID=99
ARG GID=100

# System packages. Adding one here needs an image rebuild; language packages (npm, pip,
# uv/pipx) do NOT, they install into the persisted home as the normal user.
RUN apt-get update && apt-get install -y --no-install-recommends \
      tmux \
      openssh-client \
      git \
      curl \
      wget \
      ca-certificates \
      gnupg \
      ripgrep \
      jq \
      less \
      nano \
      procps \
      tzdata \
      file \
      unzip \
      xz-utils \
      python3 \
      python3-venv \
      pipx \
      iproute2 \
      dnsutils \
      netcat-openbsd \
      libxml2-utils \
      rsync \
      zip \
      tree \
      sqlite3 \
      shellcheck \
      php-cli \
      build-essential \
    && rm -rf /var/lib/apt/lists/*

# Headless browser for screenshots and web UI tests, plus fonts so pages render properly
# (CJK for Japanese/Chinese/Korean titles, emoji, and Arial/Times-compatible Latin fonts).
# Installing chromium also brings the shared libraries (libnss3, libgbm, ...) that
# Playwright's and Puppeteer's own downloaded browsers need, which `playwright install-deps`
# could not add here because it needs root.
# Chromium's own sandbox needs user namespaces, which this locked-down container does not
# allow, so the wrapper adds --no-sandbox. The container itself is the sandbox.
RUN apt-get update && apt-get install -y --no-install-recommends \
      chromium \
      fonts-noto-cjk \
      fonts-noto-color-emoji \
      fonts-liberation \
    && rm -rf /var/lib/apt/lists/* \
    && echo 'export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --no-sandbox"' > /etc/chromium.d/no-sandbox

# GitHub CLI from GitHub's own apt repository.
RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update && apt-get install -y --no-install-recommends gh \
    && rm -rf /var/lib/apt/lists/*

# Fallback copy of Claude Code. On first start the entrypoint installs the self-updating
# native build into the persisted home (~/.local), which comes first on PATH. This copy is
# only used if that install fails; as a normal user it cannot update itself.
RUN npm install -g @anthropic-ai/claude-code && npm cache clean --force

# Organisation-level ("managed") settings. They override anything in the user's own
# settings and the claude user cannot edit them: bypass mode is disabled, and Claude's
# file tools may not read secrets kept in the home folder.
COPY managed-settings.json /etc/claude-code/managed-settings.json

# The normal user. /home/claude is replaced by the persisted bind mount at runtime.
RUN useradd --uid "${UID}" --gid "${GID}" --create-home --home-dir /home/claude \
      --shell /bin/bash claude \
    && mkdir -p /workspace \
    && chown "${UID}:${GID}" /workspace

COPY tmux.conf /usr/local/share/claude-code/tmux.conf
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY claude-projects /usr/local/bin/claude-projects
COPY claude-new-project /usr/local/bin/claude-new-project
RUN chmod 755 /usr/local/bin/entrypoint.sh /usr/local/bin/claude-projects /usr/local/bin/claude-new-project \
    && chmod 644 /etc/claude-code/managed-settings.json

# Set after the npm install above, so the fallback copy goes to /usr/local while anything
# the user installs later with `npm install -g` lands in the persisted home.
ENV HOME=/home/claude \
    PATH=/home/claude/.local/bin:/home/claude/.npm-global/bin:$PATH \
    NPM_CONFIG_PREFIX=/home/claude/.npm-global \
    TERM=xterm-256color \
    LANG=C.UTF-8

USER ${UID}:${GID}
WORKDIR /workspace

# Unhealthy if the tmux server holding the sessions is gone.
HEALTHCHECK --interval=1m --timeout=10s --start-period=3m \
  CMD tmux has-session -t "${TMUX_SESSION:-main}" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

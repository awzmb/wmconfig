# pasta (passt) - rootless network backend for nested podman.# Wolfi has no passt package and podman >= 6.0 dropped slirp4netns support, so
# build it from upstream.
# Single pinned base so updatecli generates exactly one pipeline per file
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS wolfi-base

FROM wolfi-base AS pasta-build

# Upstream lives on passt.top, not GitHub, so Renovate tracks it via git-tags
# (`git ls-remote`). Tags are dates plus the short commit hash, hence the regex
# versioning.
ARG PASST_VERSION="2026_07_28.f8df3f1"

# coreutils: the seccomp profile generator (seccomp.sh) needs `fmt`, which
# busybox does not provide.
# posix-libc-utils: the Makefile bakes the page size in via
# `-DPAGE_SIZE=$(shell getconf PAGE_SIZE)`. Without getconf that expands to
# nothing and every use of PAGE_SIZE fails to compile.
RUN apk add --no-cache build-base coreutils posix-libc-utils linux-headers git

# The tag name carries the commit it points at; git verifies object hashes on
# clone, so matching the two is the integrity check.
RUN set -eux; \
  git clone --depth 1 --branch "${PASST_VERSION}" https://passt.top/passt /tmp/passt; \
  cd /tmp/passt; \
  case "$(git rev-parse HEAD)" in "${PASST_VERSION##*.}"*) ;; \
  *) echo "passt ${PASST_VERSION} does not point at commit ${PASST_VERSION##*.}" >&2; exit 1 ;; esac; \
  BINS="passt pasta"; \
  if [ "$(uname -m)" = x86_64 ]; then BINS="$BINS passt.avx2 pasta.avx2"; fi; \
  make -j"$(nproc)" VERSION="${PASST_VERSION}" $BINS; \
  mkdir -p /out; \
  cp -d $BINS /out/

FROM wolfi-base AS build

RUN apk add --no-cache \
  ca-certificates \
  gnutar \
  curl

# pi (pi-rust): upstream installer picks the static musl build for the arch and
# verifies it against the release SHA256SUMS. Deliberately unpinned (latest).
RUN curl -fsSL https://raw.githubusercontent.com/yannelli/pi-rust/main/install.sh | PI_INSTALL_DIR=/usr/bin sh

# kyverno CLI: deliberately unpinned, resolves the latest release tag on every
# build via the releases/latest redirect (no API rate limit).
RUN set -eux; \
  case "$(uname -m)" in x86_64) ARCH=x86_64 ;; aarch64) ARCH=arm64 ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
  TAG=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/kyverno/kyverno/releases/latest); \
  TAG=${TAG##*/}; \
  F="kyverno-cli_${TAG}_linux_${ARCH}.tar.gz"; \
  cd /tmp; \
  curl -fsSLO "https://github.com/kyverno/kyverno/releases/download/${TAG}/${F}"; \
  curl -fsSL "https://github.com/kyverno/kyverno/releases/download/${TAG}/checksums.txt" | grep " ${F}\$" | sha256sum -c -; \
  tar xzf "${F}" kyverno; \
  install -m755 kyverno /usr/bin/kyverno

# github-mcp-server (GitHub's official MCP server, stdio transport): same
# unpinned latest-release + checksum pattern as kyverno.
RUN set -eux; \
  case "$(uname -m)" in x86_64) ARCH=x86_64 ;; aarch64) ARCH=arm64 ;; *) echo "unsupported arch" >&2; exit 1 ;; esac; \
  TAG=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/github/github-mcp-server/releases/latest); \
  TAG=${TAG##*/}; \
  F="github-mcp-server_Linux_${ARCH}.tar.gz"; \
  cd /tmp; \
  curl -fsSLO "https://github.com/github/github-mcp-server/releases/download/${TAG}/${F}"; \
  curl -fsSL "https://github.com/github/github-mcp-server/releases/download/${TAG}/github-mcp-server_${TAG#v}_checksums.txt" | grep " ${F}\$" | sha256sum -c -; \
  tar xzf "${F}" github-mcp-server; \
  install -m755 github-mcp-server /usr/bin/github-mcp-server

FROM wolfi-base

RUN apk add --no-cache \
  ca-certificates \
  curl \
  gh \
  git \
  helm \
  helm-docs \
  gcc \
  go \
  make \
  glibc \
  tzdata \
  rust \
  rust-analyzer \
  bash \
  nodejs \
  yarn \
  pnpm \
  shadow \
  opentofu \
  terragrunt \
  kustomize \
  cmake \
  openssl \
  ripgrep \
  jq \
  yq \
  uv \
  python3 \
  golangci-lint

# Rootless nested containers: podman plus the helpers it shells out to.
# fuse-overlayfs is the only storage driver that works unprivileged inside
# another container; netavark/aardvark-dns handle bridge networks and their
# DNS; shadow-subids provides newuidmap/newgidmap for the user namespace.
RUN apk add --no-cache \
  podman \
  crun \
  conmon \
  fuse-overlayfs \
  fuse3 \
  netavark \
  aardvark-dns \
  shadow-subids

COPY --from=build /usr/bin/pi /usr/bin/pi
COPY --from=build /usr/bin/kyverno /usr/bin/kyverno
COPY --from=build /usr/bin/github-mcp-server /usr/bin/github-mcp-server

# Describes this container (limits, installed tools, nested podman) to the
# agent. The entrypoint links it into pi's agent dir at start.
COPY skills/ /usr/share/pi/skills/

# Wrapper pi launches for the GitHub MCP server. An explicit GITHUB_TOKEN (e.g.
# a fine-grained read-only PAT passed through by the launcher) wins; otherwise
# the GitHub token of pi's Copilot login is read from auth.json at every start,
# so a /login github-copilot after container start is picked up on reconnect.
# That token belongs to the Copilot GitHub App and carries no OAuth scopes.
# --read-only hides every write tool regardless of what the token would allow.
RUN tee /usr/bin/github-mcp <<'EOF' && chmod +x /usr/bin/github-mcp
#!/bin/sh
if [ -z "${GITHUB_TOKEN:-}" ]; then
  AUTH_JSON="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/auth.json"
  GITHUB_TOKEN=$(jq -r '."github-copilot".refresh // empty | select(test("^gh[a-z]_"))' "$AUTH_JSON" 2>/dev/null)
fi
if [ -z "${GITHUB_TOKEN:-}" ]; then
  echo "github-mcp: no GITHUB_TOKEN and no Copilot login - run /login github-copilot in pi, then reconnect" >&2
  exit 1
fi
GITHUB_PERSONAL_ACCESS_TOKEN="$GITHUB_TOKEN" exec github-mcp-server stdio --read-only "$@"
EOF

# pasta binaries built in the stage above. passt prefers the AVX2 variant at
# runtime and falls back to the baseline build, so both ship on x86_64 (AVX2
# is x86-only, arm64 gets the baseline only); pasta/pasta.avx2
# are symlinks (argv[0] selects the mode).
COPY --from=pasta-build /out/ /usr/bin/

# Create a non-root user for better security and permissions
# User will have the same UID/GID as a typical default user on Linux (1000)
# This can be overridden at build time with --build-arg USER_ID=xxx --build-arg GROUP_ID=xxx
# NOTE: If running into problems, check your current UID/GID with `id -u` and `id -g`
ARG USER_ID=1000
ARG GROUP_ID=1000
ARG USERNAME=dev
RUN \
  # --- GROUP SETUP ---
  # Check if a group with the target GID already exists but has the wrong name.
  # If so, we must delete it first to "take over" the GID.
  if grep -q ":x:${GROUP_ID}:" /etc/group; then \
  EXISTING_GROUP_NAME=$(grep ":x:${GROUP_ID}:" /etc/group | cut -d: -f1); \
  if [ "$EXISTING_GROUP_NAME" != "$USERNAME" ]; then \
  delgroup "$EXISTING_GROUP_NAME"; \
  fi; \
  fi && \
  # Ensure our desired group exists. `addgroup` will fail if the GID is taken,
  # which we handled above. It will also fail if the group name already exists,
  # which is fine. The `|| true` makes this command idempotent.
  addgroup -g "$GROUP_ID" -S "$USERNAME" >/dev/null 2>&1 || true && \
  \
  # --- USER SETUP ---
  # Check if a user with the target UID already exists but has the wrong name.
  # If so, we must delete it first to "take over" the UID.
  if grep -q ":x:${USER_ID}:" /etc/passwd; then \
  EXISTING_USER_NAME=$(grep ":x:${USER_ID}:" /etc/passwd | cut -d: -f1); \
  if [ "$EXISTING_USER_NAME" != "$USERNAME" ]; then \
  deluser "$EXISTING_USER_NAME"; \
  fi; \
  fi && \
  # Ensure our desired user exists.
  # -D: Don't assign a password
  # -S: Create a system user
  # -h: Set home directory
  # -s: Set shell
  # -G: Add to group (primary group)
  # -u: Set UID
  adduser -D -S -h "/home/$USERNAME" -s /bin/bash -G "$USERNAME" -u "$USER_ID" "$USERNAME" >/dev/null 2>&1 || true

# --- ROOTLESS PODMAN: USER NAMESPACE ---
# Subordinate UID/GID range for the user. Must stay within 0-65535 (the outer
# rootless-container user namespace limit) and must NOT include the user's own
# UID - Podman rejects subuid ranges that overlap it. Starting right above
# USER_ID and running to 65534 gives nested containers the largest usable range.
RUN set -eu; \
  SUB_START=$((USER_ID + 1)); \
  SUB_COUNT=$((65535 - SUB_START)); \
  echo "${USERNAME}:${SUB_START}:${SUB_COUNT}" > /etc/subuid; \
  echo "${USERNAME}:${SUB_START}:${SUB_COUNT}" > /etc/subgid; \
  # newuidmap/newgidmap must be setuid-root so crun can invoke them as the user.
  # Wolfi/Chainguard strips setuid bits at install time; restore them here.
  chmod u+s /usr/bin/newuidmap /usr/bin/newgidmap

# --- ROOTLESS PODMAN: STORAGE DIRS ---
# Baked into the image layer and owned by the user, so nothing has to be created
# at container start. runroot must NOT live under /run: for bridge networks
# rootless podman runs netavark/aardvark-dns in a private mount namespace with an
# empty dir bind-mounted over /run, which would hide it ("failed to create
# aardvark-dns directory").
# tmp_dir: Podman appends libpod/tmp/ for pause.pid and other runtime state.
RUN mkdir -p \
  /var/lib/containers/storage \
  /var/lib/containers/tmp/containers \
  /var/lib/containers/tmp/libpod/tmp && \
  chown -R "${USER_ID}:${GROUP_ID}" /var/lib/containers

# fuse-overlayfs is what makes overlay storage work inside another container.
# It needs /dev/fuse passed in; when that is missing the entrypoint below falls
# back to the vfs driver.
# ignore_chown_errors: if the outer namespace maps only a single UID, lchown for
# any other UID would fail; ignoring is the standard rootless-in-container
# workaround.
RUN mkdir -p /etc/containers && tee /etc/containers/storage.conf <<EOF
[storage]
driver = "overlay"
runroot = "/var/lib/containers/tmp/containers"
graphroot = "/var/lib/containers/storage"
[storage.options]
ignore_chown_errors = "true"
[storage.options.overlay]
mount_program = "/usr/bin/fuse-overlayfs"
EOF

# pasta for rootless networking: works without CNI or host network access, and
# is the only supported rootless network backend as of podman 6.0 (slirp4netns
# was dropped).
RUN tee /etc/containers/containers.conf <<EOF
[network]
default_rootless_network_cmd = "pasta"

[engine]
# Redirect Podman's tmp dir away from /run/user/<uid>/libpod/tmp, which lives on
# a tmpfs and is empty at container start.
tmp_dir = "/var/lib/containers/tmp"
EOF

# Search Docker Hub for unqualified image names (e.g. "ubuntu" -> "docker.io/library/ubuntu").
RUN tee /etc/containers/registries.conf <<EOF
unqualified-search-registries = ["docker.io"]
EOF

# XDG_RUNTIME_DIR: rootless Podman uses this for socket/pid files and it must
# exist at container start. /run/user/<uid> lives on a tmpfs and is empty, so
# point at the directory baked in above.
ENV XDG_RUNTIME_DIR=/var/lib/containers/tmp

# Nested podman needs /dev/fuse for fuse-overlayfs and /dev/net/tun for pasta.
# Neither is guaranteed: the host decides via --device. The overlay driver still
# initialises without /dev/fuse and only fails once a container is created, so
# storage.conf's driver_priority provides no fallback - the driver has to be
# chosen up front, which is why this runs at start rather than at build.
RUN tee /usr/bin/container-entrypoint <<'EOF' && chmod +x /usr/bin/container-entrypoint
#!/bin/sh
if [ ! -e /dev/fuse ]; then
  # vfs needs no fuse and no privileges. It copies every layer instead of
  # stacking them, so it is slower and heavier on disk - correctness over speed.
  export STORAGE_DRIVER=vfs
  echo "warn: /dev/fuse missing - nested podman falling back to vfs storage (slow). Pass --device /dev/fuse for overlay." >&2
fi
if [ ! -e /dev/net/tun ]; then
  echo "warn: /dev/net/tun missing - pasta cannot create a netns, nested containers need --network host. Pass --device /dev/net/tun." >&2
fi
# ~/.pi is bind-mounted from the host, so the MCP config cannot be baked into
# the image. Register the GitHub server once if mcp.json lacks it.
# Opt out with PI_GITHUB_MCP=0.
if [ "${PI_GITHUB_MCP:-1}" != 0 ]; then
  MCP_JSON="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/mcp.json"
  if ! jq -e '.mcpServers.github' "$MCP_JSON" >/dev/null 2>&1; then
    pi mcp add github \
      --description "GitHub: repos, issues, pull requests, actions, code search" \
      -- github-mcp >/dev/null || echo "warn: could not register GitHub MCP server" >&2
  fi
fi
# Same reason for the description of this container (limits, installed tools,
# nested podman): link the file baked into the image into the mounted agent
# dir, so it always matches the image. As APPEND_SYSTEM.md pi appends it to the
# system prompt of every session. (--append-system-prompt and --skill are no
# option: placed before a subcommand such as `mcp` they turn it into a prompt.)
# Only a missing file or an earlier symlink is replaced. If the host has its
# own APPEND_SYSTEM.md, the file is offered as an on-demand skill instead.
AGENT_DIR="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
ENV_SKILL=/usr/share/pi/skills/container-environment
APPEND="$AGENT_DIR/APPEND_SYSTEM.md"
SKILL_LINK="$AGENT_DIR/skills/container-environment"
if [ -f "$ENV_SKILL/SKILL.md" ]; then
  if [ -L "$APPEND" ] || [ ! -e "$APPEND" ]; then
    mkdir -p "$AGENT_DIR" && ln -sfn "$ENV_SKILL/SKILL.md" "$APPEND" || echo "warn: could not link $APPEND" >&2
    # Already in every prompt: do not list it as a skill as well.
    if [ -L "$SKILL_LINK" ]; then rm -f "$SKILL_LINK"; fi
  elif [ -L "$SKILL_LINK" ] || [ ! -e "$SKILL_LINK" ]; then
    mkdir -p "$AGENT_DIR/skills" && ln -sfn "$ENV_SKILL" "$SKILL_LINK" || echo "warn: could not link $SKILL_LINK" >&2
  fi
fi
exec pi "$@"
EOF

USER ${USERNAME}
WORKDIR /home/${USERNAME}

ENTRYPOINT ["/usr/bin/container-entrypoint"]

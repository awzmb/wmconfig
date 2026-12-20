# Single pinned base so updatecli generates exactly one pipeline per file
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS wolfi-base

FROM wolfi-base AS build

RUN apk add --no-cache \
  ca-certificates \
  gnutar \
  curl

WORKDIR /download

RUN ARCH=$(uname -m) && \
  case ${ARCH} in \
  arm64|aarch64|armv8l) ARCH=aarch64 ;; \
  amd64|x86_64) ARCH=x86_64 ;; \
  *) echo "Unsupported architecture ${ARCH}" && exit 1 ;; \
  esac && \
  mkdir -p /usr/local/bin && \
  COYOTE_ARCHIVE="coyote-${ARCH}-unknown-linux-musl.tar.gz" && \
  curl -fSL --output "/download/${COYOTE_ARCHIVE}" --url "https://github.com/Dark-Alex-17/coyote/releases/latest/download/${COYOTE_ARCHIVE}" && \
  tar xf /download/${COYOTE_ARCHIVE} -C /download && \
  mv /download/coyote /usr/local/bin && \
  chmod +x /usr/local/bin/coyote

FROM wolfi-base

COPY --from=build /usr/local/bin/coyote /bin/coyote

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

USER ${USERNAME}
WORKDIR /home/${USERNAME}

ENTRYPOINT ["coyote"]

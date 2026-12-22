FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5

# azure-cli is not packaged for Wolfi, so install it from PyPI into an
# isolated, root-owned venv managed by uv.
RUN apk add --no-cache \
  ca-certificates \
  openssh \
  python-3.13 \
  uv

ENV UV_TOOL_DIR=/opt/uv-tools \
  UV_TOOL_BIN_DIR=/usr/local/bin
RUN uv tool install --no-cache --python /usr/bin/python3.13 azure-cli

ARG USER_ID=1000
ARG GROUP_ID=1000
ARG USERNAME=dev
RUN \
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
  adduser -D -S -h "/home/$USERNAME" -s /bin/bash -G "$USERNAME" -u "$USER_ID" "$USERNAME" >/dev/null 2>&1 || true && \
  \
  # --- AUTH STATE ---
  # Fixed path, independent of the user's home dir (which need not match the
  # host's under --userns=keep-id). Pre-created with the right owner so a named
  # volume mounted here inherits it instead of being created root-owned.
  install -d -m 0700 -o "$USER_ID" -g "$GROUP_ID" /azure-config

USER ${USERNAME}
WORKDIR /home/${USERNAME}

# Everything az persists lives in AZURE_CONFIG_DIR: the MSAL token cache
# (msal_token_cache.json, service principal secrets), azureProfile.json,
# config and installed extensions. The ./az wrapper mounts the named volume
# "az-config" here to keep logins across runs.
ENV AZURE_CONFIG_DIR=/azure-config
VOLUME /azure-config

ENTRYPOINT ["az"]

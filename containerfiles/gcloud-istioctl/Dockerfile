# Wolfi no longer ships an istioctl package, so fetch the upstream release.
# Single pinned base so updatecli generates exactly one pipeline per file
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:4e576f566f8cc4dba371eeb9fc83e919c39287a4ef70262ae1ecf02067db224d AS wolfi-base

FROM wolfi-base AS build

RUN apk add --no-cache ca-certificates curl

# The version is whatever GitHub's "latest release" redirects to (this avoids
# the rate-limited API).
# The checksum comes from the same release, so it guards against a corrupted
# download rather than a compromised release.
RUN set -eux; \
  case "$(uname -m)" in \
  x86_64|amd64) ARCH=amd64 ;; \
  aarch64|arm64) ARCH=arm64 ;; \
  *) echo "Unsupported architecture $(uname -m)" >&2; exit 1 ;; \
  esac; \
  ISTIO_VERSION="$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/istio/istio/releases/latest)"; \
  ISTIO_VERSION="${ISTIO_VERSION##*/}"; \
  case "${ISTIO_VERSION}" in [0-9]*.[0-9]*.[0-9]*) ;; \
  *) echo "Could not resolve latest istio version: '${ISTIO_VERSION}'" >&2; exit 1 ;; esac; \
  ARCHIVE="istioctl-${ISTIO_VERSION}-linux-${ARCH}.tar.gz"; \
  URL="https://github.com/istio/istio/releases/download/${ISTIO_VERSION}"; \
  cd /tmp; \
  curl -fsSLO "${URL}/${ARCHIVE}"; \
  curl -fsSLO "${URL}/${ARCHIVE}.sha256"; \
  sha256sum -c "${ARCHIVE}.sha256"; \
  tar -xzf "${ARCHIVE}" istioctl; \
  install -m 0755 istioctl /usr/bin/istioctl; \
  istioctl version --remote=false

FROM wolfi-base

RUN apk add --no-cache \
  kubectl \
  gke-gcloud-auth-plugin

COPY --from=build /usr/bin/istioctl /usr/bin/istioctl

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
  adduser -D -S -h "/home/$USERNAME" -s /bin/bash -G "$USERNAME" -u "$USER_ID" "$USERNAME" >/dev/null 2>&1 || true

USER ${USERNAME}
WORKDIR /home/${USERNAME}

ENTRYPOINT ["istioctl"]

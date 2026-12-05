FROM cgr.dev/chainguard/wolfi-base:latest@sha256:cc7d4006ee760d035bbfb8475cabbed324d2ee400bfce8972742a318608d31fd AS build

RUN apk add --no-cache ca-certificates curl unzip

ARG PLATFORM_TOOLS_URL=https://dl.google.com/android/repository/platform-tools-latest-linux.zip
ARG CMDLINE_TOOLS_URL=https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip

RUN mkdir -p /opt/android-sdk && cd /opt/android-sdk \
  && curl -fsSL -o pt.zip "${PLATFORM_TOOLS_URL}" && unzip -q pt.zip && rm pt.zip \
  && mkdir -p cmdline-tools && cd cmdline-tools \
  && curl -fsSL -o clt.zip "${CMDLINE_TOOLS_URL}" && unzip -q clt.zip && rm clt.zip \
  && mv cmdline-tools latest

RUN apk add --no-cache build-base git python-3.12 python-3.12-dev py3.12-pip

# ponytail: pinned, upstream master 2ce7cf2 crashes on import (NameError: ModuleType); bump when fixed
ARG EDL_REF=c3d1dd31cd9b7c98e285fd5cf813cca5b5dd6d81
# ponytail: editable install because edl resolves Loaders/ relative to its source tree
RUN git clone -q https://github.com/bkerler/edl /opt/edl && cd /opt/edl \
  && git checkout -q "${EDL_REF}" \
  && git submodule update -q --init --depth 1 \
  && rm -rf .git Loaders/.git \
  && python3.12 -m venv /opt/edl/.venv \
  && /opt/edl/.venv/bin/pip install -q --no-cache-dir -r requirements.txt -e .

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:cc7d4006ee760d035bbfb8475cabbed324d2ee400bfce8972742a318608d31fd

RUN apk add --no-cache \
  bash \
  ca-certificates \
  curl \
  glibc \
  libusb \
  openjdk-21-default-jdk \
  python-3.12 \
  unzip \
  zip

COPY --from=build /opt/android-sdk /opt/android-sdk
COPY --from=build /opt/edl /opt/edl

ENV ANDROID_HOME=/opt/android-sdk \
  ANDROID_SDK_ROOT=/opt/android-sdk \
  PATH=/opt/edl/.venv/bin:/opt/android-sdk/platform-tools:/opt/android-sdk/cmdline-tools/latest/bin:/usr/local/sbin:/usr/local/bin:/usr/bin:/usr/sbin:/sbin:/bin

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
  addgroup -g "$GROUP_ID" -S "$USERNAME" >/dev/null 2>&1 || true && \
  \
  # Check if a user with the target UID already exists but has the wrong name.
  if grep -q ":x:${USER_ID}:" /etc/passwd; then \
  EXISTING_USER_NAME=$(grep ":x:${USER_ID}:" /etc/passwd | cut -d: -f1); \
  if [ "$EXISTING_USER_NAME" != "$USERNAME" ]; then \
  deluser "$EXISTING_USER_NAME"; \
  fi; \
  fi && \
  adduser -D -S -h "/home/$USERNAME" -s /bin/bash -G "$USERNAME" -u "$USER_ID" "$USERNAME" >/dev/null 2>&1 || true

# ponytail: SDK owned by the user so sdkmanager can install packages in place
RUN chown -R "${USER_ID}:${GROUP_ID}" /opt/android-sdk

USER ${USERNAME}
WORKDIR /home/${USERNAME}

# ponytail: no ENTRYPOINT so `podman run <img> adb devices` works, bare run gives a shell
CMD ["/bin/bash"]

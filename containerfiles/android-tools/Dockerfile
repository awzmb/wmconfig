FROM cgr.dev/chainguard/wolfi-base:latest@sha256:cc7d4006ee760d035bbfb8475cabbed324d2ee400bfce8972742a318608d31fd AS build

RUN apk add --no-cache ca-certificates curl unzip

ARG PLATFORM_TOOLS_URL=https://dl.google.com/android/repository/platform-tools-latest-linux.zip
ARG CMDLINE_TOOLS_URL=https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip

# Google ships Linux platform-tools for x86_64 only. Elsewhere (arm64) build
# adb/fastboot from nmeum/android-tools, the source distros package them from.
ARG ANDROID_TOOLS_VERSION=37.0.0p1
ARG ANDROID_TOOLS_SHA256=2c6de1abe16b211c7d9f59276217e14fd9e0e18b20e331d3c84358f5dffd576e
RUN mkdir -p /opt/android-sdk && cd /opt/android-sdk \
  && if [ "$(uname -m)" = x86_64 ]; then \
  curl -fsSL -o pt.zip "${PLATFORM_TOOLS_URL}" && unzip -q pt.zip && rm pt.zip; \
  else \
  apk add --no-cache build-base cmake samurai pkgconf perl linux-headers \
  brotli-dev lz4-dev pcre2-dev zstd-dev protobuf-dev libusb-dev fmt-dev gtest-dev \
  && F="android-tools-${ANDROID_TOOLS_VERSION}.tar.xz" \
  && curl -fsSL -o "/tmp/$F" "https://github.com/nmeum/android-tools/releases/download/${ANDROID_TOOLS_VERSION}/$F" \
  && echo "${ANDROID_TOOLS_SHA256}  /tmp/$F" | sha256sum -c - \
  && tar xJf "/tmp/$F" -C /tmp && cd "/tmp/android-tools-${ANDROID_TOOLS_VERSION}" \
  && cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  && cmake --build build --target adb fastboot \
  && install -D -m755 -t /opt/android-sdk/platform-tools build/vendor/adb build/vendor/fastboot \
  # ponytail: the runtime stage apk-adds these sonames, so build and runtime lib versions can't drift
  && readelf -d build/vendor/adb build/vendor/fastboot | sed -n 's/.*Shared library: \[\(.*\)\]/so:\1/p' | sort -u > /opt/android-sdk/platform-tools/.apk-deps \
  && cd /opt/android-sdk && rm -rf /tmp/android-tools*; \
  fi \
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

# ponytail: Wolfi has no usbutils package, so build lsusb from source
ARG USBUTILS_REF=v020
RUN apk add --no-cache meson ninja-build pkgconf libusb-dev libudev-dev \
  && git -c advice.detachedHead=false clone -q --depth 1 -b "${USBUTILS_REF}" https://github.com/gregkh/usbutils /tmp/usbutils \
  && cd /tmp/usbutils && meson setup build && ninja -C build lsusb \
  && install -D build/lsusb /opt/usbutils/lsusb

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:cc7d4006ee760d035bbfb8475cabbed324d2ee400bfce8972742a318608d31fd

RUN apk add --no-cache \
  bash \
  build-base \
  ca-certificates \
  curl \
  glibc \
  libudev \
  libusb \
  # ponytail: only for the unversioned libusb-1.0.so symlink that runtime tools dlopen
  libusb-dev \
  openjdk-21-default-jdk \
  python-3.12 \
  # ponytail: compiler + headers so scripts like flash_nx809j_stock.sh can build pylzma at runtime
  python-3.12-dev \
  unzip \
  zip \
  uv

COPY --from=build /opt/android-sdk /opt/android-sdk
RUN f=/opt/android-sdk/platform-tools/.apk-deps; if [ -f "$f" ]; then apk add --no-cache $(cat "$f") && rm "$f"; fi
COPY --from=build /opt/edl /opt/edl
COPY --from=build /opt/usbutils/lsusb /usr/bin/lsusb
COPY --chmod=755 flash_nx809j_stock.sh /usr/local/bin/flash_nx809j_stock.sh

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

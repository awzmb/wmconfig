# Single pinned base so updatecli generates exactly one pipeline per file
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS wolfi-base

FROM wolfi-base AS build

RUN apk add --no-cache ca-certificates curl unzip git jq

# Versions are resolved at build time, see gh-ref.sh. Rebuild with --no-cache to pick up new ones.
COPY --chmod=755 gh-ref.sh /usr/local/bin/gh-ref

ARG PLATFORM_TOOLS_URL=https://dl.google.com/android/repository/platform-tools-latest-linux.zip

# Google ships Linux platform-tools for x86_64 only. Elsewhere (arm64) build
# adb/fastboot from nmeum/android-tools, the source distros package them from.
RUN mkdir -p /opt/android-sdk && cd /opt/android-sdk \
  && if [ "$(uname -m)" = x86_64 ]; then \
  curl -fsSL -o pt.zip "${PLATFORM_TOOLS_URL}" && unzip -q pt.zip && rm pt.zip; \
  else \
  apk add --no-cache build-base cmake pkgconf perl linux-headers \
  brotli-dev lz4-dev pcre2-dev zstd-dev protobuf-dev libusb-dev fmt-dev gtest-dev \
  # ponytail: release tarball bundles the AOSP sources; fails if gh-ref falls back to a commit, clone recursively then
  && V=$(gh-ref nmeum/android-tools) && F="android-tools-${V}.tar.xz" \
  && curl -fsSL -o "/tmp/$F" "https://github.com/nmeum/android-tools/releases/download/${V}/$F" \
  && tar xJf "/tmp/$F" -C /tmp && cd "/tmp/android-tools-${V}" \
  && cmake -B build -DCMAKE_BUILD_TYPE=Release \
  && cmake --build build -j"$(nproc)" --target adb fastboot \
  && install -D -m755 -t /opt/android-sdk/platform-tools build/vendor/adb build/vendor/fastboot \
  # ponytail: the runtime stage apk-adds these sonames, so build and runtime lib versions can't drift
  && readelf -d build/vendor/adb build/vendor/fastboot | sed -n 's/.*Shared library: \[\(.*\)\]/so:\1/p' | sort -u > /opt/android-sdk/platform-tools/.apk-deps \
  && cd /opt/android-sdk && rm -rf /tmp/android-tools*; \
  fi \
  && CLT=$(curl -fsSL https://dl.google.com/android/repository/repository2-1.xml | grep -o 'commandlinetools-linux-[0-9]*_latest.zip' | sort -t- -k3 -n | tail -1) \
  && mkdir -p cmdline-tools && cd cmdline-tools \
  && curl -fsSL -o clt.zip "https://dl.google.com/android/repository/${CLT}" && unzip -q clt.zip && rm clt.zip \
  && mv cmdline-tools latest

RUN apk add --no-cache build-base python-3.12 python-3.12-dev py3.12-pip

# ponytail: editable install because edl resolves Loaders/ relative to its source tree
RUN git clone -q https://github.com/bkerler/edl /opt/edl && cd /opt/edl \
  && git -c advice.detachedHead=false checkout -q "$(gh-ref bkerler/edl)" \
  && git submodule update -q --init --depth 1 \
  && rm -rf .git Loaders/.git \
  && python3.12 -m venv /opt/edl/.venv \
  && /opt/edl/.venv/bin/pip install -q --no-cache-dir -r requirements.txt -e .

# ponytail: Wolfi has no usbutils package, so build lsusb from source
RUN apk add --no-cache meson ninja-build pkgconf libusb-dev libudev-dev \
  && git clone -q https://github.com/gregkh/usbutils /tmp/usbutils && cd /tmp/usbutils \
  && git -c advice.detachedHead=false checkout -q "$(gh-ref gregkh/usbutils)" \
  && meson setup build && ninja -C build lsusb \
  && install -D build/lsusb /opt/usbutils/lsusb

FROM wolfi-base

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

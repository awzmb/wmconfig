#!/bin/sh
set -eu

INSTALL_DIR=/usr/bin
TMP_DIR=$(mktemp -d)

if [ -z "${ARCH:-}" ]; then
  ARCH=$(uname -m)
fi
case ${ARCH} in
  arm64|aarch64|armv8l)
    ARCH=arm64
    ;;
  amd64|x86_64)
    ARCH=amd64
    ;;
  *)
    echo "Unsupported architecture ${ARCH}" >&2
    exit 1
esac

mkdir -p ${INSTALL_DIR}

OS=$(uname -s | tr '[:upper:]' '[:lower:]')
KUBELOGIN_ARCHIVE="kubelogin_${OS}_${ARCH}.zip"
curl -fL --retry 5 --retry-all-errors --connect-timeout 15 \
  --output "${TMP_DIR}/${KUBELOGIN_ARCHIVE}" \
  --url "https://github.com/int128/kubelogin/releases/latest/download/${KUBELOGIN_ARCHIVE}"
unzip ${TMP_DIR}/${KUBELOGIN_ARCHIVE} -d ${TMP_DIR}
mv ${TMP_DIR}/kubelogin ${INSTALL_DIR}/kubectl-oidc_login
chmod +x ${INSTALL_DIR}/kubectl-oidc_login
which kubectl-oidc_login

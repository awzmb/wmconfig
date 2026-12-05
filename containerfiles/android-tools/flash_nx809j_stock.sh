#!/usr/bin/env bash
# Flash stock RedMagicOS cn_1123mr1 to RedMagic 11 Pro (NX809J) over EDL 9008 on Linux.
# Usage: ./flash_nx809j_stock.sh [workdir]   (needs ~40 GB free: 18 GB parts + 18 GB super.img)
# Requires: curl, sha256sum, tar, uv, libusb. Device must be in EDL (adb reboot edl).
#
# Uses the factory rawprogram*/patch* XMLs, i.e. a full QFIL-style restore incl. GPT on all
# 6 LUNs. Device-unique partitions (persist, modemst1/2, fsg, fsc, keystore, devinfo...) are
# NOT in the XMLs and stay untouched. Bootloader lock state is not changed by this script.
set -euo pipefail

REL=https://github.com/BH3GEI/redmagic-nx809j-root-skill/releases/download/firmware-cn_1123mr1
WORK=${1:-./nx809j-stock}
mkdir -p "$WORK" && WORK=$(cd "$WORK" && pwd)  # portable: BSD/busybox realpath lack -m
FW=$WORK/fw/cn_1123mr1
IMG=$FW/images
EDL_DIR=$WORK/edl
PARTS=(aa ab ac ad ae af ag ah ai aj)

die() { echo "[-] $*" >&2; exit 1; }
for c in curl sha256sum tar uv; do command -v "$c" >/dev/null || die "missing tool: $c"; done
# edlclient pulls pylzma, which builds from source and needs a C compiler
command -v cc >/dev/null || { CC=$(command -v gcc || command -v clang) || die "missing C compiler (cc/gcc/clang) to build pylzma"; export CC; }
mkdir -p "$WORK" && cd "$WORK"

# BusyBox sha256sum lacks --ignore-missing: check only lines whose file exists
check_present() { while read -r h n; do n=${n#\*}; if [[ -f $n ]]; then echo "$h  $n"; fi; done < SHA256SUMS.txt | sha256sum -c; }
get() { echo "[*] $1"; curl -fL --retry 5 -C - -o "$1" "$REL/$1"; }

# 1. Firmware (minus super) + pinned EDL client
get SHA256SUMS.txt
get SUPER_ORIGINAL.sha256
for f in firmware-cn_1123mr1-no-super.tar.gz bkerler-edl.tar.gz bkerler-edl.sha256; do get "$f"; done
check_present
sha256sum -c bkerler-edl.sha256 2>/dev/null || echo "[!] could not verify bkerler-edl.sha256 format, continuing"

[[ -d $FW ]] || { mkdir -p fw && tar xzf firmware-cn_1123mr1-no-super.tar.gz -C fw; }
[[ -f $EDL_DIR/edl.py ]] || { mkdir -p "$EDL_DIR" && tar xzf bkerler-edl.tar.gz -C "$EDL_DIR"; }
# ZTE firehose rejects every command ("Tool doesn't come from ZTE") unless <configure> carries Oem="ZTE"
FH=$EDL_DIR/edlclient/Library/firehose.py
grep -q 'Oem=\\"ZTE\\"' "$FH" || sed -i 's|f"Verbose=\\"0\\" " + \\|f"Oem=\\"ZTE\\" Verbose=\\"0\\" " + \\|' "$FH"
grep -q 'Oem=\\"ZTE\\"' "$FH" || die "failed to patch $FH for ZTE firehose"

# 2. super.img (skip if already assembled and verified)
SUPER_SHA=$(awk '{print $1}' SUPER_ORIGINAL.sha256)
if ! { [[ -f $IMG/super.img ]] && echo "$SUPER_SHA  $IMG/super.img" | sha256sum -c >/dev/null 2>&1; }; then
  for p in "${PARTS[@]}"; do get "super.img.part.$p"; done
  check_present
  echo "[*] assembling super.img"
  cat "${PARTS[@]/#/super.img.part.}" > "$IMG/super.img"
  echo "$SUPER_SHA  $IMG/super.img" | sha256sum -c || die "super.img checksum mismatch"
  rm -f super.img.part.*  # ponytail: frees 18 GB; rerun re-downloads only if super.img is lost
fi

# Every file referenced by the XMLs must exist; edl's qfil only logs missing files and carries on.
for f in $(grep -ohE 'filename="[^"]+"' "$IMG"/rawprogram{0..5}.xml | cut -d'"' -f2 | sort -u); do
  [[ -f $IMG/$f ]] || die "missing image: $f"
done

# 3. Wait for EDL 9008
echo "[*] Waiting for Qualcomm 9008 (05c6:9008). Use 'adb reboot edl' or the key combo."
until grep -qs 9008 /sys/bus/usb/devices/*/idProduct; do sleep 1; done
echo "[+] EDL device found"

read -rp "[?] This overwrites ALL firmware partitions and GPTs on the phone. Type YES to flash: " ok
[[ $ok == YES ]] || die "aborted"

edl() { uv run --managed-python --python 3.12 --project "$EDL_DIR" python "$EDL_DIR/edl.py" --loader="$FW/devprg/qsahara_device_programmer.xml" "$@"; }

# 4. Flash (one Sahara/Firehose session) + reboot
edl --memory=ufs qfil rawprogram0.xml,rawprogram1.xml,rawprogram2.xml,rawprogram3.xml,rawprogram4.xml,rawprogram5.xml \
         patch0.xml,patch1.xml,patch2.xml,patch3.xml,patch4.xml,patch5.xml "$IMG"
echo "[*] Resetting (a USBError on reset is normal)"
edl reset || true
echo "[+] Done. First boot can take several minutes."

#!/usr/bin/env bash
# Install Valve's native ARM64 Steam client on Arch Linux ARM (aarch64).
#
# - Steam client: bins_linuxarm64_linuxarm64 from Valve's linux_arm64_publicbeta
#   manifest, extracted to ~/.local/share/Steam. The client updates itself
#   afterwards. Stable lacks the arm64 Steam Runtime, so this branch is required.
# - x86_64 Linux games: Steam ships its own FEX. It needs an x86_64 rootfs at
#   /usr/share/guestos/fex-mesa, so FEX's official Arch SquashFS is extracted
#   to ~/.local/share/fex-emu/RootFS/ArchLinux and linked there.
# - Windows games: the latest GE-Proton aarch64 build is installed into
#   ~/.local/share/Steam/compatibilitytools.d (older copies are replaced).
#
# Modeled after Armbian's module_steam (armbian/configng). Run as the desktop
# user, not as root; sudo is used for pacman and the few system-wide links.
set -euo pipefail

STEAM_CDN="https://client-update.steamstatic.com"
# Only this branch ships the arm64 Steam Runtime (steamrtarm64/pv-runtime);
# without it the client runs on the host and fails to load steamui.so (gtk2).
# The client replaces branch names without a "linux_arm64_" prefix (e.g.
# "publicbeta") with a hardcoded branch that currently matches stable.
STEAM_BRANCH="linux_arm64_publicbeta"
FEX_LINKS="https://rootfs.fex-emu.gg/RootFS_links.json"
FEX_GUEST_PATH="/usr/share/guestos/fex-mesa"
LIBVPX_LINK="/usr/lib/libvpx.so.6"
PROTON_GE_API="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest"
PROTON_GE_GLOB="GE-Proton*-aarch64"
PACKAGES=(curl jq libarchive squashfs-tools xxhash ibus libva openal libvpx)

STEAM_ROOT="$HOME/.local/share/Steam"
STEAM_DOT="$HOME/.steam"
STEAM_CLIENT="$STEAM_ROOT/steamrtarm64/steam"
STEAM_COMPAT="$STEAM_ROOT/compatibilitytools.d"
DESKTOP_FILE="$HOME/.local/share/applications/steam.desktop"
ENV_FILE="$HOME/.config/environment.d/steam-fex.conf"
FEX_ROOT="$HOME/.local/share/fex-emu/RootFS"
FEX_DEST="$FEX_ROOT/ArchLinux"
FEX_MARKER="$FEX_ROOT/ArchLinux.hash"
STATE_DIR="$HOME/.local/share/steam-arm64-installer"
LIBVPX_MARKER="$STATE_DIR/libvpx-link"
LAUNCHER="$STATE_DIR/steam"

ACTION=install
ASSUME_YES=0
BOOTSTRAP=1

usage() {
    cat <<EOF
Usage: ${0##*/} [options]

Install Valve's native ARM64 Steam client on Arch Linux ARM.
Running it again updates the FEX rootfs and GE-Proton; the client updates itself.

Options:
  -n, --no-bootstrap  Skip the first 'steam -deckard -exitsteam' run
  -u, --uninstall     Remove client, GE-Proton, FEX rootfs and launcher; keep games and userdata
  -p, --purge         Like --uninstall, but also delete ~/.local/share/Steam and ~/.steam
  -y, --yes           Do not ask for confirmation
  -h, --help          Show this help
EOF
}

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

confirm() {
    [[ $ASSUME_YES -eq 1 ]] && return 0
    local reply
    read -r -p "$1 [y/N] " reply
    [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]
}

fetch() { curl -fL --retry 5 --retry-delay 2 -o "$2" "$1"; }

# Print "file sha2" of one entry in a Steam client manifest (VDF).
manifest_entry() {
    awk -v key="\"$2\"" '
        $1 == key { inside = 1; next }
        inside && $1 == "}" { exit }
        inside && $1 == "\"file\"" { gsub(/"/, "", $2); file = $2 }
        inside && $1 == "\"sha2\"" { gsub(/"/, "", $2); sha = $2 }
        END { if (file == "" || sha == "") exit 1; print file, sha }
    ' <<<"$1"
}

# FEX publishes XXH3-64 (seed 0) hashes without leading zeros.
xxh3() {
    local sum
    sum=$(xxhsum -H3 <"$1" | awk '{print ($1 ~ /^XXH3_/) ? $1 : $NF}')
    sum=${sum#XXH3_}
    pad16 "$sum"
}
pad16() { local h=${1,,}; printf '%016s\n' "${h#0x}" | tr ' ' 0; }

check_system() {
    [[ $(uname -s) == Linux ]] || die "this script only supports Linux"
    [[ $(uname -m) == aarch64 ]] || die "this script is for aarch64 (arm64), found $(uname -m)"
    [[ $EUID -ne 0 ]] || die "run as your desktop user, not root (sudo is used where needed)"
    command -v pacman >/dev/null || die "pacman not found; this script targets Arch Linux ARM"
    command -v sudo >/dev/null || die "sudo is required"
}

install_packages() {
    log "Installing host packages: ${PACKAGES[*]}"
    sudo pacman -S --needed --noconfirm "${PACKAGES[@]}"
}

# The ARM64 client links against libvpx.so.6; Arch ships a newer soname.
libvpx_shim() {
    [[ -e $LIBVPX_LINK ]] && return 0
    local candidate="" lib
    for lib in /usr/lib/libvpx.so.[0-9]*; do
        [[ -e $lib && ${lib##*/} != libvpx.so.6 ]] && candidate+="${lib##*/}"$'\n'
    done
    candidate=$(printf '%s' "$candidate" | sort -V | tail -n1)
    if [[ -z $candidate ]]; then
        warn "no libvpx library found; Steam may fail to start"
        return 0
    fi
    log "Linking $LIBVPX_LINK -> $candidate"
    sudo ln -sfn "$candidate" "$LIBVPX_LINK"
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$LIBVPX_LINK" >"$LIBVPX_MARKER"
}

install_client() {
    if [[ -x $STEAM_CLIENT ]]; then
        log "Steam client already installed (it updates itself on launch)"
        # Left over from the stable branch: an x86_64 client and Steam Runtime.
        # The arm64 branch only puts pv-run.sh into steamrt64/.
        if [[ -d $STEAM_ROOT/steamrt64/pv-runtime ]]; then
            log "Removing the x86_64 Steam Runtime left by the stable branch"
            rm -rf "$STEAM_ROOT/steamrt64" "$STEAM_ROOT/steamrt32"
        fi
    else
        local manifest_url="$STEAM_CDN/steam_client_${STEAM_BRANCH}_linuxarm64" manifest file sha zip
        log "Fetching Steam client manifest ($STEAM_BRANCH)"
        manifest=$(curl -fsSL --retry 5 --retry-delay 2 "$manifest_url") || die "failed to fetch $manifest_url"
        read -r file sha < <(manifest_entry "$manifest" bins_linuxarm64_linuxarm64) \
            || die "manifest has no bins_linuxarm64_linuxarm64 entry"

        zip="$WORK/linuxarm64.zip"
        log "Downloading $file"
        fetch "$STEAM_CDN/$file" "$zip"
        [[ $(sha256sum "$zip" | awk '{print $1}') == "${sha,,}" ]] || die "checksum mismatch for $file"

        mkdir -p "$STEAM_ROOT"
        # The archive uses backslashes as path separators.
        bsdtar -xf "$zip" -C "$STEAM_ROOT" -s ',\\,/,g'
        [[ -f $STEAM_CLIENT ]] || die "Steam client binary missing after extract"
        chmod +x "$STEAM_CLIENT"
    fi

    mkdir -p "$STEAM_ROOT/package" "$STEAM_DOT" "$STEAM_COMPAT"
    ln -sfn "$STEAM_ROOT" "$STEAM_DOT/steam"
    ln -sfn "$STEAM_ROOT" "$STEAM_DOT/root"
    ln -sfn "$STEAM_ROOT/linuxarm64" "$STEAM_DOT/sdkarm64"
}

# Steam's FEX always reads its rootfs from FEX_GUEST_PATH, so only one user per
# system can own this link.
link_fex_rootfs() {
    if [[ -e $FEX_GUEST_PATH && ! -L $FEX_GUEST_PATH ]]; then
        sudo rmdir "$FEX_GUEST_PATH" 2>/dev/null || die "refusing to replace $FEX_GUEST_PATH (not a symlink)"
    fi
    sudo mkdir -p "$(dirname "$FEX_GUEST_PATH")"
    sudo ln -sfn "$FEX_DEST" "$FEX_GUEST_PATH"
    mkdir -p "$(dirname "$ENV_FILE")"
    printf 'STEAM_COMPAT_GRAPHICS_PROVIDER=%s\n' "$FEX_GUEST_PATH/graphics_provider.json" >"$ENV_FILE"
}

install_fex_rootfs() {
    local url hash sqsh staging status=0
    { read -r url; read -r hash; } < <(curl -fsSL --retry 5 --retry-delay 2 "$FEX_LINKS" |
        jq -r '.v1["ArchLinux (SquashFS)"] | .URL, .Hash') || true
    [[ -n $url && -n $hash && $url != null ]] || die "failed to resolve the FEX Arch rootfs"
    hash=$(pad16 "$hash")

    if [[ -f $FEX_DEST/graphics_provider.json ]]; then
        if [[ ! -f $FEX_MARKER ]]; then
            log "Using existing FEX rootfs at $FEX_DEST"
            link_fex_rootfs
            return
        elif [[ $(<"$FEX_MARKER") == "$hash" ]]; then
            log "FEX Arch rootfs is up to date"
            link_fex_rootfs
            return
        fi
    fi

    mkdir -p "$FEX_ROOT"
    sqsh="$WORK/ArchLinux.sqsh"
    staging="$FEX_ROOT/ArchLinux.extracting"
    log "Downloading FEX Arch rootfs ($url)"
    fetch "$url" "$sqsh"
    [[ $(xxh3 "$sqsh") == "$hash" ]] || die "FEX rootfs hash does not match $hash"

    log "Extracting FEX Arch rootfs"
    rm -rf "$staging"
    # Exit 2 = non-fatal errors (device nodes etc. cannot be created as a user).
    unsquashfs -q -no-xattrs -d "$staging" "$sqsh" >/dev/null || status=$?
    if [[ $status -ne 0 && $status -ne 2 ]] || [[ ! -f $staging/graphics_provider.json ]]; then
        rm -rf "$staging"
        die "failed to extract the FEX Arch rootfs"
    fi
    rm -rf "$FEX_DEST"
    mv "$staging" "$FEX_DEST"
    printf '%s\n' "$hash" >"$FEX_MARKER"
    link_fex_rootfs
}

remove_proton_ge() {
    local keep=${1:-} dir
    for dir in "$STEAM_COMPAT"/$PROTON_GE_GLOB; do
        [[ -d $dir && $dir != "$keep" ]] || continue
        log "Removing ${dir##*/}"
        rm -rf "$dir"
    done
}

install_proton_ge() {
    local url name dir expected
    url=$(curl -fsSL --retry 5 --retry-delay 2 "$PROTON_GE_API" |
        jq -r '[.assets[].browser_download_url | select(endswith("-aarch64.tar.gz"))][0] // empty') || true
    [[ -n $url ]] || die "failed to resolve the latest GE-Proton aarch64 release"
    name=${url##*/}
    dir="$STEAM_COMPAT/${name%.tar.gz}"

    if [[ -d $dir ]]; then
        log "${dir##*/} is up to date"
    else
        log "Downloading $name"
        fetch "$url" "$WORK/$name"
        fetch "${url%.tar.gz}.sha512sum" "$WORK/$name.sha512sum"
        expected=$(awk 'NR == 1 {print $1}' "$WORK/$name.sha512sum")
        [[ -n $expected && $(sha512sum "$WORK/$name" | awk '{print $1}') == "$expected" ]] \
            || die "checksum mismatch for $name"
        mkdir -p "$STEAM_COMPAT"
        tar -xf "$WORK/$name" -C "$STEAM_COMPAT"
        [[ -d $dir ]] || die "expected $dir after extracting $name"
        log "Installed ${dir##*/}"
    fi
    remove_proton_ge "$dir"
}

write_launcher() {
    mkdir -p "$STATE_DIR"
    {
        printf '#!/usr/bin/env bash\n# Generated by install-steam-arm64.sh.\n'
        printf 'STEAM_ROOT=%q\nSTEAM_BRANCH=%q\n' "$STEAM_ROOT" "$STEAM_BRANCH"
        printf 'export STEAM_COMPAT_GRAPHICS_PROVIDER=%q\n' "$FEX_GUEST_PATH/graphics_provider.json"
        cat <<'EOF'
cd "$STEAM_ROOT" || exit 1

# While running, the client resets package/beta to the account's branch
# (stable), which has no arm64 Steam Runtime. Pin it before every start.
mkdir -p package
printf '%s\n' "$STEAM_BRANCH" >package/beta

# The native client loads steamui.so before it would move into its container,
# so it has to be started inside the Steam Runtime (which ships gtk2 etc.).
# On first start the plain client only downloads the runtime, then fails.
if [[ ! -x steamrtarm64/pv-runtime/steam-runtime-steamrt.sh ]]; then
    ./steamrtarm64/steam -exitsteam || true
fi

# Valve ships pv-run.sh in steamrt64/. It resolves its dir without following
# symlinks, so linked into steamrtarm64/ it uses steamrtarm64/pv-runtime.
if [[ ! -e steamrtarm64/pv-run.sh || -L steamrtarm64/pv-run.sh ]]; then
    ln -sfn ../steamrt64/pv-run.sh steamrtarm64/pv-run.sh
fi
if [[ ! -x steamrtarm64/pv-run.sh || ! -d steamrtarm64/pv-runtime ]]; then
    echo "Steam Runtime (steamrtarm64/pv-runtime) is missing; re-run install-steam-arm64.sh" >&2
    exit 1
fi
exec ./steamrtarm64/pv-run.sh -- ./steamrtarm64/steam "$@"
EOF
    } >"$LAUNCHER"
    chmod +x "$LAUNCHER"
}

write_desktop() {
    mkdir -p "$(dirname "$DESKTOP_FILE")"
    cat >"$DESKTOP_FILE" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=Steam
Comment=Native ARM64 Steam client
Exec="$LAUNCHER" %U
Icon=steam
Terminal=false
Categories=Game;
MimeType=x-scheme-handler/steam;x-scheme-handler/steamlink;
EOF
    if command -v update-desktop-database >/dev/null; then
        update-desktop-database "$(dirname "$DESKTOP_FILE")" || true
    fi
}

# Enabled binfmt handlers for x86/x86_64 ELF (e.g. a system FEX or qemu-user).
x86_binfmt_nodes() {
    local path magic
    for path in /proc/sys/fs/binfmt_misc/*; do
        case ${path##*/} in register|status) continue ;; esac
        [[ $(head -n1 "$path" 2>/dev/null) == enabled ]] || continue
        magic=$(awk '$1 == "magic" {print $2}' "$path" 2>/dev/null)
        case $magic in
            7f454c46*02003e00|7f454c46*03003e00|7f454c46*02000300|7f454c46*03000300) printf '%s\n' "${path##*/}" ;;
        esac
    done
}

set_binfmt() {
    local value=$1 node
    shift
    for node in "$@"; do
        echo "$value" | sudo tee "/proc/sys/fs/binfmt_misc/$node" >/dev/null || true
    done
}

# One-time bootstrap so the client finishes setting itself up. x86 binfmt
# handlers are disabled meanwhile so Steam uses its own FEX.
bootstrap() {
    if [[ -z ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
        log "No graphical session; launch Steam from the menu once to finish setup"
        return
    fi
    local -a nodes=()
    mapfile -t nodes < <(x86_binfmt_nodes)
    if [[ ${#nodes[@]} -gt 0 ]]; then
        log "Temporarily disabling x86 binfmt handlers: ${nodes[*]}"
        set_binfmt 0 "${nodes[@]}"
        trap 'set_binfmt 1 "${nodes[@]}"; rm -rf "$WORK"' EXIT
    fi
    log "Running Steam bootstrap (steam -deckard -exitsteam), this can take several minutes"
    timeout 600 "$LAUNCHER" -deckard -exitsteam \
        || warn "bootstrap did not finish cleanly; launch Steam from the menu"
    if [[ ${#nodes[@]} -gt 0 ]]; then
        set_binfmt 1 "${nodes[@]}"
        trap 'rm -rf "$WORK"' EXIT
    fi
}

do_install() {
    check_system
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT

    install_packages
    libvpx_shim
    install_client
    install_fex_rootfs
    install_proton_ge
    write_launcher
    write_desktop
    [[ $BOOTSTRAP -eq 1 ]] && bootstrap

    log "Done. Launch Steam from your desktop menu and sign in."
    log "From a terminal, use $LAUNCHER (the plain steamrtarm64/steam fails to load steamui.so)."
    log "The first game launch downloads Steam Linux Runtime 4.0 (arm64)."
    log "For Windows games restart Steam and pick GE-Proton as the compatibility tool."
}

do_uninstall() {
    local purge=$1
    check_system
    if [[ $purge -eq 1 ]]; then
        confirm "Delete Steam, ALL installed games and userdata in $STEAM_ROOT?" || die "aborted"
    else
        confirm "Remove the Steam client, GE-Proton, FEX rootfs and launcher (games and userdata are kept)?" || die "aborted"
    fi

    log "Removing Steam client and launcher"
    rm -rf "$STEAM_ROOT/steamrtarm64" "$STEAM_ROOT/linuxarm64" "$STEAM_ROOT/package/beta"
    rmdir "$STEAM_ROOT/package" 2>/dev/null || true
    remove_proton_ge
    local link
    for link in "$STEAM_DOT/steam" "$STEAM_DOT/root" "$STEAM_DOT/sdkarm64"; do
        [[ -L $link ]] && rm -f "$link"
    done
    rm -f "$DESKTOP_FILE" "$ENV_FILE" "$LAUNCHER" "$STEAM_ROOT/steamrtarm64/pv-run.sh"

    if [[ -f $FEX_MARKER ]]; then
        log "Removing FEX Arch rootfs"
        if [[ -L $FEX_GUEST_PATH && $(readlink -f "$FEX_GUEST_PATH") == "$(readlink -f "$FEX_DEST")" ]]; then
            sudo rm -f "$FEX_GUEST_PATH"
            sudo rmdir "$(dirname "$FEX_GUEST_PATH")" 2>/dev/null || true
        fi
        rm -rf "$FEX_DEST" "$FEX_MARKER" "$FEX_ROOT/ArchLinux.extracting"
        rmdir "$FEX_ROOT" "$(dirname "$FEX_ROOT")" 2>/dev/null || true
    fi

    if [[ -f $LIBVPX_MARKER ]]; then
        [[ -L $LIBVPX_LINK ]] && sudo rm -f "$LIBVPX_LINK"
        rm -f "$LIBVPX_MARKER"
    fi
    rmdir "$STATE_DIR" 2>/dev/null || true

    if [[ $purge -eq 1 ]]; then
        log "Deleting $STEAM_ROOT and $STEAM_DOT"
        rm -rf "$STEAM_ROOT" "$STEAM_DOT"
    fi
    log "Done. Host packages installed by pacman were left in place."
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -n|--no-bootstrap) BOOTSTRAP=0 ;;
        -u|--uninstall) ACTION=uninstall ;;
        -p|--purge) ACTION=purge ;;
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
    shift
done

case $ACTION in
    install) do_install ;;
    uninstall) do_uninstall 0 ;;
    purge) do_uninstall 1 ;;
esac

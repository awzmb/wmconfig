#!/usr/bin/env bash
# Set up Steam on Denial Mobile (Arch Linux ARM, aarch64) from Denial's own
# packages (repository [denial-phone], https://github.com/denialwm/denial-gaming):
#
# - denial-steam: /usr/bin/steam. Installs Valve's ARM64 client into
#   ~/.local/share/Steam on first start (stable branch; GTK 2 and the tray
#   libraries from Valve's arm64 Steam Runtime), makes the ~/.steam links
#   (sdk64 and sdk32 too: without them Proton's lsteamclient asserts) and
#   loads ntsync at boot.
# - denial-fex-guestos (dependency): the x86 root Steam's FEX tool runs games
#   in. FEX's ArchLinux EroFS image (2.2 GB), fetched by a systemd service and
#   mounted read-only at /usr/share/guestos/fex-mesa.
# - denial-fex-steam: "Proton (Denial FEX)" in a game's Compatibility menu:
#   Denial's patched FEX in place of Steam's own FEX tool.
# - denial-gaming: denial-fex (binfmt), denial-wine, denial-dxvk,
#   denial-vkd3d-proton, denial-ffx and denial-wine-prefix, for Windows
#   programs outside Steam. Steam's Proton brings its own DXVK.
#
# It also installs GlassPad (https://github.com/Brute389/GlassPad-Linux), an
# on-screen gamepad drawn above games that they see as an Xbox 360 pad. Its
# AppImage is x86_64 only, but it is plain Python, so it runs from source.
# Denial's phone shell draws no layer-shell overlay but its own (dev.denial.*),
# so the gamepad and the game run together in a nested labwc, which Denial shows
# as one window. labwc is an X11 client there: wlroots draws at the logical size
# on Wayland, which is blurry on a phone, and at every pixel on X11. (Not sway:
# it drops a second finger on another surface, and each button is a surface.)
#
# Earlier versions of this script installed all of that by hand (beta client
# run through pv-run.sh, an unpacked FEX rootfs linked from $HOME, GE-Proton
# aarch64, a libvpx link). Those pieces are removed first: the rootfs link
# would block denial-fex-guestos, and the old desktop entry would shadow
# /usr/bin/steam. Games, userdata and the Steam configuration are kept.
#
# Run as the desktop user, not as root; sudo is used for pacman and systemd.
set -euo pipefail

PACKAGES=(denial-steam denial-fex-steam denial-gaming)
# denial-steam's optional dependencies: the client is an X11 program.
EXTRA_PACKAGES=(xorg-xwayland libnotify)
# What the on-screen gamepad runs on.
GAMEPAD_PACKAGES=(git python python-gobject python-cairo gtk4 gtk4-layer-shell
                  labwc xorg-xwayland xdotool xorg-xwininfo)

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
STEAM_ROOT="$DATA_HOME/Steam"
STEAM_DOT="$HOME/.steam"
STEAM_CLIENT="$STEAM_ROOT/steamrtarm64/steam"
STEAM_BOOTSTRAP="/usr/lib/denial-steam/steam-bootstrap"
STEAM_GTK="$STEAM_ROOT/runtime-libs/libgtk-x11-2.0.so.0"
FEX_TOOL="/usr/share/steam/compatibilitytools.d/denial-fex-proton"
GUEST_PATH="/usr/share/guestos/fex-mesa"
GUEST_CONF="/usr/lib/denial-fex-guestos/image.conf"
GUEST_DIR="/var/lib/denial-fex-guestos"
GUEST_SERVICE="denial-fex-guestos.service"
GUEST_MOUNT='usr-share-guestos-fex\x2dmesa.mount'

# The on-screen gamepad. The commit is release v1.1.1; git checks its hash.
GAMEPAD_REPO="https://github.com/Brute389/GlassPad-Linux.git"
GAMEPAD_COMMIT="c71723c7f4465ce118980fa8d8f33d8c3996a799"
GAMEPAD_DIR="$DATA_HOME/glasspad"
GAMEPAD_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/GlassPad"
GAMEPAD_BIN="$HOME/.local/bin/glasspad"
GAMEPAD_RUN="$HOME/.local/bin/glasspad-run"
GAMEPAD_APPS="$DATA_HOME/applications"
GAMEPAD_ENTRIES=(glasspad.desktop steam-touch-gamepad.desktop moonlight-touch-gamepad.desktop)
# Below 73: systemd's 73-seat-late.rules acts on the uaccess tag.
GAMEPAD_RULE="/etc/udev/rules.d/70-glasspad-uinput.rules"
GAMEPAD_MODULE="/etc/modules-load.d/glasspad-uinput.conf"

# What earlier versions of this script left behind.
LEGACY_STATE="$HOME/.local/share/steam-arm64-installer"
LEGACY_LAUNCHER="$LEGACY_STATE/steam"
LEGACY_LIBVPX_MARKER="$LEGACY_STATE/libvpx-link"
LEGACY_LIBVPX_LINK="/usr/lib/libvpx.so.6"
LEGACY_DESKTOP="$HOME/.local/share/applications/steam.desktop"
LEGACY_ENV="$HOME/.config/environment.d/steam-fex.conf"
LEGACY_FEX_ROOT="$HOME/.local/share/fex-emu/RootFS"
LEGACY_FEX_DEST="$LEGACY_FEX_ROOT/ArchLinux"
LEGACY_FEX_MARKER="$LEGACY_FEX_ROOT/ArchLinux.hash"
LEGACY_PROTON_GLOB="GE-Proton*-aarch64"

ACTION=install
ASSUME_YES=0
BOOTSTRAP=1
WINE_PREFIX=0
KEEP_PROTON_GE=0
GAMEPAD=1

usage() {
    cat <<EOF
Usage: ${0##*/} [options]

Set up Steam on Denial Mobile from Denial's packages
(${PACKAGES[*]}).
Safe to run again; it also removes what earlier versions of this script
installed by hand (games and userdata are kept).

Options:
  -c, --check          Only check whether the system is ready for games
  -n, --no-bootstrap   Do not download Valve's client now ('steam' does it on first start)
  -w, --wine-prefix    Also make ~/.wine ready with denial-wine-prefix (Windows programs outside Steam)
  -k, --keep-proton-ge Keep GE-Proton aarch64 builds an earlier version installed
  -G, --no-gamepad     Do not install the on-screen gamepad (GlassPad)
  -u, --uninstall      Remove the packages; keep games and userdata
  -p, --purge          Like --uninstall, but also delete $STEAM_ROOT and ~/.steam
  -y, --yes            Do not ask for confirmation (pacman --noconfirm)
  -h, --help           Show this help
EOF
}

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }
ok()   { printf '  \033[1;32mok\033[0m    %s\n' "$*"; }
bad()  { printf '  \033[1;31mFAIL\033[0m  %s\n' "$*"; FAILED=$((FAILED + 1)); }
note() { printf '  \033[1;33mnote\033[0m  %s\n' "$*"; }

confirm() {
    [[ $ASSUME_YES -eq 1 ]] && return 0
    local reply
    read -r -p "$1 [y/N] " reply
    [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]
}

pacman_sudo() {
    if [[ $ASSUME_YES -eq 1 ]]; then sudo pacman --noconfirm "$@"; else sudo pacman "$@"; fi
}

installed() { pacman -Qq "$1" >/dev/null 2>&1; }

guest_conf() { ( . "$GUEST_CONF" && printf '%s\n' "${!1}" ); }

check_system() {
    [[ $(uname -s) == Linux ]] || die "this script only supports Linux"
    [[ $(uname -m) == aarch64 ]] || die "this script is for aarch64 (arm64), found $(uname -m)"
    [[ $EUID -ne 0 ]] || die "run as your desktop user, not root (sudo is used where needed)"
    command -v pacman >/dev/null || die "pacman not found; this script targets Denial Mobile (Arch Linux ARM)"
    command -v sudo >/dev/null || die "sudo is required"
}

check_install_system() {
    [[ $(getconf PAGESIZE) == 4096 ]] \
        || die "Valve's ARM64 client and FEX need a kernel with 4 KiB pages; this one has $(getconf PAGESIZE)-byte pages"
    pacman -Si "${PACKAGES[@]}" >/dev/null 2>&1 \
        || die "${PACKAGES[*]} not found in pacman's repositories. They come from [denial-phone]
       (/etc/pacman.d/denial.conf, included by /etc/pacman.conf). Run 'sudo pacman -Syu' and try again."
    if pgrep -u "$EUID" -x steam >/dev/null 2>&1; then
        die "Steam is running; quit it first"
    fi
}

# Remove what earlier versions of this script installed by hand.
remove_legacy() {
    local found=0 dir link

    if [[ -e $LEGACY_LAUNCHER || -L $STEAM_ROOT/steamrtarm64/pv-run.sh ]]; then
        # That client is pinned to linux_arm64_publicbeta and only starts
        # through pv-run.sh. denial-steam installs the stable one afresh.
        log "Removing the hand-installed beta client (games, userdata and config stay)"
        rm -rf "$STEAM_ROOT/steamrtarm64" "$STEAM_ROOT/linuxarm64" "$STEAM_ROOT/package"
        rm -f "$LEGACY_LAUNCHER"
        found=1
    fi
    if [[ -f $LEGACY_DESKTOP ]] && grep -qF "$LEGACY_STATE" "$LEGACY_DESKTOP"; then
        log "Removing the old desktop entry (it shadows /usr/share/applications/steam.desktop)"
        rm -f "$LEGACY_DESKTOP"
        if command -v update-desktop-database >/dev/null; then
            update-desktop-database "$(dirname "$LEGACY_DESKTOP")" 2>/dev/null || true
        fi
        found=1
    fi
    if [[ -f $LEGACY_ENV ]]; then
        rm -f "$LEGACY_ENV"
        found=1
    fi

    # denial-fex-guestos owns this folder and mounts its image there.
    if [[ -L $GUEST_PATH ]]; then
        log "Removing the link $GUEST_PATH -> $(readlink "$GUEST_PATH")"
        sudo rm -f "$GUEST_PATH"
        found=1
    fi
    if [[ -f $LEGACY_FEX_MARKER ]]; then
        log "Removing the unpacked FEX rootfs in $LEGACY_FEX_DEST"
        rm -rf "$LEGACY_FEX_DEST" "$LEGACY_FEX_MARKER" "$LEGACY_FEX_ROOT/ArchLinux.extracting"
        rmdir "$LEGACY_FEX_ROOT" "$(dirname "$LEGACY_FEX_ROOT")" 2>/dev/null || true
        found=1
    fi

    if [[ -f $LEGACY_LIBVPX_MARKER ]]; then
        [[ -L $LEGACY_LIBVPX_LINK ]] && sudo rm -f "$LEGACY_LIBVPX_LINK"
        rm -f "$LEGACY_LIBVPX_MARKER"
        found=1
    fi

    if [[ $KEEP_PROTON_GE -eq 0 ]]; then
        for dir in "$STEAM_ROOT/compatibilitytools.d"/$LEGACY_PROTON_GLOB; do
            [[ -d $dir ]] || continue
            log "Removing ${dir##*/} (Steam's FEX tool runs Valve's x86 Proton instead)"
            rm -rf "$dir"
            found=1
        done
    fi

    # denial-steam's launcher makes these again at every start.
    for link in "$STEAM_DOT/steam" "$STEAM_DOT/root" "$STEAM_DOT/sdkarm64"; do
        [[ $found -eq 1 && -L $link ]] && rm -f "$link"
    done
    rmdir "$LEGACY_STATE" 2>/dev/null || true
}

install_packages() {
    local -a packages=("${PACKAGES[@]}" "${EXTRA_PACKAGES[@]}")
    [[ $GAMEPAD -eq 1 ]] && packages+=("${GAMEPAD_PACKAGES[@]}")
    log "Installing ${packages[*]}"
    pacman_sudo -S --needed "${packages[@]}"
}

# The rule lets the user at the screen create input devices. GlassPad's own
# installer adds the user to the 'input' group instead, which would also let
# every program of theirs read all keyboards.
gamepad_permission() {
    log "Allowing the logged-in user to create a virtual gamepad (/dev/uinput)"
    echo uinput | sudo tee "$GAMEPAD_MODULE" >/dev/null || return 1
    echo 'KERNEL=="uinput", SUBSYSTEM=="misc", OPTIONS+="static_node=uinput", TAG+="uaccess"' \
        | sudo tee "$GAMEPAD_RULE" >/dev/null || return 1
    sudo modprobe uinput || return 1
    sudo udevadm control --reload || return 1
    sudo udevadm trigger --action=add --sysname-match=uinput || return 1
    sudo udevadm settle --timeout=10 || true
}

gamepad_source() {
    [[ $(git -C "$GAMEPAD_DIR" rev-parse HEAD 2>/dev/null) == "$GAMEPAD_COMMIT" ]] && return 0
    log "Fetching GlassPad into $GAMEPAD_DIR"
    local new="$GAMEPAD_DIR.new"
    rm -rf "$new"
    git init -q "$new" \
        && git -C "$new" fetch -q --depth 1 "$GAMEPAD_REPO" "$GAMEPAD_COMMIT" \
        && git -C "$new" -c advice.detachedHead=false checkout -q FETCH_HEAD \
        || { rm -rf "$new"; return 1; }
    rm -rf "$GAMEPAD_DIR"
    mv "$new" "$GAMEPAD_DIR"
}

gamepad_entry() {
    local file=$1 name=$2 comment=$3 try=$4 exec=$5 icon=$6
    cat >"$GAMEPAD_APPS/$file" <<EOF
[Desktop Entry]
Type=Application
Name=$name
Comment=$comment
TryExec=$try
Exec=$exec
Icon=$icon
Terminal=false
Categories=Game;
EOF
}

# A layout for a phone held sideways. GlassPad fits it to the real screen; its
# own default is made for tablets and overlaps on a phone.
gamepad_layout() {
    [[ -e $GAMEPAD_CONFIG/layout.json ]] && return 0
    mkdir -p "$GAMEPAD_CONFIG" || return 1
    /usr/bin/python3 - "$GAMEPAD_CONFIG/layout.json" <<'EOF'
import json, sys
# left, top, width, height on a 960x432 screen, in GlassPad's fixed order
boxes = [
    (40, 16, 110, 50), (810, 16, 110, 50),     # LT RT
    (40, 76, 110, 46), (810, 76, 110, 46),     # LB RB
    (788, 128, 64, 64), (726, 190, 64, 64),    # Y X
    (850, 190, 64, 64), (788, 252, 64, 64),    # B A
    (90, 325, 40, 40), (780, 345, 40, 40),     # L3 R3
    (400, 372, 40, 40), (458, 368, 44, 44), (520, 372, 40, 40),  # Back Guide Start
    (193, 263, 150, 150),                      # d-pad
    (60, 145, 130, 130), (630, 285, 120, 120), # left stick, right stick
]
json.dump({"opacity": 0.6, "dpadMode": 8, "screenWidth": 960, "screenHeight": 432,
           "elements": [dict(zip(("left", "top", "width", "height"), b)) for b in boxes]},
          open(sys.argv[1], "w"), indent=2)
EOF
}

gamepad_launchers() {
    mkdir -p "$(dirname "$GAMEPAD_BIN")" "$GAMEPAD_APPS" || return 1

    # GlassPad fits the controls to the screen but not its menu and dialogs,
    # which are too small to hit at a phone's pixel density.
    cat >"$GAMEPAD_DIR/phone.py" <<'EOF' || return 1
"""Start GlassPad with its menu sized for a phone. Written by install-steam-arm64.sh."""
import os, re, sys

from glasspad import layer_style as S
from glasspad.__main__ import main


def screen_scale():
    try:
        short, long = sorted(int(v) for v in os.environ["GLASSPAD_SCREEN"].split("x"))
        return max(1.0, min(short / 432, long / 960))
    except (KeyError, ValueError):
        return 1.0


k = screen_scale()
for name in ("FAB_SIZE", "FAB_FONT", "HUB_TOP_MARGIN", "PANEL_RADIUS", "PANEL_MIN_WIDTH",
             "PILLBTN_RADIUS", "PILLBTN_FONT", "BTN_W", "BTN_H", "EDIT_PANEL_TOP",
             "INFO_MIN_WIDTH", "CONFIRM_MIN_WIDTH"):
    if hasattr(S, name):
        setattr(S, name, getattr(S, name) * k)
S.HUB_CANVAS = tuple(v * k for v in S.HUB_CANVAS)
# At the top edge, opening downwards: its usual place is the middle of a phone.
places = {"disable": (65, 0), "fab": (121, 0), "edit": (181, 0),
          "profile": (65, 60), "info": (121, 60), "quit": (181, 60)}
S.HUB_BUTTONS = {n: (b[0], b[1], places[n][0] * k, places[n][1] * k, b[4])
                 for n, b in S.HUB_BUTTONS.items()}


class Loader:
    """Scales the style sheet once the overlay module is imported."""

    def find_spec(self, name, path=None, target=None):
        if name != "glasspad.overlay_layer":
            return None
        sys.meta_path.remove(self)
        from importlib.util import find_spec
        spec = find_spec(name)
        run = spec.loader.exec_module

        def exec_module(module):
            run(module)
            module.CSS = re.sub(r"(\d+)px", lambda m: f"{round(int(m[1]) * k)}px", module.CSS)
            module.HUD_PX *= k
        spec.loader.exec_module = exec_module
        return spec


sys.meta_path.insert(0, Loader())
# GlassPad 1.1.1 does not scale the shapes it asks touches for with the layout:
# after the first press only a corner of each button would react.
sys.exit(main(sys.argv[1:] + ["--no-input-regions"]))
EOF

    cat >"$GAMEPAD_BIN" <<EOF || return 1
#!/usr/bin/env bash
# On-screen gamepad (GlassPad). Written by install-steam-arm64.sh.
# Denial's phone shell does not show it on its own: use glasspad-run.
#   glasspad --status  what is missing
app=$(printf '%q' "$GAMEPAD_DIR")
EOF
    cat >>"$GAMEPAD_BIN" <<'EOF' || return 1
# Steam hands its own libraries and overlay to what it starts.
unset LD_PRELOAD LD_LIBRARY_PATH PYTHONHOME
export PYTHONPATH="$app" PYTHONDONTWRITEBYTECODE=1 GDK_BACKEND=wayland
case "${1:-}" in
    ''|--edit)
        # One per screen: a second one would double every press.
        exec 9>"${XDG_RUNTIME_DIR:?}/glasspad-${WAYLAND_DISPLAY:-none}.lock"
        flock -n 9 || { echo "glasspad: already running" >&2; exit 0; }
        exec /usr/bin/python3 "$app/phone.py" "$@"
        ;;
esac
exec /usr/bin/python3 -m glasspad "$@"
EOF

    cat >"$GAMEPAD_RUN" <<EOF || return 1
#!/usr/bin/env bash
# Run a program with the on-screen gamepad above it. Written by
# install-steam-arm64.sh. In a Steam game's launch options:
#   $GAMEPAD_RUN %command%
# Without a program: only the gamepad, to move its buttons.
glasspad=$(printf '%q' "$GAMEPAD_BIN")
EOF
    cat >>"$GAMEPAD_RUN" <<'EOF' || return 1
# Started from a Steam that already has the gamepad.
if [[ -n ${GLASSPAD_NESTED:-} ]]; then
    [[ $# -eq 0 ]] || exec "$@"
    exit 0
fi

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
log="${XDG_CACHE_HOME:-$HOME/.cache}/glasspad.log"
mkdir -p "${log%/*}"
: >"$log"
work=$(mktemp -d "$XDG_RUNTIME_DIR/glasspad.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

# What labwc starts: the gamepad, then the program with the environment it was
# given. labwc ends with this script.
{
    echo '#!/usr/bin/env bash'
    printf 'work=%q glasspad=%q log=%q outer=%q\n' "$work" "$glasspad" "$log" "${DISPLAY:-}"
    printf 'cd %q\nprogram=(' "$PWD"
    [[ $# -eq 0 ]] || printf '%q ' "$@"
    printf ')\nenvironment=('
    for name in LD_PRELOAD LD_LIBRARY_PATH; do
        [[ -z ${!name:-} ]] || printf '%q ' "$name=${!name}"
    done
    echo ')'
    cat <<'INNER'
touch "$work/started"
export GLASSPAD_NESTED=1
# wlroots gives its window no class and only a title xdotool cannot search.
for _ in {1..20}; do
    window=$(DISPLAY=$outer xwininfo -root -tree | awk '/"wlroots - X11-/ { print $1; exit }')
    [[ -z $window ]] || break
    sleep 0.25
done
DISPLAY=$outer xdotool set_window --class glasspad --classname glasspad \
    --name "Touch gamepad" "$window" windowstate --add FULLSCREEN "$window"
sleep 0.5
GLASSPAD_SCREEN=$(DISPLAY=$outer xwininfo -id "$window" \
    | awk '/Width:/ { w = $2 } /Height:/ { h = $2 } END { print w "x" h }')
export GLASSPAD_SCREEN
# Closing the window leaves labwc running without a screen: end it then.
while DISPLAY=$outer xwininfo -id "$window" >/dev/null 2>&1; do sleep 2; done \
    && kill "$LABWC_PID" &
watch=$!
if [[ ${#program[@]} -eq 0 ]]; then
    "$glasspad" --edit
else
    setpriv --pdeathsig TERM "$glasspad" &
    pad=$!
    # Some games only look for controllers as they start.
    sleep 1
    env "${environment[@]}" "${program[@]}"
    echo $? >"$work/status"
    kill "$pad"
fi
kill "$watch"
INNER
} >"$work/start"
chmod 700 "$work/start"

# Windows fill the screen without a title bar; games go fullscreen themselves.
cat >"$work/rc.xml" <<'CONFIG'
<labwc_config>
  <windowRules>
    <windowRule identifier="*" serverDecoration="no"><action name="Maximize"/></windowRule>
  </windowRules>
</labwc_config>
CONFIG

env -u LD_PRELOAD -u LD_LIBRARY_PATH -u WAYLAND_DISPLAY WLR_BACKENDS=x11 \
    labwc -C "$work" -S "$work/start" >>"$log" 2>&1

if [[ ! -e $work/started ]]; then
    echo "glasspad-run: no window for the gamepad, see $log; starting without it" >&2
    command -v notify-send >/dev/null && notify-send "Touch gamepad" "Could not start, see $log"
    [[ $# -eq 0 ]] || "$@"
    exit
fi
exit "$(cat "$work/status" 2>/dev/null || echo 0)"
EOF
    chmod 755 "$GAMEPAD_BIN" "$GAMEPAD_RUN" || return 1

    local icon="$GAMEPAD_DIR/glasspad/img/glasspad_icon_512.png"
    gamepad_entry glasspad.desktop "Arrange touch gamepad" \
        "Move and resize the buttons of the on-screen gamepad" \
        "$GAMEPAD_RUN" "\"$GAMEPAD_RUN\"" "$icon" || return 1
    gamepad_entry steam-touch-gamepad.desktop "Steam (touch gamepad)" \
        "Steam Big Picture with the on-screen gamepad" \
        steam "\"$GAMEPAD_RUN\" steam -gamepadui" steam || return 1
    # TryExec hides this one while moonlight-qt is not installed.
    gamepad_entry moonlight-touch-gamepad.desktop "Moonlight (touch gamepad)" \
        "Moonlight with the on-screen gamepad" \
        moonlight "\"$GAMEPAD_RUN\" moonlight" moonlight || return 1
}

# Steam works without it, so a failure here does not stop the install.
install_gamepad() {
    [[ $GAMEPAD -eq 1 ]] || return 0
    gamepad_permission || warn "could not set up /dev/uinput; the on-screen gamepad will not reach games"
    { gamepad_source && gamepad_layout && gamepad_launchers; } \
        || warn "installing the on-screen gamepad failed; run this again to retry"
}

remove_gamepad() {
    local entry
    [[ -e $GAMEPAD_DIR || -e $GAMEPAD_BIN || -e $GAMEPAD_RULE ]] || return 0
    log "Removing the on-screen gamepad (its libraries stay: ${GAMEPAD_PACKAGES[*]})"
    rm -rf "$GAMEPAD_DIR"
    rm -f "$GAMEPAD_BIN" "$GAMEPAD_RUN"
    for entry in "${GAMEPAD_ENTRIES[@]}"; do rm -f "$GAMEPAD_APPS/$entry"; done
    sudo rm -f "$GAMEPAD_RULE" "$GAMEPAD_MODULE"
    sudo udevadm control --reload || true
}

check_gamepad() {
    if [[ ! -e $GAMEPAD_BIN && ! -e $GAMEPAD_DIR ]]; then
        note "on-screen gamepad not installed"
        return 0
    fi
    if [[ -x $GAMEPAD_BIN && -x $GAMEPAD_RUN && -f $GAMEPAD_DIR/glasspad/__main__.py ]]; then
        ok "on-screen gamepad in $GAMEPAD_DIR"
    else
        bad "on-screen gamepad is incomplete; run ${0##*/} without --check"
    fi
    if /usr/bin/python3 -c 'import cairo, gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gtk4LayerShell", "1.0")' 2>/dev/null; then ok "GTK 4 and gtk4-layer-shell for the gamepad"
    else bad "the gamepad's libraries are missing (pacman -S ${GAMEPAD_PACKAGES[*]})"; fi
    if command -v labwc >/dev/null && command -v xdotool >/dev/null && command -v xwininfo >/dev/null; then ok "labwc to show the gamepad in"
    else bad "missing: pacman -S labwc xdotool xorg-xwininfo; the gamepad would stay invisible"; fi
    if [[ -w /dev/uinput ]]; then ok "/dev/uinput is writable"
    elif [[ -n ${SSH_CONNECTION:-} ]]; then
        note "/dev/uinput is not writable from here; that is granted to the user at the screen, so check there"
    else bad "/dev/uinput is not writable; the gamepad shows but games get no input. Restart the phone and check again"; fi
}

# The kernel parts the packages rely on. Both are modules on linux-perpetua.
load_kernel_modules() {
    [[ -e /dev/ntsync ]] || sudo modprobe ntsync 2>/dev/null || true
    grep -qw erofs /proc/filesystems || sudo modprobe erofs 2>/dev/null || true
}

# denial-fex-guestos starts its download in the background on install. Wait
# for it here, so the first game does not start without an x86 root.
wait_guest_root() {
    [[ -f $GUEST_PATH/graphics_provider.json ]] && return 0
    if [[ ! -d /run/systemd/system ]]; then
        warn "systemd is not running; $GUEST_SERVICE cannot fetch the x86 root"
        return 0
    fi
    if [[ -n $(ls -A "$GUEST_PATH" 2>/dev/null) ]]; then
        warn "$GUEST_PATH holds files but no graphics_provider.json; nothing mounts over them. Empty it and run this again."
        return 0
    fi

    local name size image job have
    name=$(guest_conf IMAGE_NAME)
    size=$(guest_conf IMAGE_SIZE)
    image="$GUEST_DIR/$name"
    sudo -v
    if [[ ! -e $image ]]; then
        log "Fetching the x86 root for FEX ($((size / 1000000)) MB) with $GUEST_SERVICE"
    fi
    sudo systemctl start "$GUEST_SERVICE" &
    job=$!
    while kill -0 "$job" 2>/dev/null; do
        if [[ -t 1 && -e $image.part ]]; then
            have=$(stat -c %s "$image.part" 2>/dev/null || echo 0)
            printf '\r    %d of %d MB' $((have / 1000000)) $((size / 1000000))
        fi
        sleep 2
    done
    [[ -t 1 ]] && printf '\r\033[K'
    if ! wait "$job"; then
        sudo journalctl -u "$GUEST_SERVICE" -n 15 --no-pager >&2 || true
        die "$GUEST_SERVICE failed; see its log above"
    fi
    sudo systemctl start "$GUEST_MOUNT" \
        || warn "mounting $GUEST_PATH failed (does the kernel have erofs with LZ4?)"
}

# What /usr/bin/steam does on its first start, done here so the download
# shows in the terminal and needs no graphical session.
bootstrap() {
    if [[ ! -x $STEAM_CLIENT ]]; then
        log "Installing Valve's Steam client into $STEAM_ROOT"
        "$STEAM_BOOTSTRAP" client "$STEAM_ROOT"
    fi
    if [[ ! -e $STEAM_GTK ]]; then
        log "Fetching Steam's GTK 2 libraries from Valve's arm64 Steam Runtime"
        "$STEAM_BOOTSTRAP" runtime-libs "$STEAM_ROOT"
    fi
}

wine_prefix() {
    local prefix="${WINEPREFIX:-$HOME/.wine}"
    # An existing prefix is brought up to date; a new one only on request.
    [[ $WINE_PREFIX -eq 1 || -f $prefix/system.reg ]] || return 0
    command -v denial-wine-prefix >/dev/null || return 0
    log "Linking DXVK and vkd3d-proton into $prefix (denial-wine-prefix)"
    denial-wine-prefix "$prefix" || warn "denial-wine-prefix failed; run it by hand"
}

# Everything a game start depends on. Returns the number of failures.
doctor() {
    FAILED=0
    local pkg link target name

    log "Checking the system"
    if [[ $(getconf PAGESIZE) == 4096 ]]; then ok "kernel has 4 KiB pages"
    else bad "kernel has $(getconf PAGESIZE)-byte pages; Valve's client and FEX need 4 KiB"; fi

    for pkg in "${PACKAGES[@]}" denial-fex-guestos; do
        if installed "$pkg"; then ok "$pkg $(pacman -Q "$pkg" | awk '{print $2}')"
        else bad "$pkg is not installed"; fi
    done
    [[ $(command -v steam 2>/dev/null) == /usr/bin/steam ]] \
        || bad "'steam' is $(command -v steam 2>/dev/null || echo missing), not denial-steam's /usr/bin/steam"

    if [[ -f $GUEST_PATH/graphics_provider.json ]]; then
        if mountpoint -q "$GUEST_PATH"; then ok "x86 root mounted at $GUEST_PATH"
        else note "x86 root at $GUEST_PATH is not denial-fex-guestos's image (unpacked by hand)"; fi
    elif [[ -L $GUEST_PATH ]]; then
        bad "$GUEST_PATH is a link from the old hand install; run ${0##*/} without --check"
    elif [[ -f $GUEST_CONF && ! -e $GUEST_DIR/$(guest_conf IMAGE_NAME) ]]; then
        bad "x86 root not fetched yet: journalctl -u $GUEST_SERVICE -f"
    else
        bad "x86 root not mounted at $GUEST_PATH: systemctl status '$GUEST_MOUNT'"
    fi
    if grep -qw erofs /proc/filesystems; then ok "kernel has erofs"
    else bad "kernel has no erofs (CONFIG_EROFS_FS_ZIP); the x86 root cannot be mounted"; fi

    if [[ -e /dev/ntsync ]]; then ok "ntsync loaded (/dev/ntsync)"
    else note "no /dev/ntsync; Proton works without it, only slower (modprobe ntsync)"; fi

    if command -v Xwayland >/dev/null; then ok "Xwayland installed"
    else bad "Xwayland missing (pacman -S xorg-xwayland); the client is an X11 program"; fi

    if [[ -x $FEX_TOOL/denial-fex-proton ]]; then ok "compatibility tool 'Proton (Denial FEX)' in place"
    else bad "$FEX_TOOL is missing (denial-fex-steam)"; fi

    if [[ -x $STEAM_CLIENT && -e $STEAM_GTK ]]; then ok "Valve's client in $STEAM_ROOT"
    else note "Valve's client is not installed yet; the first start of 'steam' fetches it"; fi
    if [[ -L $STEAM_ROOT/steamrtarm64/pv-run.sh || -e $LEGACY_LAUNCHER ]]; then
        bad "the hand-installed beta client is still there; run ${0##*/} without --check"
    fi
    if [[ -f $LEGACY_DESKTOP ]] && grep -qF "$LEGACY_STATE" "$LEGACY_DESKTOP"; then
        bad "$LEGACY_DESKTOP still starts the old launcher; run ${0##*/} without --check"
    fi

    # Made by /usr/bin/steam; linux64 and linux32 arrive with the client's
    # first self-update.
    for name in sdk64 sdk32; do
        link="$STEAM_DOT/$name"
        target=$(readlink "$link" 2>/dev/null || true)
        if [[ -z $target ]]; then note "~/.steam/$name not there yet; start 'steam' once"
        elif [[ -e $target/steamclient.so ]]; then ok "~/.steam/$name -> $target"
        else note "~/.steam/$name has no steamclient.so yet; let the client finish updating"; fi
    done

    for pkg in "$STEAM_ROOT/compatibilitytools.d"/$LEGACY_PROTON_GLOB; do
        [[ -d $pkg ]] && note "${pkg##*/} is installed; prefer Valve's Proton or 'Proton (Denial FEX)'"
    done

    check_gamepad
    return "$((FAILED > 0))"
}

next_steps() {
    cat <<EOF

Next:
  1. Start Steam from the menu (or 'steam'), sign in and let it update itself.
  2. Steam > Settings > Compatibility: enable Steam Play for all titles
     (Proton Experimental). Start a game: the first launch downloads Steam's
     FEX tool, Steam Linux Runtime 4.0 and Proton.
  3. If a game does not start that way: its Properties > Compatibility >
     "Proton (Denial FEX)". It reuses the Proton and runtime from step 2, so
     run one game with Proton Experimental first. DENIAL_PROTON=<name> picks
     another Proton.
  4. Windows programs outside Steam: 'denial-wine-prefix', then 'wine game.exe'
     (denial-wine with denial-dxvk and denial-vkd3d-proton).
  '${0##*/} --check' shows whether everything is in place.
EOF
    [[ -x $GAMEPAD_RUN ]] || return 0
    cat <<EOF

On-screen gamepad:
  - For everything in Steam: start "Steam (touch gamepad)" from the menu,
    with Steam not already running.
  - For one game only: its Properties > Launch Options:
      $GAMEPAD_RUN %command%
  - For streaming: "Moonlight (touch gamepad)" (needs moonlight-qt).
  - Move or resize the buttons: "Arrange touch gamepad" from the menu.
EOF
}

do_install() {
    check_system
    check_install_system
    sudo -v
    remove_legacy
    install_packages
    load_kernel_modules
    install_gamepad
    wait_guest_root
    if [[ $BOOTSTRAP -eq 1 ]]; then bootstrap; fi
    wine_prefix
    if doctor; then
        log "Done."
        next_steps
    else
        die "some checks failed, see above"
    fi
}

do_uninstall() {
    local purge=$1 pkg
    local -a remove=()
    check_system
    if pgrep -u "$EUID" -x steam >/dev/null 2>&1; then die "Steam is running; quit it first"; fi
    if [[ $purge -eq 1 ]]; then
        confirm "Delete Steam, ALL installed games and userdata in $STEAM_ROOT?" || die "aborted"
    else
        confirm "Remove ${PACKAGES[*]} and the client (games and userdata are kept)?" || die "aborted"
    fi

    remove_legacy
    remove_gamepad
    for pkg in "${PACKAGES[@]}"; do
        if installed "$pkg"; then remove+=("$pkg"); fi
    done
    if [[ ${#remove[@]} -gt 0 ]]; then
        # -s takes the dependencies nothing else needs, among them
        # denial-fex-guestos, which deletes its 2.2 GB image.
        log "Removing ${remove[*]} and their unneeded dependencies"
        pacman_sudo -Rs "${remove[@]}"
    fi

    if [[ $purge -eq 1 ]]; then
        log "Deleting $STEAM_ROOT and $STEAM_DOT"
        rm -rf "$STEAM_ROOT" "$STEAM_DOT" "$GAMEPAD_CONFIG"
    else
        log "Removing the Steam client (games and userdata stay)"
        rm -rf "$STEAM_ROOT/steamrtarm64" "$STEAM_ROOT/linuxarm64" "$STEAM_ROOT/runtime-libs"
    fi
    log "Done."
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -c|--check) ACTION=check ;;
        -n|--no-bootstrap) BOOTSTRAP=0 ;;
        -w|--wine-prefix) WINE_PREFIX=1 ;;
        -k|--keep-proton-ge) KEEP_PROTON_GE=1 ;;
        -G|--no-gamepad) GAMEPAD=0 ;;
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
    check) check_system; doctor ;;
    uninstall) do_uninstall 0 ;;
    purge) do_uninstall 1 ;;
esac

#!/usr/bin/env bash
# Pick a packages.list.* file and install its packages.
set -euo pipefail
cd "$(dirname "$0")"

lists=(packages.list.*)
[[ -e ${lists[0]} ]] || { echo "No packages.list.* files found" >&2; exit 1; }

# ponytail: AUR helper if present (some lists contain AUR packages), else plain pacman
pm=(sudo pacman)
for h in paru yay; do command -v "$h" >/dev/null && { pm=("$h"); break; }; done

PS3="Select list to install: "
select list in "${lists[@]}"; do
  [[ -n ${list:-} ]] && break
  echo "Invalid choice"
done

# Strip comments/blank lines, dedupe
mapfile -t pkgs < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$list" | sort -u)
echo "Installing ${#pkgs[@]} packages from $list with ${pm[*]}"
"${pm[@]}" -S --needed "${pkgs[@]}"

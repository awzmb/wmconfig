#!/bin/sh
# Usage: gh-ref.sh owner/repo
# Prints the latest GitHub release tag, or the default branch HEAD commit when
# there is no release or it is older than MAX_AGE_DAYS (default 365).
set -eu
repo=$1
max=$((${MAX_AGE_DAYS:-365} * 86400))
tag=$(curl -fsSL "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null |
  jq -r --argjson max "$max" 'select(.published_at | fromdateiso8601 > now - $max) | .tag_name') || true
if [ -n "$tag" ]; then echo "$tag"; else git ls-remote "https://github.com/${repo}" HEAD | cut -f1; fi

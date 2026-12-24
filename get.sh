#!/bin/bash
# Installs or updates ZenJira: downloads the source of the newest release, builds it on this Mac, and opens it.
#
#   curl -fsSL https://raw.githubusercontent.com/idanso/ZenJira/master/get.sh | bash
#
# Optional: a version to install, for example  bash get.sh v1.0.0
#           or the newest code, not yet released:  bash get.sh master
set -euo pipefail

REPO="https://github.com/idanso/ZenJira"

main() {
  local tag="${1:-}" dir
  if [ "$(uname -s)" != Darwin ]; then echo "ZenJira is a Mac app."; exit 1; fi
  if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then echo "ZenJira needs macOS 26 or later."; exit 1; fi
  if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Apple's command line tools are needed to build ZenJira. Run this, wait for it to finish, then try again:"
    echo "    xcode-select --install"
    exit 1
  fi

  # A download that stalls is tried again instead of waiting forever.
  local patient=(--connect-timeout 20 --speed-limit 100 --speed-time 30 --retry 3)
  if [ -z "$tag" ]; then
    # The "latest" page forwards to the newest version.
    tag="$(curl -fsSLI "${patient[@]}" --max-time 60 -o /dev/null -w '%{url_effective}' "$REPO/releases/latest")" || { echo "Couldn't reach GitHub."; exit 1; }
    tag="${tag##*/}"
    # Before the first release that page is the empty list of releases. Then take the newest code.
    if [ "$tag" = releases ]; then tag=master; fi
  fi
  local ref="tags/$tag"
  if [ "$tag" = master ]; then ref="heads/master"
  elif ! [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "Couldn't find the newest version of ZenJira."; exit 1; fi

  dir="$(mktemp -d)"
  if [ "$tag" = master ]; then echo "Downloading the newest code of ZenJira..."; else echo "Downloading ZenJira ${tag#v}..."; fi
  curl -fsSL "${patient[@]}" "$REPO/archive/refs/$ref.tar.gz" -o "$dir/zenjira.tar.gz" || { echo "Couldn't download ZenJira $tag."; exit 1; }
  mkdir "$dir/source"
  LC_ALL=C tar -xzf "$dir/zenjira.tar.gz" -C "$dir/source" --strip-components 1
  # On a failure the folder stays, so build.log can be read.
  bash "$dir/source/install.sh" || exit 1
  rm -rf "$dir"
}

# Runs only once the whole script has arrived.
main "$@"

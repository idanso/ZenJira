#!/bin/bash
# Installs or updates jira2tab: downloads the source of the newest release, builds it on this Mac, and opens it.
#
#   curl -fsSL https://raw.githubusercontent.com/idanso/jira2tab/master/get.sh | bash
#
# Optional: a version to install, for example  bash get.sh v1.0.0
#           or the newest code, not yet released:  bash get.sh master
set -euo pipefail

REPO="https://github.com/idanso/jira2tab"

main() {
  local tag="${1:-}" dir
  if [ "$(uname -s)" != Darwin ]; then echo "jira2tab is a Mac app."; exit 1; fi
  if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then echo "jira2tab needs macOS 26 or later."; exit 1; fi
  if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Apple's command line tools are needed to build jira2tab. Run this, wait for it to finish, then try again:"
    echo "    xcode-select --install"
    exit 1
  fi

  if [ -z "$tag" ]; then
    # The "latest" page forwards to the newest version.
    tag="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$REPO/releases/latest")" || { echo "Couldn't reach GitHub."; exit 1; }
    tag="${tag##*/}"
  fi
  local ref="tags/$tag"
  if [ "$tag" = master ]; then ref="heads/master"
  elif ! [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "Couldn't find the newest version of jira2tab."; exit 1; fi

  dir="$(mktemp -d)"
  echo "Downloading jira2tab ${tag#v}..."
  curl -fsSL "$REPO/archive/refs/$ref.tar.gz" -o "$dir/jira2tab.tar.gz" || { echo "Couldn't download jira2tab $tag."; exit 1; }
  mkdir "$dir/source"
  LC_ALL=C tar -xzf "$dir/jira2tab.tar.gz" -C "$dir/source" --strip-components 1
  # On a failure the folder stays, so build.log can be read.
  bash "$dir/source/install.sh" || exit 1
  rm -rf "$dir"
}

# Runs only once the whole script has arrived.
main "$@"

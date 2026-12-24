#!/bin/bash
# Puts the pictures on a branch of their own, so they can be looked at without downloading a build. For the build server.
# Usage: bash Tests/keep-pictures.sh <folder with the pictures> <branch>
set -euo pipefail
P="$(mktemp -d)"; cp "$1"/*.png "$P/"
git checkout -q --orphan "$2"; git rm -rfq --cached .
export GIT_WORK_TREE="$P"
git add -A
git -c user.name=github-actions -c user.email="41898282+github-actions[bot]@users.noreply.github.com" commit -qm "Pictures of $GITHUB_SHA"
git push -qf origin "$2"

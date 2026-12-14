#!/usr/bin/env bash
# Commits the published JSON (public/) and the job database (state/) back to the repository.
# These are generated files, so if main moved on meanwhile, this run's copies simply win.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
BRANCH="${GITHUB_REF_NAME:-main}"
SAVE=$(mktemp -d)
cp -r public "$SAVE/public"
mkdir -p "$SAVE/state" && cp state/gulfphysio.db "$SAVE/state/"
for i in 1 2 3; do
  git fetch -q origin "$BRANCH"
  git reset -q --hard "origin/$BRANCH"
  rm -rf public && cp -r "$SAVE/public" public
  mkdir -p state && cp "$SAVE/state/gulfphysio.db" state/
  git add -f public state/gulfphysio.db
  if git diff --cached --quiet; then echo "No changes"; exit 0; fi
  git commit -q -m "$1"
  git push -q origin "HEAD:$BRANCH" && exit 0
  sleep 5
done
exit 1

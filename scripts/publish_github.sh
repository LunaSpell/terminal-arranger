#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

repo="${1:-terminal-arranger}"
visibility="${2:-public}"

if ! command -v gh >/dev/null 2>&1; then
  echo "GitHub CLI was not found. Install it first: https://cli.github.com/" >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "GitHub CLI is not logged in. Run this first:" >&2
  echo "  gh auth login" >&2
  exit 1
fi

if [ ! -d .git ]; then
  git init
  git branch -M main
fi

if ! git diff --quiet || ! git diff --cached --quiet || [ -z "$(git rev-parse --verify HEAD 2>/dev/null || true)" ]; then
  git add .
  git commit -m "Initial release"
fi

gh repo create "$repo" "--$visibility" --source=. --remote=origin --push

echo "Published to GitHub as $repo."

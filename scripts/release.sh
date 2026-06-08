#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

version="${1:-}"
if [ -z "$version" ]; then
  echo "Usage: scripts/release.sh v1.0.0" >&2
  exit 1
fi

case "$version" in
  v*) ;;
  *)
    echo "Version must start with v, for example v1.0.0" >&2
    exit 1
    ;;
esac

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "Working tree is dirty. Commit changes before releasing." >&2
  exit 1
fi

make clean package
git tag -a "$version" -m "$version"

echo "Created tag $version and dist/TerminalArranger.zip."
echo "Push the tag to publish a GitHub Release:"
echo "  git push origin main --tags"

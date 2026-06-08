#!/bin/sh
set -eu

cd "$(dirname "$0")"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "TerminalArranger only supports macOS." >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc was not found. Install Xcode Command Line Tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

if ! command -v make >/dev/null 2>&1; then
  echo "make was not found. Install Xcode Command Line Tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

make install

echo
echo "TerminalArranger is installed."
echo "Press Option+T to arrange visible Terminal windows."

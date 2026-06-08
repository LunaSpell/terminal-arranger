#!/bin/sh
set -eu

cd "$(dirname "$0")"

make uninstall

echo "TerminalArranger is uninstalled."

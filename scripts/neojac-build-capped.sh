#!/bin/sh
# Build a Jackal binary under a memory cap and a timeout.
#
# The point is to fail fast instead of thrashing the box: a build that wants
# gigabytes has almost certainly linked Node or a package into the harness
# (see scripts/no-node-in-harness.py), and it should die in seconds rather than
# swap the VM out from under the session.
#
# Usage (from app/):  ../scripts/neojac-build-capped.sh tui/shell.jac .jac/bin/jackal-tui [extra ninja args...]
# Cap:                MEMORY_MAX env, default 3G
set -eu

MEMORY_MAX=${MEMORY_MAX:-3G}
src=${1:?usage: neojac-build-capped.sh <source.jac> <output> [args...]}
out=${2:?usage: neojac-build-capped.sh <source.jac> <output> [args...]}
shift 2

if ! command -v systemd-run >/dev/null 2>&1; then
  exec neojac build "$src" -o "$out" "$@"
fi

exec sudo -n systemd-run --quiet --scope \
  -p MemoryMax="$MEMORY_MAX" -p MemorySwapMax=0 \
  --uid="$(id -u)" --gid="$(id -g)" \
  --setenv=PATH="$PATH" --setenv=HOME="$HOME" \
  --working-directory="$PWD" \
  timeout 900 neojac build "$src" -o "$out" "$@"

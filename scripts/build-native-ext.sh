#!/bin/sh
# Build a Pi extension written in Jac into a standalone native extension binary.
#
# The result speaks the same JSON-lines protocol as the Node sidecar
# (`app/plugin_host/host.mjs`), so the harness can spawn either without changes
# to the protocol. Nothing in it links Node:
#
#   single-file native extension   5.0 MB, builds in a few seconds
#   importing a local .jac module  125 MB (neojac's multi-module path falls back
#                                  to the interpreted runtime)
#   linking Node                   141 MB
#
# Hence "single file": the host and the extension are concatenated before the
# build. Keep a native extension to one .jac file with no imports but the
# language's own stdlib.
#
# The extension is refused whole (nothing written) if scripts/jac-extension-gate.py
# says it depends on JavaScript, Node, npm or Pi's own runtime.
#
# Usage: scripts/build-native-ext.sh <ext.jac> [output]
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
ext=${1:?usage: build-native-ext.sh <ext.jac> [output]}
out=${2:-}

case "$ext" in
  /*) ;;
  *) ext="$(pwd)/$ext" ;;
esac
if [ ! -f "$ext" ]; then
  echo "no such file: $ext" >&2
  exit 2
fi
[ -n "$out" ] || out="${ext%.jac}"

# 1. Refuse anything that needs JavaScript.
python3 "$root/scripts/jac-extension-gate.py" "$ext" || {
  echo "refused: $ext needs JavaScript; ship it as .ts through app/plugin_host/ instead" >&2
  exit 1
}

# 2. It must expose activate(pi).
if ! grep -qE '^[[:space:]]*(async[[:space:]]+)?def[[:space:]]+(:priv[[:space:]]+)?activate[[:space:]]*\(' "$ext"; then
  echo "refused: $ext has no top-level activate(pi)" >&2
  exit 1
fi
if grep -qE '^with[[:space:]]+entry' "$ext"; then
  echo "refused: $ext has its own entry block; the host owns the entry" >&2
  exit 1
fi

id=$(basename "${ext%.jac}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 3. One file: host + extension + entry. A local module import costs 120 MB.
{
  cat "$root/native/ext_host.jac"
  echo
  sed -e '/^[[:space:]]*import[[:space:]]/d' "$ext"
  printf '\nwith entry {\n    run_host(activate, "%s");\n}\n' "$id"
} > "$work/ext.jac"

# 4. Build under a memory cap so a surprise fails fast instead of swapping.
(cd "$work" && MEMORY_MAX=${MEMORY_MAX:-3G} sh "$root/scripts/neojac-build-capped.sh" ext.jac "$out" >&2) || {
  echo "build failed: $ext" >&2
  exit 1
}

echo "built: $out ($(du -h "$out" | cut -f1))"

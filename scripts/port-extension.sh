#!/bin/sh
# Port a Pi extension to Jac — or refuse the whole thing, loudly.
#
# A native extension has to compile into a JavaScript-free Jac module. `neojac
# port` gets most of the way there, but its output still reaches for the JS
# value model (`import from js { js_array, ... }`), Node built-ins and Pi's own
# runtime packages. Under the native path that is not a soft failure: the
# extension is refused whole and nothing is kept, so no half-working artifact
# can be installed by accident.
#
# Usage: scripts/port-extension.sh <file.ts|file.jac|dir> [outdir]
# Exits 1 and removes what it wrote if any source is refused.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
src=${1:?usage: port-extension.sh <file.ts|file.jac|dir> [outdir]}
outdir=${2:-}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

port_one() {
    file=$1
    base=$(basename "$file")
    stem=${base%.*}
    # Port into a scratch dir first: nothing reaches the output until it passes.
    neojac port "$file" -o "$work/$stem.jac" >"$work/$stem.log" 2>&1 || {
        echo "refused: $base — port does not translate it yet"
        sed -n '1,6p' "$work/$stem.log" | sed 's/^/    /'
        return 1
    }
    if ! python3 "$here/jac-extension-gate.py" "$work/$stem.jac" >"$work/$stem.gate" 2>&1; then
        echo "refused: $base — it needs JavaScript, and the native path links none"
        sed -n '2,$p' "$work/$stem.gate" | sed 's/^/    /'
        echo "    (ship it as .ts through the sidecar instead: app/plugin_host/)"
        return 1
    fi
    if [ -n "$outdir" ]; then
        mkdir -p "$outdir"
        mv "$work/$stem.jac" "$outdir/$stem.jac"
        echo "ported: $outdir/$stem.jac"
    else
        mv "$work/$stem.jac" "$(dirname "$file")/$stem.jac"
        echo "ported: $(dirname "$file")/$stem.jac"
    fi
}

rc=0
if [ -d "$src" ]; then
    for f in "$src"/*.ts "$src"/*.jac; do
        [ -e "$f" ] || continue
        port_one "$f" || rc=1
    done
else
    port_one "$src" || rc=1
fi
exit $rc

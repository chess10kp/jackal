#!/usr/bin/env bash
# Test, build, smoke-test and package a release into dist/. Needs neojac, node,
# git and python3 on PATH. With RELEASE_TAG set, it must match app/jac.toml.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo=$PWD

version=$(sed -n 's/^version = "\(.*\)"$/\1/p' app/jac.toml | head -1)
[[ -n $version ]] || { echo "no version in app/jac.toml" >&2; exit 1; }
if [[ -n ${RELEASE_TAG:-} && $RELEASE_TAG != "v$version" ]]; then
  echo "tag $RELEASE_TAG does not match app/jac.toml version $version" >&2
  exit 1
fi

name=jackal-$version-linux-$(uname -m)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cd app
neojac install --frozen
neojac build jackal -o .jac/bin/jackal --release
# A Python-runtime import turns the output into a directory.
[[ -f .jac/bin/jackal ]] || { echo "build did not produce a single file" >&2; exit 1; }
[[ $(.jac/bin/jackal --version) == "jackal $version" ]] || {
  echo "jackal --version must match app/jac.toml" >&2
  exit 1
}

export JACKAL_TUI_BIN=$PWD/.jac/bin/jackal
for module in agent/fusion agent/fusion_gate agent/worktrees agent/jobs \
  agent/agent_tools agent/session tui/harness tui/runtime e2e/integrations e2e/tui; do
  echo "== $module"
  neojac test "$module.jac"
done
cd "$repo"

stage=$work/$name
install -Dm755 app/.jac/bin/jackal "$stage/bin/jackal"
install -Dm644 -t "$stage/lib/jackal-agent/plugin_host" \
  app/plugin_host/{host.mjs,pi_shim.mjs,pi_surface.json,package.json}
install -m644 README.md LICENSE "$stage/"
mkdir -p dist
tar -C "$work" --sort=name --owner=0 --group=0 --numeric-owner \
  --mtime="@$(git log -1 --format=%ct)" -czf "dist/$name.tar.gz" "$name"

# Smoke-test what users unpack, not the build tree.
mkdir "$work/unpacked" "$work/project" "$work/home"
tar -C "$work/unpacked" -xzf "dist/$name.tar.gz"
(
  cd "$work/project"
  unset JACKAL_ROOT
  node "$work/unpacked/$name/lib/jackal-agent/plugin_host/host.mjs" </dev/null
  HOME=$work/home JACKAL_AGENT_DIR=$work/home JACKAL_MODEL=mock TAIL=100000 \
    python3 "$repo/scripts/native-tui-smoke.py" "$work/unpacked/$name/bin/jackal" \
    hello $'\r' $'/exit\r' >"$work/smoke"
)
# The painter may move the cursor over the blank, which the smoke script strips.
if ! grep -qE 'mock: ?hello' "$work/smoke" || ! grep -q 'still_running: False' "$work/smoke"; then
  cat "$work/smoke"
  echo "packaged binary failed the TUI smoke test" >&2
  exit 1
fi

(cd dist && sha256sum "$name.tar.gz" | tee "$name.tar.gz.sha256")

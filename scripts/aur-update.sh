#!/usr/bin/env bash
# Move an AUR clone to a release, build the package and commit the result. Run on
# Arch as a non-root user with the package's depends installed. Pushes nothing.
#
#   scripts/aur-update.sh <aur-clone> <version>
set -euo pipefail
action=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.github/actions/setup-neojac/action.yml
dir=$1
version=$2

# The source package builds with the compiler the release was built with.
pin() { sed -n "/^  $1:\$/,/default:/s/.*default: \"\(.*\)\"/\1/p" "$action"; }
neo=$(pin version)
neo_sha=$(pin sha256)
[[ -n $neo && -n $neo_sha ]] || { echo "no neojac pin in $action" >&2; exit 1; }

cd "$dir"
current=$(sed -n 's/^pkgver=//p' PKGBUILD)
if (($(vercmp "$version" "$current") < 0)); then
  echo "package is already at $current; not moving back to $version"
  exit 0
fi
if [[ $version != "$current" ]]; then
  sed -i "s/^pkgver=.*/pkgver=$version/; s/^pkgrel=.*/pkgrel=1/" PKGBUILD
fi
sed -i "s/^_neo=.*/_neo=$neo/" PKGBUILD
updpkgsums
if grep -q '^_neo=' PKGBUILD && ! grep -qF "'$neo_sha'" PKGBUILD; then
  echo "downloaded neojac $neo does not match the pinned checksum" >&2
  exit 1
fi

makepkg --force --noconfirm
makepkg --printsrcinfo >.SRCINFO

if git diff --quiet; then
  echo "package is already up to date"
  exit 0
fi
# Commit as whoever maintains the package.
GIT_AUTHOR_NAME=$(git log -1 --format=%an)
GIT_AUTHOR_EMAIL=$(git log -1 --format=%ae)
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
git commit -m "Update to $version" PKGBUILD .SRCINFO

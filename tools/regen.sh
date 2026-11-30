#!/bin/bash
# Regenerates the spec of a library package with rust2rpm, for a new version
# of its crate or after a change of its rust2rpm.toml. rust-rootasrole is
# maintained by hand: update it like any spec (Version, Release, %changelog).
#
# usage: tools/regen.sh PACKAGE [VERSION]
#   PACKAGE   package directory, rust-CRATE or rust-CRATE0.N for a compat one
#   VERSION   crate version, the latest one by default (the one of its series
#             for a compat package)
#
# The packager of the %changelog entry is $RPM_PACKAGER, "Name <email>".
# Needs podman and network access (crates.io).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 1 ] || { sed -n '2,/^set -e/p' "$0" | sed '$d;s/^# \{0,1\}//' >&2; exit 2; }
PACKAGE=${1%/}
VERSION=${2:-}
[ -n "${RPM_PACKAGER:-}" ] || { echo 'set RPM_PACKAGER="Name <email>"' >&2; exit 2; }
[ -f "$ROOT/$PACKAGE/$PACKAGE.spec" ] || { echo "no spec in $PACKAGE/" >&2; exit 2; }
[ "$PACKAGE" != rust-rootasrole ] || { echo "rust-rootasrole is maintained by hand" >&2; exit 2; }

crate=${PACKAGE#rust-}
args=(--no-rpmautospec --no-existence-check --auto-changelog-entry)
# rust-konst0.2: the crate konst, as a compat package
if [[ $crate =~ ^(.*[^0-9.])([0-9]+\.[0-9]+)$ ]]; then
    crate=${BASH_REMATCH[1]}
    args+=(--compat)
    VERSION=${VERSION:-${BASH_REMATCH[2]}}
fi
# reapply the patch of Cargo.toml, if the package has one
if ls "$ROOT/$PACKAGE"/*-fix-metadata.diff >/dev/null 2>&1; then
    args+=(-r)
fi
# the crates whose license file is not in the crate: see the extra sources
if grep -q '^license-files' "$ROOT/$PACKAGE/rust2rpm.toml" 2>/dev/null; then
    args+=(-I)
fi

IMAGE=localhost/rootasrole-fedora-build
if ! podman image exists "$IMAGE"; then
    podman build -t "$IMAGE" -f "$ROOT/tools/Containerfile" "$ROOT/tools"
fi
podman run --rm -v "$ROOT/$PACKAGE:/package" -w /package -e RPM_PACKAGER \
    "$IMAGE" rust2rpm "${args[@]}" "$crate${VERSION:+@$VERSION}"

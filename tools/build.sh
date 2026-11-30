#!/bin/bash
# Builds the packages of this repository with mock, in a Fedora container, in
# the order of the file "packages": each package is built against the ones
# built before it (mock --chain), as COPR or Koji would build them.
#
# usage: tools/build.sh [-k] [-r MOCK_CONFIG] [PACKAGE...]
#   -k              keep going after a package fails to build
#   -r MOCK_CONFIG  mock configuration, fedora-45-x86_64 by default
#                   (fedora-rawhide-x86_64 for rawhide)
#   PACKAGE         package directories to build, all of "packages" by default;
#                   the RPMs already in out/MOCK_CONFIG/ are used for the others
#
# Results go to out/MOCK_CONFIG/: the source RPMs in srpms/, and the RPMs and
# build logs of each package in repo/results/MOCK_CONFIG/, a dnf repository.
# Needs podman, and network access for the sources and the Fedora mirrors.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CONFIG=fedora-45-x86_64
KEEP_GOING=
while getopts kr: opt; do
    case $opt in
    k) KEEP_GOING=1 ;;
    r) CONFIG=$OPTARG ;;
    *) sed -n '2,/^set -e/p' "$0" | sed '$d;s/^# \{0,1\}//' >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))

if [ $# -eq 0 ]; then
    set -- $(sed 's/#.*//' "$ROOT/packages")
fi
for package in "$@"; do
    [ -f "$ROOT/$package/$package.spec" ] || { echo "no spec in $package/" >&2; exit 2; }
done

IMAGE=localhost/rootasrole-fedora-build
if ! podman image exists "$IMAGE"; then
    podman build -t "$IMAGE" -f "$ROOT/tools/Containerfile" "$ROOT/tools"
fi

mkdir -p "$ROOT/out/$CONFIG"
# mock needs the privileges of its own user namespace: --privileged gives
# nothing more than the user who runs podman has. The volume keeps the mock
# caches (Fedora packages, chroot) between two runs.
podman run --rm --privileged \
    -v "$ROOT:/repo:ro" \
    -v "$ROOT/out/$CONFIG:/out" \
    -v rootasrole-mock-cache:/var/cache/mock \
    -e KEEP_GOING="$KEEP_GOING" \
    "$IMAGE" /repo/tools/build-in-container.sh "$CONFIG" "$@"

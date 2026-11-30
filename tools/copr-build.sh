#!/bin/bash
# Submits the packages of this repository to a COPR project, in the order of
# the file "packages": each build starts once the one before it succeeded
# (copr-cli build --after-build-id), so that it finds the packages it needs.
#
# usage: tools/copr-build.sh [-n] PROJECT [PACKAGE...]
#   -n        build the source RPMs into out/srpms/, without submitting them
#   PROJECT   the COPR project, OWNER/NAME or NAME
#   PACKAGE   package directories to submit, all of "packages" by default
#
# copr-cli runs in the container of tools/build.sh, with the API token of
# ~/.config/copr (https://copr.fedorainfracloud.org/api/). The project builds
# for the chroots that it was created with.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SUBMIT=1
while getopts n opt; do
    case $opt in
    n) SUBMIT= ;;
    *) sed -n '2,/^set -e/p' "$0" | sed '$d;s/^# \{0,1\}//' >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[ $# -ge 1 ] || { sed -n '2,/^set -e/p' "$0" | sed '$d;s/^# \{0,1\}//' >&2; exit 2; }
PROJECT=$1
shift

if [ $# -eq 0 ]; then
    set -- $(sed 's/#.*//' "$ROOT/packages")
fi
for package in "$@"; do
    [ -f "$ROOT/$package/$package.spec" ] || { echo "no spec in $package/" >&2; exit 2; }
done
if [ -n "$SUBMIT" ] && [ ! -f "$HOME/.config/copr" ]; then
    echo "no ~/.config/copr: get it from https://copr.fedorainfracloud.org/api/" >&2
    exit 1
fi

IMAGE=localhost/rootasrole-fedora-build
if ! podman image exists "$IMAGE"; then
    podman build -t "$IMAGE" -f "$ROOT/tools/Containerfile" "$ROOT/tools"
fi

mkdir -p "$ROOT/out/srpms"
podman run --rm \
    -v "$ROOT:/repo:ro" \
    -v "$ROOT/out/srpms:/out" \
    ${SUBMIT:+-v "$HOME/.config/copr:/root/.config/copr:ro"} \
    -e SUBMIT="$SUBMIT" \
    "$IMAGE" /repo/tools/copr-in-container.sh "$PROJECT" "$@"

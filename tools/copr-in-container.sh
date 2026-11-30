#!/bin/bash
# Run by tools/copr-build.sh in its container: $1 is the COPR project, the
# other arguments are the package directories, in build order.
set -euo pipefail

PROJECT=$1
shift
WORK=/root/work
mkdir -p "$WORK"

after=
for package in "$@"; do
    cp -a "/repo/$package" "$WORK/"
    spectool -g -C "$WORK/$package" "$WORK/$package/$package.spec" >/dev/null
    srpm=$(rpmbuild -bs \
        --define "_sourcedir $WORK/$package" \
        --define "_srcrpmdir /out" \
        --define "dist %{nil}" \
        "$WORK/$package/$package.spec" | sed -n 's/^Wrote: //p')
    echo "$srpm"
    [ -n "$SUBMIT" ] || continue
    output=$(copr-cli build --nowait ${after:+--after-build-id "$after"} "$PROJECT" "$srpm")
    echo "$output"
    after=$(printf '%s\n' "$output" | sed -n 's/^Created builds: \([0-9]*\).*/\1/p')
    [ -n "$after" ] || { echo "no build id for $package" >&2; exit 1; }
done

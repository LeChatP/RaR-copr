#!/bin/bash
# Run by tools/copr-build.sh in its container: $1 is the COPR project, the
# other arguments are the package directories, in build order.
set -euo pipefail

PROJECT=$1
shift
WORK=/root/work
mkdir -p "$WORK"
. /repo/tools/common.sh

# the chroots of the project that build the chain (see tools/common.sh)
chain_chroots=()
if [ -n "$SUBMIT" ]; then
    chroots=$(python3 - "$PROJECT" <<'PY'
import sys
from copr.v3 import Client
client = Client.create_from_config_file()
owner, _, name = sys.argv[1].rpartition("/")
for chroot in sorted(client.project_proxy.get(owner or client.config["username"], name).chroot_repos):
    print(chroot)
PY
)
    chain=
    for chroot in $chroots; do
        if uses_chain "$chroot"; then
            chain_chroots+=(--chroot "$chroot")
            chain+=" $chroot"
        fi
    done
    echo "chroots of $PROJECT:" $chroots
    echo "chroots of the chain:${chain:- none}"
fi

after=
for package in "$@"; do
    cp -a "/repo/$package" "$WORK/"
    spectool -g -C "$WORK/$package" "$WORK/$package/$package.spec" >/dev/null
    /repo/tools/vendor.sh "$WORK/$package/$package.spec" "$WORK/$package" /sources
    # --with vendor: the source RPM has the sources of the vendored build too,
    # for the chroots that build it
    srpm=$(rpmbuild -bs --with vendor \
        --define "_sourcedir $WORK/$package" \
        --define "_srcrpmdir /out" \
        --define "dist %{nil}" \
        "$WORK/$package/$package.spec" | sed -n 's/^Wrote: //p')
    echo "$srpm"
    [ -n "$SUBMIT" ] || continue
    chroot_args=()
    if [[ " $VENDORED_PACKAGES " != *" $package "* ]]; then
        # a package of the chain: for the chroots of Fedora 45 and later only
        if [ ${#chain_chroots[@]} -eq 0 ]; then
            echo "$package: no chroot of Fedora 45 or later, not submitted"
            continue
        fi
        chroot_args=("${chain_chroots[@]}")
    fi
    output=$(copr-cli build --nowait "${chroot_args[@]}" ${after:+--after-build-id "$after"} "$PROJECT" "$srpm")
    echo "$output"
    after=$(printf '%s\n' "$output" | sed -n 's/^Created builds: \([0-9]*\).*/\1/p')
    [ -n "$after" ] || { echo "no build id for $package" >&2; exit 1; }
done

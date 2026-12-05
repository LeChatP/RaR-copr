#!/bin/bash
# Run by tools/build.sh in its container: $1 is the mock configuration, the
# other arguments are the package directories to build, in order.
set -euo pipefail

CONFIG=$1
shift
WORK=/home/builder/work
install -d -o builder -g builder "$WORK" "$WORK/srpms" "$WORK/repo"
# the packages built by an earlier run, for the ones that are not rebuilt
if [ -d /out/repo ]; then
    cp -a /out/repo/. "$WORK/repo/"
    chown -R builder:builder "$WORK/repo"
fi

srpms=()
for package in "$@"; do
    cp -a "/repo/$package" "$WORK/"
    chown -R builder:builder "$WORK/$package"
    runuser -u builder -- spectool -g -C "$WORK/$package" "$WORK/$package/$package.spec" >/dev/null
    /repo/tools/vendor.sh "$WORK/$package/$package.spec" "$WORK/$package" /sources
    chown -R builder:builder "$WORK/$package"
    # --with vendor: the source RPM has the sources of the vendored build too,
    # which the configuration that builds it may use (see tools/common.sh)
    srpm=$(runuser -u builder -- rpmbuild -bs --with vendor \
        --define "_sourcedir $WORK/$package" \
        --define "_srcrpmdir $WORK/srpms" \
        "$WORK/$package/$package.spec" | sed -n 's/^Wrote: //p')
    srpms+=("$srpm")
    # mock --chain skips a package that it built already, with the same
    # name-version-release: a package that is asked for is built again
    nvr=$(basename "$srpm" .src.rpm)
    rm -rf "${WORK:?}/repo/results/$CONFIG/${nvr:?}" "/out/repo/results/$CONFIG/$nvr"
done

status=0
runuser -u builder -- mock -r "$CONFIG" --isolation=simple --no-bootstrap-image \
    --chain ${KEEP_GOING:+--continue} --localrepo="$WORK/repo" "${srpms[@]}" || status=$?

mkdir -p /out/srpms /out/repo
cp -a "$WORK/srpms/." /out/srpms/
cp -a "$WORK/repo/." /out/repo/
# root of the container is the user who runs podman: builder is not
chown -R root:root /out /sources
exit $status

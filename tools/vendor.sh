#!/bin/bash
# Run in the container of tools/build.sh and tools/copr-build.sh, after
# spectool: makes the sources of the vendored build of a spec that has one
# (only rust-rootasrole, see its %bcond vendor), named after its crate
# CRATE-VERSION.crate:
# * CRATE-VERSION-vendor.tar.xz, with
#   - vendor/: the crates of the Cargo.lock of the crate, from cargo vendor;
#   - dosr.en_US.8 and dosr.fr_FR.8: the man pages, rendered by pandoc, which
#     most distributions other than Fedora, openSUSE and EPEL do not have;
# * CRATE-VERSION-bundled.inc: the Provides: bundled(crate(NAME)) = VERSION
#   of these crates, which the spec includes. They are the ones that
#   %cargo_vendor_manifest of Fedora lists (cargo2rpm write-vendor-manifest):
#   every crate of the tree for all targets and features, dev ones included,
#   but the crate itself.
#
# usage: vendor.sh SPEC SOURCEDIR CACHEDIR
#   SPEC       the spec, whose Source0 is the crate, already in SOURCEDIR
#   SOURCEDIR  where the sources go
#   CACHEDIR   where they are kept between two runs, and taken from: the
#              sources of a version are made once (delete them to make them
#              again)
set -euo pipefail

SPEC=$1
SOURCEDIR=$2
CACHEDIR=$3

grep -q -- '-vendor\.tar\.xz' "$SPEC" || exit 0
# without vendor: the vendored build includes the file that this script makes
parsed=$(rpmspec -P --without vendor "$SPEC")
crate=$(sed -n 's/^Source0\{0,1\}: *.*#\/\(.*\.crate\)$/\1/p' <<<"$parsed")
[ -n "$crate" ] && [ -f "$SOURCEDIR/$crate" ] || { echo "no crate for $SPEC" >&2; exit 1; }
version=$(rpmspec -q --srpm --qf '%{version}' --without vendor "$SPEC")
tarball=${crate%.crate}-vendor.tar.xz
provides=${crate%.crate}-bundled.inc

if [ -f "$CACHEDIR/$tarball" ] && [ -f "$CACHEDIR/$provides" ]; then
    cp -p "$CACHEDIR/$tarball" "$CACHEDIR/$provides" "$SOURCEDIR/"
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src" "$tmp/out"
tar -xzf "$SOURCEDIR/$crate" -C "$tmp/src"
dir=$tmp/src/${crate%.crate}
export CARGO_HOME=$tmp/cargo-home

# --locked: the crates are the ones of the Cargo.lock that upstream ships
(cd "$dir" && cargo -q vendor --locked "$tmp/out/vendor" >/dev/null)

# the tree of cargo2rpm write-vendor-manifest, from the vendored crates; the
# lines of the crate itself have its path, those of crates already listed end
# in (*)
(cd "$dir" && cargo tree --workspace --offline --locked \
    --config 'source.crates-io.replace-with="vendored"' \
    --config "source.vendored.directory=\"$tmp/out/vendor\"" \
    --edges=normal,build,dev --target=all --all-features \
    --prefix=none --format '{p}') |
    grep -v -e "($dir" -e ' (\*)$' -e '^$' | sed 's/ (proc-macro)$//' | sort -u |
    awk '
    # NAME vVERSION, VERSION as semver: a pre-release sorts before its
    # release in rpm with ~, the separators that rpm refuses become _
    !/^[A-Za-z][A-Za-z0-9_-]* v[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.+-]*)?$/ {
        print "unexpected line of cargo tree: " $0 > "/dev/stderr"; exit 1
    }
    {
        name = $1; version = substr($2, 2); build = ""
        if (index(version, "+")) {
            build = "+" substr(version, index(version, "+") + 1)
            version = substr(version, 1, index(version, "+") - 1)
        }
        if (index(version, "-")) {
            pre = substr(version, index(version, "-") + 1)
            gsub(/-/, "_", pre)
            version = substr(version, 1, index(version, "-") - 1) "~" pre
        }
        gsub(/-/, "_", build)
        printf "Provides:       bundled(crate(%s)) = %s%s\n", name, version, build
    }' > "$tmp/$provides"
[ -s "$tmp/$provides" ]

for page in en_US fr_FR; do
    sed "s/PACKAGE_VERSION/$version/g" "$dir/resources/man/$page.md" > "$tmp/dosr.$page.md"
    pandoc -s -t man "$tmp/dosr.$page.md" -o "$tmp/out/dosr.$page.8"
done

# the same bytes for the same files
tar -C "$tmp/out" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    -cf - vendor dosr.en_US.8 dosr.fr_FR.8 | xz -T0 -9 > "$tmp/$tarball"
cp -p "$tmp/$tarball" "$tmp/$provides" "$CACHEDIR/"
cp -p "$tmp/$tarball" "$tmp/$provides" "$SOURCEDIR/"
echo "made $tarball and $provides" >&2

# Sourced by the scripts of tools/, on the host and in the build container.

# The two ways to build rust-rootasrole (see its spec):
# * on Fedora 45 and later, against the crates that Fedora packages: the other
#   packages of "packages" give the ones that Fedora lacks (the chain);
# * on every other distribution, with the crates of the Cargo.lock of the
#   crate, vendored: it needs no other package of this repository.
# The %bcond vendor of rust-rootasrole.spec makes the same split.
VENDORED_PACKAGES="rust-rootasrole"

# $1: a mock configuration or a COPR chroot. True if it builds the chain.
uses_chain() {
    case $1 in
    fedora-rawhide-* | fedora-4[5-9]-* | fedora-[5-9][0-9]-*) return 0 ;;
    *) return 1 ;;
    esac
}

# The packages of "packages", in build order.
all_packages() {
    sed 's/#.*//' "$ROOT/packages"
}

# Builds the image of tools/Containerfile if it does not exist yet. Its tag is
# the hash of the Containerfile: an image built from an older one is not used.
IMAGE=
ensure_image() {
    IMAGE=localhost/rootasrole-fedora-build:$(sha256sum "$ROOT/tools/Containerfile" | cut -c1-12)
    if ! podman image exists "$IMAGE"; then
        podman build -t "$IMAGE" -f "$ROOT/tools/Containerfile" "$ROOT/tools"
    fi
}

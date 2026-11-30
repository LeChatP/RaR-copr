#!/bin/bash
# Installs the built packages in the virtual machine, as root (see the Vagrantfile), with what
# e2e.sh needs to run, and takes e2e.sh from the crate in the source RPM of rust-rootasrole.
set -euo pipefail

RPMS=/home/vagrant/rpms

# the RPMs of tools/build.sh, as a repository
mock_config=$(basename "$(dirname "$(find "$RPMS/repo/results" -mindepth 2 -maxdepth 2 -name repodata | head -n 1)")")
cat > /etc/yum.repos.d/rootasrole-local.repo <<REPO
[rootasrole-local]
name=RootAsRole, built by tools/build.sh
baseurl=file://$RPMS/repo/results/$mock_config
gpgcheck=0
enabled=1
REPO

# what e2e.sh needs: a compiler and the PAM headers for its test modules, the editors that it runs
# under the sandbox of chsr editor, the tools of its checks (script is not in util-linux on Fedora)
dnf -y install gcc pam-devel python3 e2fsprogs libcap procps-ng util-linux util-linux-script \
    audit vim-enhanced nano emacs-nox joe micro cpio
systemctl enable --now auditd || :

# e2e.sh of the packaged version
srpm=$(ls "$RPMS"/srpms/rust-rootasrole-[0-9]*.src.rpm | sort -V | tail -n 1)
work=$(mktemp -d)
(cd "$work" && rpm2cpio "$srpm" | cpio -id --quiet '*.crate' && tar xzf ./*.crate --wildcards '*/tests/vagrant/e2e.sh')
install -m 0755 "$work"/*/tests/vagrant/e2e.sh /root/e2e.sh
rm -rf "$work"
# e2e.sh looks for the directory of the PAM modules under /lib and /usr/lib: on Fedora, it is
# /usr/lib64/security, and its test modules were built in the current directory, where PAM does
# not find them
sed -i 's|find /lib /usr/lib -name|find /lib /usr/lib /usr/lib64 -name|' /root/e2e.sh

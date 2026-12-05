#!/bin/bash
# Installs the built packages in the virtual machine, as root (see the Vagrantfile), with what
# e2e.sh needs to run, and takes e2e.sh from the crate in the source RPM of rust-rootasrole.
# dnf on Fedora and EL, zypper on openSUSE.
set -euo pipefail

RPMS=/home/vagrant/rpms
. /etc/os-release

# the RPMs of tools/build.sh, as a repository
mock_config=$(basename "$(dirname "$(find "$RPMS/repo/results" -mindepth 2 -maxdepth 2 -name repodata | head -n 1)")")
repo=$RPMS/repo/results/$mock_config
case " $ID ${ID_LIKE:-} " in
*" suse "* | *" opensuse "*)
    zypper --non-interactive removerepo rootasrole-local >/dev/null 2>&1 || :
    zypper --non-interactive addrepo --no-gpgcheck --refresh "file://$repo" rootasrole-local
    ;;
*)
    cat > /etc/yum.repos.d/rootasrole-local.repo <<REPO
[rootasrole-local]
name=RootAsRole, built by tools/build.sh
baseurl=file://$repo
gpgcheck=0
enabled=1
REPO
    ;;
esac

# what e2e.sh needs: a compiler and the PAM headers for its test modules, the editors that it runs
# under the sandbox of chsr editor, the tools of its checks, man for check-package.sh. The ones
# that a distribution lacks are left out: e2e.sh skips their checks.
case " $ID ${ID_LIKE:-} " in
*" suse "* | *" opensuse "*)
    # the Tumbleweed box installs no documentation (zypp-excludedocs), so no man page of dosr
    # either: check-package.sh checks them
    if rpm -q zypp-excludedocs >/dev/null 2>&1; then
        zypper --non-interactive remove zypp-excludedocs
    fi
    zypper --non-interactive refresh
    zypper --non-interactive install gcc pam-devel python3 e2fsprogs libcap-progs procps \
        util-linux audit cpio man
    for package in vim nano emacs-nox joe micro-editor; do
        zypper --non-interactive install "$package" || echo "$package: not installed"
    done
    ;;
*)
    if [ "$ID" != fedora ]; then
        # joe and micro are in EPEL, which needs CRB (PowerTools on EL 8) for some packages
        dnf -y install epel-release
        crb enable || :
    fi
    if dnf --version | grep -q dnf5; then
        skip=--skip-unavailable
    else
        skip=--setopt=strict=0
    fi
    # script is in util-linux-script on Fedora, in util-linux on EL; auditctl in audit-rules on
    # Fedora and EL 10, in audit on EL 8 and 9
    dnf -y install "$skip" gcc pam-devel python3 e2fsprogs libcap procps-ng util-linux \
        util-linux-script audit audit-rules vim-enhanced nano emacs-nox joe micro cpio man-db
    # e2e.sh needs Python 3.7 or later (subprocess.run(capture_output=)): EL 8 has 3.6
    if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 7))'; then
        dnf -y install python3.12
        alternatives --set python3 /usr/bin/python3.12
    fi
    ;;
esac
systemctl enable --now auditd || :
# pam_faillock in the PAM stack of the system, for the check of e2e.sh that dosr counts its
# failures, where authselect manages the stack (Fedora, EL 10; the EL 9 box has no profile)
if command -v authselect >/dev/null && authselect current >/dev/null 2>&1; then
    authselect enable-feature with-faillock
fi
# dosr sends the user to journalctl -t dosr for the reason of a refusal, and e2e.sh reads it as the
# user: journald gives each user a journal file of its own on persistent storage only, and EL
# keeps the journal in /run (rsyslog writes /var/log), where the user reads nothing
mkdir -p /var/log/journal
systemd-tmpfiles --create --prefix /var/log/journal
journalctl --flush

# e2e.sh of the packaged version
srpm=$(ls "$RPMS"/srpms/rust-rootasrole-[0-9]*.src.rpm | sort -V | tail -n 1)
work=$(mktemp -d)
(cd "$work" && rpm2cpio "$srpm" | cpio -id --quiet '*.crate' && tar xzf ./*.crate --wildcards '*/tests/vagrant/e2e.sh')
install -m 0755 "$work"/*/tests/vagrant/e2e.sh /root/e2e.sh
rm -rf "$work"
# e2e.sh looks for the directory of the PAM modules under /lib and /usr/lib: on these
# distributions, it is /usr/lib64/security, and its test modules were built in the current
# directory, where PAM does not find them
sed -i 's|find /lib /usr/lib -name|find /lib /usr/lib /usr/lib64 -name|' /root/e2e.sh
# e2e.sh edits the PAM service of dosr in /etc/pam.d: on openSUSE, the package has it in
# /usr/lib/pam.d, which an /etc/pam.d/dosr would override
dosr_rpm=$(ls "$repo"/*/dosr-[0-9]*.rpm | sort -V | tail -n 1)
pam_service=$(rpm -qlp "$dosr_rpm" | grep '/pam\.d/dosr$')
if [ "$pam_service" != /etc/pam.d/dosr ]; then
    sed -i -e "s|^PAM_SERVICE=/etc/pam.d/dosr\$|PAM_SERVICE=$pam_service|" \
        -e "s|^PAM_SERVICE_BACKUP=/etc/pam.d/.dosr.rar-e2e\$|PAM_SERVICE_BACKUP=${pam_service%/dosr}/.dosr.rar-e2e|" \
        /root/e2e.sh
    grep -q "^PAM_SERVICE=$pam_service\$" /root/e2e.sh
fi
# e2e.sh saves /etc/gshadow before it adds a group: openSUSE has none
if [ ! -e /etc/gshadow ]; then
    sed -i 's|&& cp -p /etc/gshadow "\$GSHADOW_BACKUP" \|\||\&\& { [ ! -e /etc/gshadow ] \|\| cp -p /etc/gshadow "$GSHADOW_BACKUP"; } \|\||' /root/e2e.sh
    grep -q '\[ ! -e /etc/gshadow \]' /root/e2e.sh
fi
# the core dump check gives SIGQUIT back its default action, ignored in a background job, with
# env --default-signal: coreutils 8.31 and later; EL 8 has 8.30
if ! env --default-signal=QUIT true 2>/dev/null; then
    sed -i 's|env --default-signal=QUIT|python3 -c "import os, signal, sys; signal.signal(signal.SIGQUIT, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])"|' /root/e2e.sh
    grep -q 'signal.SIGQUIT, signal.SIG_DFL' /root/e2e.sh
fi

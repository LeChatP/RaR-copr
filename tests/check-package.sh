#!/bin/bash
# Checks the dosr package and its scriptlets in the virtual machine, as root (see the
# Vagrantfile): a new installation, a reinstallation (the scriptlets of an upgrade), one through
# a task without CAP_LINUX_IMMUTABLE (as t_root runs dnf), a removal and an installation over the
# policy that it left. Each check prints PASS or FAIL; the script fails if one check fails. It
# leaves dosr installed, for e2e.sh.
set -u

ROOT_FILE=/etc/security/rootasrole.json
POLICY_DIR=/etc/security/rootasrole.d
POLICY=$POLICY_DIR/default.json
VERSION=$(dnf repoquery -q --repo rootasrole-local --qf '%{version}\n' dosr | sort -V | tail -n 1)
# the user who runs dnf through sudo: vagrant, for the provisioner
ADMIN=${SUDO_USER:-vagrant}
LOG=/tmp/check-package.log
FAILED=0

check() {
    local name=$1
    shift
    if "$@"; then
        echo "PASS: $name"
    else
        echo "FAIL: $name"
        FAILED=1
    fi
}

has_immutable_flag() {
    lsattr -d "$1" 2>/dev/null | awk '{print $1}' | grep -q i
}

mode_owner() {
    [ "$(stat -c '%a %U:%G' "$1")" = "$2" ]
}

# dnf, with the output of the scriptlets in $LOG
run_dnf() {
    dnf -y "$@" >"$LOG" 2>&1
}

# an error of a scriptlet, or a message of %post other than the name of the administrator; the
# report of chsr upgrade is not one
no_scriptlet_error() {
    ! grep -E 'RootAsRole: |[Ee]rror|failed' "$LOG" | grep -v 'is now the administrator'
}

# a machine without RootAsRole
purge() {
    if rpm -q dosr >/dev/null 2>&1; then
        dnf -y remove dosr >/dev/null 2>&1
    fi
    chattr -i "$ROOT_FILE" "$POLICY_DIR" "$POLICY_DIR"/* 2>/dev/null
    rm -rf "$ROOT_FILE" "$POLICY_DIR"
}

dosr_has_its_capabilities() {
    [ "$(getcap /usr/bin/dosr)" = "/usr/bin/dosr =p" ] && [ -z "$(getcap /usr/bin/chsr)" ]
}

policy_is_created() {
    mode_owner "$ROOT_FILE" "600 root:root" &&
        mode_owner "$POLICY_DIR" "755 root:root" &&
        mode_owner "$POLICY" "600 root:root" &&
        grep -q "\"version\": \"$VERSION\"" "$ROOT_FILE" &&
        grep -q "\"version\": \"$VERSION\"" "$POLICY"
}

policy_is_immutable() {
    grep -q '"immutable": true' "$ROOT_FILE" &&
        has_immutable_flag "$ROOT_FILE" &&
        has_immutable_flag "$POLICY_DIR" &&
        has_immutable_flag "$POLICY" &&
        grep -q CAP_LINUX_IMMUTABLE "$POLICY"
}

installer_is_the_administrator() {
    ! grep -q ROOTADMINISTRATOR "$POLICY" &&
        python3 -c '
import json, sys
policy = json.load(open(sys.argv[1]))
actors = [a.get("name") for r in policy["roles"] if r["name"] == "r_root" for a in r["actors"]]
sys.exit(0 if sys.argv[2] in actors else 1)' "$POLICY" "$ADMIN"
}

package_verifies() {
    rpm -V dosr
}

files_of_the_policy_belong_to_dosr() {
    rpm -qf "$ROOT_FILE" "$POLICY_DIR" "$POLICY" | grep -v -q '^dosr-' && return 1
    return 0
}

man_pages_are_installed() {
    man -w dosr >/dev/null && man -w chsr >/dev/null &&
        man -L fr -w dosr | grep -q /fr/ && man -L fr -w chsr | grep -q /fr/
}

dosr_runs() {
    runuser -u "$ADMIN" -- dosr --version | grep -q "$VERSION"
}

policy_is_unchanged() {
    [ "$(sha256sum "$ROOT_FILE" "$POLICY")" = "$1" ]
}

flags_are_removed() {
    ! has_immutable_flag "$ROOT_FILE" && ! has_immutable_flag "$POLICY_DIR" && ! has_immutable_flag "$POLICY"
}

policy_is_kept() {
    [ -f "$ROOT_FILE" ] && [ -f "$POLICY" ] && [ ! -e /usr/bin/dosr ]
}

purge

check "dosr installs" run_dnf install dosr
check "the installation prints no error" no_scriptlet_error
check "dosr has every capability in its permitted set, chsr none" dosr_has_its_capabilities
check "the policy is created, readable by root only, at the version of the package" policy_is_created
check "the policy is immutable" policy_is_immutable
check "the user who installs dosr is the administrator" installer_is_the_administrator
check "the files of the policy belong to dosr" files_of_the_policy_belong_to_dosr
check "rpm -V finds nothing" package_verifies
check "the man pages of dosr and chsr are installed, in English and French" man_pages_are_installed
check "dosr runs" dosr_runs

sums=$(sha256sum "$ROOT_FILE" "$POLICY")
check "dosr reinstalls (the scriptlets of an upgrade, chsr upgrade included)" run_dnf reinstall dosr
check "the reinstallation prints no error" no_scriptlet_error
check "the policy is unchanged by the reinstallation" policy_is_unchanged "$sums"
check "the policy is still immutable" policy_is_immutable

# as dnf runs under t_root, which has every capability but CAP_LINUX_IMMUTABLE
check "dosr reinstalls without CAP_LINUX_IMMUTABLE" capsh --drop=cap_linux_immutable -- -c "dnf -y reinstall dosr >$LOG 2>&1"
check "the reinstallation without CAP_LINUX_IMMUTABLE prints no error" no_scriptlet_error
check "the policy is unchanged by the reinstallation without CAP_LINUX_IMMUTABLE" policy_is_unchanged "$sums"
check "the policy is still immutable after it" policy_is_immutable

check "dosr is removed" run_dnf remove dosr
check "the removal prints no error" no_scriptlet_error
check "the policy is kept" policy_is_kept
check "the immutable flags are removed" flags_are_removed

check "dosr installs over the policy that it left" run_dnf install dosr
check "this installation prints no error" no_scriptlet_error
check "the policy that was left is kept" policy_is_unchanged "$sums"
check "the policy is immutable again" policy_is_immutable

exit "$FAILED"

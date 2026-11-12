#!/usr/bin/env bash
# Host classification tests, using synthetic /etc/os-release files. No package
# manager, no sudo, no network.
#
# SC1091: the sourced libraries are resolved through a variable.
# shellcheck disable=SC1091
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/rbr-detect.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

export OS_RELEASE_FILE="$TMP/os-release"

# SC1091: the sourced libraries are resolved through a variable.
# SC1091: the sourced libraries are resolved through a variable.
# shellcheck disable=SC1091
source "$ROOT/lib/common.sh"
# shellcheck source=../lib/detect.sh
source "$ROOT/lib/detect.sh"

failures=0
t_fail() {
    printf 'FAIL  %s\n' "$*" >&2
    failures=$((failures + 1))
}
t_ok() {
    printf 'PASS  %s\n' "$*"
}

expect() {
    local desc=$1
    shift
    if "$@"; then t_ok "$desc"; else t_fail "$desc"; fi
}

# check <expected-tier> <description> <os-release body...>
check() {
    local expected=$1 desc=$2
    shift 2
    printf '%s\n' "$@" >"$OS_RELEASE_FILE"
    detect_host_info
    classify_host
    if [[ $HOST_TIER == "$expected" ]]; then
        t_ok "$desc -> $HOST_TIER ($HOST_TIER_REASON)"
    else
        t_fail "$desc -> $HOST_TIER, expected $expected ($HOST_TIER_REASON)"
    fi
}

check verified "Arch" \
    'ID=arch' 'PRETTY_NAME="Arch Linux"'

check verified "Debian 13" \
    'ID=debian' 'VERSION_ID="13"' 'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"'

check plausible "Debian 12" \
    'ID=debian' 'VERSION_ID="12"' 'PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"'

check too_old "Debian 11" \
    'ID=debian' 'VERSION_ID="11"' 'PRETTY_NAME="Debian GNU/Linux 11 (bullseye)"'

check expected "Debian sid" \
    'ID=debian' 'PRETTY_NAME="Debian GNU/Linux trixie/sid"'

check expected "Ubuntu 24.04" \
    'ID=ubuntu' 'VERSION_ID="24.04"' 'PRETTY_NAME="Ubuntu 24.04 LTS"'

check plausible "Ubuntu 22.04" \
    'ID=ubuntu' 'VERSION_ID="22.04"' 'PRETTY_NAME="Ubuntu 22.04 LTS"'

check too_old "Ubuntu 20.04" \
    'ID=ubuntu' 'VERSION_ID="20.04"' 'PRETTY_NAME="Ubuntu 20.04 LTS"'

check verified "Fedora 43" \
    'ID=fedora' 'VERSION_ID=43' 'PRETTY_NAME="Fedora Linux 43"'

check expected "Fedora 44" \
    'ID=fedora' 'VERSION_ID=44' 'PRETTY_NAME="Fedora Linux 44"'

check plausible "Fedora 42" \
    'ID=fedora' 'VERSION_ID=42' 'PRETTY_NAME="Fedora Linux 42"'

check too_old "Fedora 41" \
    'ID=fedora' 'VERSION_ID=41' 'PRETTY_NAME="Fedora Linux 41"'

check expected "Zorin 18 (Ubuntu noble base)" \
    'ID=zorin' 'ID_LIKE="ubuntu debian"' 'VERSION_ID="18"' \
    'UBUNTU_CODENAME=noble' 'PRETTY_NAME="Zorin OS 18.1"'

check plausible "Pop!_OS 22.04" \
    'ID=pop' 'ID_LIKE="ubuntu debian"' 'VERSION_ID="22.04"' \
    'UBUNTU_CODENAME=jammy' 'PRETTY_NAME="Pop!_OS 22.04 LTS"'

check expected "Manjaro" \
    'ID=manjaro' 'ID_LIKE=arch' 'PRETTY_NAME="Manjaro Linux"'

check plausible "Nobara (Fedora derivative)" \
    'ID=nobara' 'ID_LIKE="fedora"' 'VERSION_ID=42' 'PRETTY_NAME="Nobara 42"'

check plausible "unknown distribution" \
    'ID=somethingelse' 'PRETTY_NAME="Something Else"'

# rpm-ostree systems are flagged separately; native installs are discouraged.
printf 'ID=fedora\nVERSION_ID=43\nPRETTY_NAME="Fedora Silverblue 43"\n' >"$OS_RELEASE_FILE"
detect_host_info
HOST_IMMUTABLE=1
classify_host
expect "rpm-ostree -> plausible ($HOST_TIER_REASON)" test "$HOST_TIER" = plausible

# A missing os-release must not crash detection.
OS_RELEASE_FILE="$TMP/does-not-exist" detect_host_info
expect "missing os-release handled" test -z "$HOST_ID"

if ((failures > 0)); then
    printf '\n%d detection check(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\nAll detection checks passed.\n'

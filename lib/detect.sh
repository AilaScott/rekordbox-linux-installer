#!/usr/bin/env bash
# shellcheck shell=bash
# Host detection: which backend to use, and how far outside upstream's tested
# matrix the host is.

[[ -n ${_RBR_DETECT_SH:-} ]] && return 0
_RBR_DETECT_SH=1

# Reads /etc/os-release without sourcing it. Values are unquoted.
# OS_RELEASE_FILE exists so the tests can supply synthetic hosts.
detect_host_info() {
    HOST_ID=""
    HOST_LIKE=""
    HOST_VERSION=""
    HOST_NAME=""
    HOST_UBUNTU_CODENAME=""
    HOST_IMMUTABLE=0

    local os_release=${OS_RELEASE_FILE:-/etc/os-release}
    if [[ -r $os_release ]]; then
        local key value
        while IFS='=' read -r key value; do
            value=${value%\"}
            value=${value#\"}
            case $key in
                ID) HOST_ID=${value,,} ;;
                ID_LIKE) HOST_LIKE=${value,,} ;;
                VERSION_ID) HOST_VERSION=$value ;;
                PRETTY_NAME) HOST_NAME=$value ;;
                UBUNTU_CODENAME) HOST_UBUNTU_CODENAME=${value,,} ;;
            esac
        done <"$os_release"
    fi

    HOST_NAME=${HOST_NAME:-${HOST_ID:-unknown} ${HOST_VERSION:-}}
    HOST_NAME=${HOST_NAME% }
    if command -v rpm-ostree >/dev/null 2>&1; then
        HOST_IMMUTABLE=1
    fi
}

# Package-manager detection. Derivative distributions inherit the right
# parent, which is the point of using the package manager rather than ID.
detect_backend() {
    if command -v pacman >/dev/null 2>&1; then
        echo "arch"
    elif command -v apt-get >/dev/null 2>&1; then
        echo "debian"
    elif command -v dnf >/dev/null 2>&1; then
        echo "fedora"
    elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        echo "docker"
    else
        echo "none"
    fi
}

# Cached because `docker info` talks to the daemon and is not free.
docker_available() {
    if [[ -n $DOCKER_OK ]]; then
        [[ $DOCKER_OK == 1 ]]
        return
    fi
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        DOCKER_OK=1
        return 0
    fi
    DOCKER_OK=0
    return 1
}

# classify_host sets HOST_TIER and HOST_TIER_REASON. Tiers:
#   verified  upstream tests this distribution
#   expected  upstream does not test it, but it is the same generation
#   plausible it may work; the user chooses Docker or --force
#   too_old   the source build is likely to fail late; require Docker/--force
classify_host() {
    HOST_TIER=plausible
    HOST_TIER_REASON="this distribution has not been tested by upstream"

    # Immutable Fedora derivatives expose dnf but layered installs are a poor
    # fit for a package that must survive image updates.
    if ((HOST_IMMUTABLE)); then
        HOST_TIER=plausible
        HOST_TIER_REASON="this is an rpm-ostree system; native package installs are layered and may not survive updates"
        return 0
    fi

    if [[ $HOST_ID == arch ]]; then
        HOST_TIER=verified
        HOST_TIER_REASON="Arch is upstream's primary target"
        return 0
    fi

    if [[ $HOST_ID == debian ]]; then
        if [[ -z $HOST_VERSION || $HOST_VERSION == n/a ]]; then
            HOST_TIER=expected
            HOST_TIER_REASON="Debian testing/sid: newer than the tested trixie, expected to work"
        elif version_ge "$HOST_VERSION" 13; then
            if [[ $HOST_VERSION == 13* ]]; then
                HOST_TIER=verified
                HOST_TIER_REASON="Debian trixie is tested by upstream CI"
            else
                HOST_TIER=expected
                HOST_TIER_REASON="Debian $HOST_VERSION is newer than the tested trixie, expected to work"
            fi
        elif version_ge "$HOST_VERSION" 12; then
            HOST_TIER=plausible
            HOST_TIER_REASON="Debian $HOST_VERSION is older than the tested trixie"
        else
            HOST_TIER=too_old
            HOST_TIER_REASON="Debian $HOST_VERSION is too old for the current Wine runtime"
        fi
        return 0
    fi

    if [[ $HOST_ID == ubuntu ]]; then
        if [[ -z $HOST_VERSION ]] || version_ge "$HOST_VERSION" 24.04; then
            HOST_TIER=expected
            HOST_TIER_REASON="Ubuntu is not in upstream CI, but 24.04+ is expected to work"
        elif version_ge "$HOST_VERSION" 22.04; then
            HOST_TIER=plausible
            HOST_TIER_REASON="Ubuntu $HOST_VERSION is older than the expected 24.04"
        else
            HOST_TIER=too_old
            HOST_TIER_REASON="Ubuntu $HOST_VERSION is too old for the current Wine runtime"
        fi
        return 0
    fi

    if [[ $HOST_ID == fedora ]]; then
        if [[ $HOST_VERSION == rawhide ]]; then
            HOST_TIER=expected
            HOST_TIER_REASON="Fedora rawhide is newer than the tested Fedora 43"
        elif [[ -n $HOST_VERSION ]] && version_ge "$HOST_VERSION" 43; then
            if [[ $HOST_VERSION == 43* ]]; then
                HOST_TIER=verified
                HOST_TIER_REASON="Fedora 43 is tested by upstream CI"
            else
                HOST_TIER=expected
                HOST_TIER_REASON="Fedora $HOST_VERSION is newer than the tested Fedora 43"
            fi
        elif [[ -n $HOST_VERSION ]] && version_ge "$HOST_VERSION" 42; then
            HOST_TIER=plausible
            HOST_TIER_REASON="Fedora $HOST_VERSION is older than the tested Fedora 43"
        else
            HOST_TIER=too_old
            HOST_TIER_REASON="Fedora $HOST_VERSION is too old for the current Wine runtime"
        fi
        return 0
    fi

    # Arch derivatives are rolling and version numbers are not comparable with
    # Arch's; the prebuilt package assumes a reasonably current userland.
    if [[ $HOST_LIKE == *arch* ]]; then
        HOST_TIER=expected
        HOST_TIER_REASON="Arch derivative: the prebuilt package assumes a current Arch userland"
        return 0
    fi

    # Ubuntu derivatives. UBUNTU_CODENAME is the reliable base-release signal.
    if [[ $HOST_LIKE == *ubuntu* || -n $HOST_UBUNTU_CODENAME ]]; then
        case $HOST_UBUNTU_CODENAME in
            noble | oracular | plucky | questing | resolute)
                HOST_TIER=expected
                HOST_TIER_REASON="Ubuntu derivative on a 24.04+ base, expected to work"
                ;;
            jammy)
                HOST_TIER=plausible
                HOST_TIER_REASON="Ubuntu derivative on a 22.04 base"
                ;;
            focal | bionic | xenial | trusty)
                HOST_TIER=too_old
                HOST_TIER_REASON="Ubuntu derivative on a base older than 22.04"
                ;;
            *)
                HOST_TIER=plausible
                HOST_TIER_REASON="Ubuntu derivative with an unknown base release"
                ;;
        esac
        return 0
    fi

    if [[ $HOST_LIKE == *debian* ]] || [[ $HOST_LIKE == *fedora* ]] || [[ $HOST_LIKE == *rhel* ]]; then
        HOST_TIER=plausible
        HOST_TIER_REASON="derivative of a tested distribution; version compatibility is unknown"
        return 0
    fi
}

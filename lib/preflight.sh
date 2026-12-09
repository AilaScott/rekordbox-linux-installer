#!/usr/bin/env bash
# shellcheck shell=bash
# Preflight checks. Everything here is read-only: --dry-run runs them too,
# because none of them change the machine.

[[ -n ${_RBR_PREFLIGHT_SH:-} ]] && return 0
_RBR_PREFLIGHT_SH=1

preflight_platform() {
    local arch
    arch=$(uname -m)
    if [[ $arch == x86_64 ]]; then
        pass "architecture $arch"
    else
        fail "architecture $arch; the patched Wine runtime is x86_64 only"
    fi
}

preflight_sudo() {
    if ! command -v sudo >/dev/null 2>&1; then
        fail "sudo is not installed; installing the package and writing udev rules need it"
        return 0
    fi
    if ((DRY_RUN)); then
        pass "sudo is available (not exercised in --dry-run)"
        return 0
    fi
    if ((NON_INTERACTIVE)); then
        if sudo -n true 2>/dev/null; then
            pass "sudo is usable without a prompt"
        else
            fail "sudo needs a password, but --non-interactive was given; run 'sudo -v' first"
        fi
    else
        pass "sudo is available"
    fi
}

check_cmd() {
    local cmd=$1 hint=${2:-}
    if command -v "$cmd" >/dev/null 2>&1; then
        pass "$cmd"
    else
        fail "$cmd is missing${hint:+; $hint}"
    fi
}

preflight_commands() {
    check_cmd curl "install curl with your package manager"
    case $DISTRO_BACKEND in
        arch)
            if ((FROM_SOURCE)); then
                check_cmd git
                check_cmd makepkg "install base-devel"
                check_cmd fakeroot "install base-devel"
            fi
            ;;
        debian | fedora)
            check_cmd git
            ;;
        docker)
            # preflight_docker reports a missing or unreachable docker daemon.
            check_cmd make
            check_cmd git
            ;;
    esac
    if command -v lsusb >/dev/null 2>&1; then
        pass "lsusb"
    else
        warn "lsusb not found; controller detection is skipped (install usbutils)"
    fi

    # Only needed when this run will fetch rekordbox itself: the vendor ships a
    # zip and the launcher takes the .exe inside it.
    if ((INSTALL_REKORDBOX)) && [[ -z $REKORDBOX_EXE ]]; then
        if [[ -z $REKORDBOX_VERSION ]] || [[ -z $(find_cached_installer "$REKORDBOX_VERSION") ]]; then
            check_cmd unzip "install unzip (apt: unzip, dnf: unzip, pacman: unzip)"
        fi
    fi
}

preflight_disk() {
    local required free
    case $DISTRO_BACKEND in
        arch)
            if ((FROM_SOURCE)); then required=20; else required=6; fi
            ;;
        debian | fedora) required=20 ;;
        docker) required=15 ;;
        *) required=6 ;;
    esac

    free=$(df -Pm "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')
    if [[ -z $free ]]; then
        warn "could not determine free space in $HOME"
    elif ((free < required)); then
        fail "only ${free} MB free in $HOME; this path needs about ${required} GB"
    else
        pass "${free} MB free in $HOME (about ${required} GB needed)"
    fi
}

preflight_host_tier() {
    local choice
    classify_host
    case $HOST_TIER in
        verified)
            pass "$HOST_NAME — $HOST_TIER_REASON"
            ;;
        expected)
            warn "$HOST_NAME — $HOST_TIER_REASON"
            if ((NON_INTERACTIVE)); then
                note "continuing because --non-interactive was given"
            elif ! ask_yes_no "Continue with the native install?" y; then
                note "cancelled"
                exit 0
            fi
            ;;
        plausible)
            if ((FORCE)); then
                warn "$HOST_NAME — $HOST_TIER_REASON; --force given, continuing"
                return 0
            fi
            if ((NON_INTERACTIVE)); then
                fail "$HOST_NAME is not a tested host: $HOST_TIER_REASON"
                note "Use --backend docker, or pass --force to try the native build."
                return 0
            fi
            if docker_available; then
                choice=$(ask_menu "This host is outside upstream's tested matrix: $HOST_TIER_REASON. How do you want to proceed?" \
                    "Use the Docker fallback (recommended)" \
                    "Try the native build anyway" \
                    "Cancel")
                case $choice in
                    1)
                        DISTRO_BACKEND=docker
                        pass "using the Docker backend"
                        ;;
                    2)
                        FORCE=1
                        warn "continuing natively because you chose to"
                        ;;
                    *)
                        note "cancelled"
                        exit 0
                        ;;
                esac
            else
                choice=$(ask_menu "This host is outside upstream's tested matrix: $HOST_TIER_REASON. Docker is not available." \
                    "Try the native build anyway" \
                    "Cancel")
                if [[ $choice == 1 ]]; then
                    FORCE=1
                    warn "continuing natively because you chose to"
                else
                    note "cancelled"
                    exit 0
                fi
            fi
            ;;
        too_old)
            if ((FORCE)); then
                warn "$HOST_NAME — $HOST_TIER_REASON; --force given, continuing"
                return 0
            fi
            if ((NON_INTERACTIVE)) || ! docker_available; then
                fail "$HOST_NAME is too old or unsupported: $HOST_TIER_REASON"
                note "The native build is likely to fail late. Use --backend docker, or pass --force to try anyway."
                return 0
            fi
            choice=$(ask_menu "$HOST_NAME is outside upstream's tested matrix: $HOST_TIER_REASON." \
                "Use the Docker fallback (recommended)" \
                "Try the native build anyway" \
                "Cancel")
            case $choice in
                1)
                    DISTRO_BACKEND=docker
                    pass "using the Docker backend"
                    ;;
                2)
                    FORCE=1
                    warn "continuing natively because you chose to"
                    ;;
                *)
                    note "cancelled"
                    exit 0
                    ;;
            esac
            ;;
        *)
            fail "could not classify this host"
            ;;
    esac
}

preflight_controller() {
    resolve_controller_vid_pid
    if [[ -z $CONTROLLER_VID_PID ]]; then
        if find_covering_rule 2b73 >/dev/null 2>&1; then
            pass "Pioneer/AlphaTheta controllers use the package's vendor-wide rule"
        else
            note "no controller VID:PID configured (fine if you are installing without one)"
        fi
        return 0
    fi
    if ! command -v lsusb >/dev/null 2>&1; then
        warn "cannot confirm $CONTROLLER_VID_PID without lsusb"
        return 0
    fi
    if lsusb 2>/dev/null | grep -qi "$CONTROLLER_VID_PID"; then
        pass "controller $CONTROLLER_VID_PID is connected"
    else
        warn "controller $CONTROLLER_VID_PID is not connected; plug it in after installation"
    fi
}

preflight_audio() {
    if ! command -v pw-cli >/dev/null 2>&1; then
        warn "pw-cli not found; PipeWire is not required (Wine uses ALSA), but coexistence is untested"
        return 0
    fi
    if pw-cli info 0 >/dev/null 2>&1; then
        pass "PipeWire is running"
    else
        warn "PipeWire does not appear to be running; Wine still uses its ALSA driver, but audio coexistence is untested"
    fi
}

preflight_kernel() {
    if [[ -e /dev/ntsync ]]; then
        pass "/dev/ntsync is present"
    else
        warn "/dev/ntsync is absent; Wine is much slower without it"
        note "Try: sudo modprobe ntsync (needs Linux 6.14+; Debian 13 ships 6.12)"
    fi

    if grep -q '^snd_seq_dummy ' /proc/modules 2>/dev/null; then
        warn "snd_seq_dummy is loaded; its MIDI loopback can shadow the controller"
        note "Fix now: sudo modprobe -r snd_seq_dummy   (or reboot)"
    else
        pass "snd_seq_dummy is not loaded"
    fi

    if [[ ! -d "/lib/modules/$(uname -r)" ]]; then
        warn "the running kernel's modules are missing; the controller may get no MIDI port"
        note "Reboot before using the controller."
    fi

    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet rtkit-daemon 2>/dev/null; then
            pass "rtkit-daemon is running"
        else
            warn "rtkit-daemon is not running; real-time audio priority is unavailable"
            note "Not fatal at the shipped 512-sample buffer. Install rtkit if you can."
        fi
    fi
}

preflight_usb() {
    if ! command -v lsblk >/dev/null 2>&1; then
        warn "lsblk not found; cannot inspect removable drives"
        return 0
    fi
    local bad parts name unreadable=""
    bad=$(lsblk_table \
        | awk -F'\t' '($3 == "usb" || $4 == "1") && $2 != "" && $2 != "vfat" {print $1 " (" $2 ")"}')
    if [[ -n $bad ]]; then
        warn "removable drive(s) not formatted FAT32: $bad"
        note "rekordbox only accepts FAT32 for USB export; back up and reformat with explicit consent."
    else
        pass "no non-FAT32 removable drive detected (a stick may be inserted later)"
    fi

    # Wine's mountmgr opens the block device to read the FAT boot sector.
    # udisks gives the seat user the mounted filesystem, not the device node,
    # so a stick can browse fine and still be invisible to rekordbox.
    parts=$(usb_vfat_partitions)
    [[ -n $parts ]] || return 0
    while IFS= read -r name; do
        [[ -n $name ]] || continue
        [[ -r /dev/$name ]] || unreadable="${unreadable:+$unreadable }/dev/$name"
    done <<<"$parts"
    if [[ -z $unreadable ]]; then
        pass "attached FAT32 stick(s) are readable by $USER"
        return 0
    fi
    warn "FAT32 stick(s) not readable by $USER: $unreadable"
    note "Wine then reports the volume as NTFS with serial 0000-0000, and"
    note "rekordbox marks the stick as an inaccessible device (upstream issue #6)."
    note "This install adds a scoped udev rule for it (opt out with --no-usb-access)."
    note "For the current session only:"
    note "  sudo setfacl -m \"u:$USER:r--\" ${unreadable%% *}"
}

preflight_docker() {
    if ! command -v docker >/dev/null 2>&1; then
        fail "docker is required for the Docker fallback"
        return 0
    fi
    if docker info >/dev/null 2>&1; then
        pass "docker daemon is reachable without sudo"
    else
        fail "docker is installed but this user cannot reach the daemon"
        note "Add yourself to the docker group and log in again: sudo usermod -aG docker \$USER"
    fi

    if [[ -e /dev/snd && -r /dev/snd ]]; then
        pass "/dev/snd is present and readable"
    else
        fail "/dev/snd is missing or unreadable; the container needs raw ALSA"
    fi

    if [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} ]]; then
        pass "a graphical session is available"
    else
        warn "DISPLAY and WAYLAND_DISPLAY are both unset; lewinfox's run.sh uses X11/XWayland"
    fi

    if [[ -d /dev/dri ]]; then
        pass "/dev/dri is present"
    else
        warn "/dev/dri is missing; the container will have no GPU acceleration"
    fi
}

preflight_all() {
    reset_fail_count
    hdr "Preflight"

    preflight_platform
    preflight_sudo
    preflight_host_tier
    preflight_commands
    preflight_disk
    preflight_controller
    preflight_audio
    preflight_kernel
    preflight_usb
    if [[ $DISTRO_BACKEND == docker ]]; then
        preflight_docker
    fi

    hdr "Preflight result"
    if ((FAIL_COUNT == 0)); then
        pass "all required checks passed"
    else
        fail "$FAIL_COUNT required check(s) failed"
    fi
    ((FAIL_COUNT == 0))
}

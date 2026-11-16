#!/usr/bin/env bash
# shellcheck shell=bash
# Docker fallback: lewinfox's Ubuntu 24.04 image.
#
# `make install` in that repository is an interactive six-step orchestrator
# that also writes a desktop entry pointing at its checkout. We want the image
# and the wrapper, not a second installer, so this backend runs `make container`
# and handles the host files itself.

[[ -n ${_RBR_BACKEND_DOCKER_SH:-} ]] && return 0
_RBR_BACKEND_DOCKER_SH=1

DOCKER_SRC="$SUPPORT_DIR/upstream/rekordbox-linux"

is_docker_installed() {
    command -v docker >/dev/null 2>&1 \
        && docker image inspect rekordbox-wine >/dev/null 2>&1
}

docker_host_setup() {
    hdr "Docker host integration"

    install_root_file /etc/modules-load.d/rekordbox-wine.conf "ntsync"
    if [[ -e /dev/ntsync ]]; then
        pass "/dev/ntsync already present"
    else
        if ! sudo_run modprobe ntsync; then
            warn "could not load ntsync; Wine will be slower but still work"
        fi
    fi

    install_root_file /etc/modprobe.d/rekordbox-wine.conf "blacklist snd_seq_dummy"
    if grep -q '^snd_seq_dummy ' /proc/modules 2>/dev/null; then
        if ! sudo_run modprobe -r snd_seq_dummy; then
            warn "snd_seq_dummy is busy; it will be gone after the next reboot"
        fi
    else
        pass "snd_seq_dummy is not loaded"
    fi

    install_pioneer_vendor_rule
}

run_docker_backend() {
    hdr "Docker backend"
    ensure_dir "$SUPPORT_DIR/upstream"
    clone_repo "$LEWINFOX_REPO" "$DOCKER_SRC" "$DOCKER_REF"
    REF_USED=master

    if ((DRY_RUN)); then
        printf '%s+%s cd %q\n' "$C_DIM" "$C_RESET" "$DOCKER_SRC"
        run_long "Building the Docker image" "dry run" -- make container
        docker_host_setup
        return 0
    fi

    # Plain progress prints one line per layer instead of a single cursor
    # animation, which is unreadable through a log file or a non-tty pipe.
    BUILDKIT_PROGRESS=plain
    export BUILDKIT_PROGRESS
    (
        cd "$DOCKER_SRC" || exit 1
        run_long "Building the Docker image" \
            "compiles patched Wine inside the image: 15-30 minutes, mostly silent" \
            -- make container
    )

    docker_host_setup
}

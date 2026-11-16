#!/usr/bin/env bash
# shellcheck shell=bash
# Fedora backend: build MrNorm's .rpm from the pinned release tag.

[[ -n ${_RBR_BACKEND_FEDORA_SH:-} ]] && return 0
_RBR_BACKEND_FEDORA_SH=1

is_fedora_installed() {
    rpm -q rekordbox-wine >/dev/null 2>&1
}

fedora_install_build_deps() {
    local spec=$1
    note "Installing build dependencies (the Wine build is large)."
    sudo_run dnf install -y rpm-build rpmdevtools gcc gcc-c++ make

    if ((DRY_RUN)); then
        printf '%s+%s sudo dnf builddep -y %q\n' "$C_DIM" "$C_RESET" "$spec"
        return 0
    fi

    if sudo_run dnf builddep -y "$spec"; then
        return 0
    fi

    warn "dnf builddep failed; trying to install the builddep plugin"
    sudo_run dnf install -y 'dnf-command(builddep)' || sudo_run dnf install -y dnf5-plugins || true
    if ! sudo_run dnf builddep -y "$spec"; then
        die "could not install the RPM build dependencies from $spec"
    fi
}

run_fedora_backend() {
    hdr "Fedora backend"
    local ref src dist rpm
    ref=$(resolve_mrnorm_ref)
    REF_USED=$ref
    src="$WORK_DIR/upstream/rekordbox-wine"
    dist="$WORK_DIR/dist/fedora"

    note "Upstream ref: $ref"
    clone_repo "$MRNORM_REPO" "$src" "$ref"
    fedora_install_build_deps "$src/packaging/rekordbox-wine.spec"

    if ((DRY_RUN)); then
        printf '%s+%s cd %q\n' "$C_DIM" "$C_RESET" "$src"
        run_long "Building the rekordbox-wine .rpm" "dry run" \
            -- ./packaging/build-rpm.sh "$dist"
        printf '%s+%s sudo dnf install -y %q/rekordbox-wine-*.rpm\n' \
            "$C_DIM" "$C_RESET" "$dist"
        return 0
    fi

    (
        cd "$src" || exit 1
        run_long "Building the rekordbox-wine .rpm" \
            "compiles the pinned Wine and patches: 20-60 minutes, mostly silent" \
            -- ./packaging/build-rpm.sh "$dist"
    )

    rpm=$(find "$dist" -maxdepth 1 -name 'rekordbox-wine-*.rpm' -print -quit 2>/dev/null || true)
    [[ -n $rpm ]] || die "the RPM build finished but no rekordbox-wine-*.rpm was found in $dist"
    sudo_run dnf install -y "$rpm"
}

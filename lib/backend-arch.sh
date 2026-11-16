#!/usr/bin/env bash
# shellcheck shell=bash
# Arch backend: upstream's prebuilt, SHA256-verified release by default.
# Compiling Wine takes 20-60 minutes, so it is opt-in via --from-source.

[[ -n ${_RBR_BACKEND_ARCH_SH:-} ]] && return 0
_RBR_BACKEND_ARCH_SH=1

is_arch_installed() {
    pacman -Qq rekordbox-wine-git >/dev/null 2>&1 \
        || pacman -Qq rekordbox-wine >/dev/null 2>&1
}

run_arch_backend() {
    hdr "Arch backend"

    if ((FROM_SOURCE)); then
        run_arch_from_source
    else
        run_arch_prebuilt
    fi
}

run_arch_prebuilt() {
    local script="$WORK_DIR/upstream/install.sh"
    REF_USED=master

    note "Using upstream's release installer: it verifies the package against"
    note "the release's SHA256SUMS before running sudo pacman -U."
    ensure_dir "$WORK_DIR/upstream"
    run curl -fsSL "$MRNORM_INSTALL_URL" -o "$script"
    run_long "Installing rekordbox-wine (prebuilt)" \
        "downloads the release package, verifies its SHA256SUMS, then pacman -U: 1-3 minutes" \
        -- bash "$script"
}

run_arch_from_source() {
    local ref src
    ref=$(resolve_mrnorm_ref)
    REF_USED=$ref
    src="$WORK_DIR/upstream/rekordbox-wine"

    note "Upstream ref: $ref"
    clone_repo "$MRNORM_REPO" "$src" "$ref"

    if ((DRY_RUN)); then
        printf '%s+%s cd %q\n' "$C_DIM" "$C_RESET" "$src/packaging"
        run_long "Compiling rekordbox-wine from source" "dry run" \
            -- makepkg -si --noconfirm
        return 0
    fi
    (
        cd "$src/packaging" || exit 1
        run_long "Compiling rekordbox-wine from source" \
            "compiles the pinned Wine and patches: 20-60 minutes, mostly silent" \
            -- makepkg -si --noconfirm
    )
}

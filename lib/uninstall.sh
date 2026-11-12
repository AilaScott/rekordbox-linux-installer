#!/usr/bin/env bash
# shellcheck shell=bash
# Uninstall removes what this installer created. It deliberately leaves the
# distribution package and the rekordbox prefix alone.

[[ -n ${_RBR_UNINSTALL_SH:-} ]] && return 0
_RBR_UNINSTALL_SH=1

remove_managed_file() {
    local path=$1
    [[ -e $path ]] || return 0
    if is_managed_file "$path"; then
        run rm -f "$path"
        pass "removed $path"
    else
        warn "$path was not created by this installer; leaving it"
    fi
}

uninstall_main() {
    hdr "Uninstall"
    local backend file prefix="${XDG_DATA_HOME:-$HOME/.local/share}/rekordbox-wine/prefix"

    backend=$(read_state backend)
    backend=${backend:-$DISTRO_BACKEND}

    info "This removes the wrapper, the desktop entries, the support files under"
    info "$SUPPORT_DIR, and any udev rule this installer created."
    info "It does NOT remove the rekordbox-wine package or your rekordbox library."

    if ! ((NON_INTERACTIVE)); then
        if ! ask_yes_no "Continue?" n; then
            note "cancelled"
            return 0
        fi
    fi

    remove_managed_file "$WRAPPER"
    remove_managed_file "$APPS_DIR/rekordbox.desktop"
    remove_managed_file "$APPS_DIR/rekordbox-wine.desktop"

    if [[ -r "$SUPPORT_DIR/state/created-files" ]]; then
        while IFS= read -r file; do
            [[ -n $file ]] || continue
            if [[ -e $file ]] && grep -qF "$MANAGED_MARKER" "$file" 2>/dev/null; then
                sudo_run rm -f "$file"
                pass "removed $file"
            fi
        done <"$SUPPORT_DIR/state/created-files"
        if command -v udevadm >/dev/null 2>&1; then
            sudo_run udevadm control --reload-rules
        fi
    fi

    if [[ -d $SUPPORT_DIR ]]; then
        run rm -rf "$SUPPORT_DIR"
        pass "removed $SUPPORT_DIR"
    fi

    if command -v update-desktop-database >/dev/null 2>&1 && [[ -d $APPS_DIR ]]; then
        update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    fi

    hdr "What remains"
    case $backend in
        arch)
            info "Package:  sudo pacman -Rns rekordbox-wine-git"
            ;;
        debian)
            info "Package:  sudo apt-get remove rekordbox-wine"
            ;;
        fedora)
            info "Package:  sudo dnf remove rekordbox-wine"
            ;;
        docker)
            info "Image:    docker image rm rekordbox-wine"
            ;;
        *)
            info "Package:  remove rekordbox-wine with your package manager"
            ;;
    esac
    info "Library:  $prefix"
    note "The Wine prefix holds your rekordbox library and was left untouched."
    note "Delete that directory yourself if you want the disk space back."
    print_caveats
}

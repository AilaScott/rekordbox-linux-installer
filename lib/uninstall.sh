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

# Icons are PNGs, so the marker-based loop cannot claim them: remove exactly
# the paths recorded at install time, and prune the directories we created.
remove_icon_files() {
    local file removed=0 size
    [[ -r "$SUPPORT_DIR/state/created-files" ]] || return 0
    while IFS= read -r file; do
        [[ $file == "$ICON_ROOT/"* ]] || continue
        [[ -e $file ]] || continue
        run rm -f "$file"
        pass "removed $file"
        removed=1
    done <"$SUPPORT_DIR/state/created-files"
    ((removed)) || return 0
    ((DRY_RUN)) && return 0
    for size in "${ICON_SIZES[@]}"; do
        rmdir "$ICON_ROOT/${size}x${size}/apps" "$ICON_ROOT/${size}x${size}" 2>/dev/null || true
    done
    refresh_icon_cache
}

uninstall_main() {
    hdr "Uninstall"
    local backend file shortcut prefix="${XDG_DATA_HOME:-$HOME/.local/share}/rekordbox-wine/prefix"

    backend=$(read_state backend)
    backend=${backend:-$DISTRO_BACKEND}

    info "This removes the wrapper, the desktop entries and shortcut, the icon,"
    info "the support files under $SUPPORT_DIR, and any udev rule this installer"
    info "created. It does NOT remove the rekordbox-wine package or your library."

    if ! ((NON_INTERACTIVE)); then
        if ! ask_yes_no "Continue?" n; then
            note "cancelled"
            return 0
        fi
    fi

    remove_managed_file "$WRAPPER"
    remove_managed_file "$APPS_DIR/rekordbox.desktop"
    remove_managed_file "$APPS_DIR/rekordbox-wine.desktop"
    remove_icon_files

    # The recorded path survives an xdg-user-dirs change; the lookup is only a
    # fallback for state written by an older version.
    shortcut=$(read_state desktop_shortcut)
    if [[ -z $shortcut ]] && shortcut=$(desktop_shortcut_dir); then
        shortcut="$shortcut/rekordbox.desktop"
    fi
    [[ -n $shortcut ]] && remove_managed_file "$shortcut"

    if [[ -r "$SUPPORT_DIR/state/created-files" ]]; then
        local reload_udev=0
        while IFS= read -r file; do
            [[ -n $file ]] || continue
            if [[ -e $file ]] && grep -qF "$MANAGED_MARKER" "$file" 2>/dev/null; then
                sudo_run rm -f "$file"
                pass "removed $file"
                [[ $file == /etc/udev/rules.d/* ]] && reload_udev=1
            fi
        done <"$SUPPORT_DIR/state/created-files"
        # Reloading is only meaningful, and only worth a sudo prompt, when a
        # rule was actually removed. State that lists only icons must not ask.
        if ((reload_udev)) && command -v udevadm >/dev/null 2>&1; then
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

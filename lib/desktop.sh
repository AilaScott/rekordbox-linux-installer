#!/usr/bin/env bash
# shellcheck shell=bash
# User-facing integration: the support tree, the wrapper, and the desktop entry.
#
# The wrapper is what preserves the isolation guarantee for the menu: it execs
# either /usr/bin/rekordbox-wine (which runs the package's own Wine) or
# lewinfox's run.sh. It never looks for `wine` in PATH.

[[ -n ${_RBR_DESKTOP_SH:-} ]] && return 0
_RBR_DESKTOP_SH=1

MANAGED_MARKER='Managed by rekordbox-linux-installer'
DESKTOP_MARKER='X-Rekordbox-Linux-Installer=true'

# Sizes shipped in assets/icons, rendered from the app's own 256 px mark
# composited onto the vendor's background colour (#1B1A1F). Committed as PNGs
# so installing never needs ImageMagick.
ICON_SIZES=(16 22 24 32 48 64 128 256)

is_managed_file() {
    [[ -f $1 ]] || return 1
    grep -qF "$MANAGED_MARKER" "$1" || grep -qF "$DESKTOP_MARKER" "$1"
}

desktop_exec_value() {
    [[ -r $1 ]] || return 1
    sed -n 's/^Exec=//p' "$1" | head -1
}

desktop_icon_value() {
    [[ -r $1 ]] || return 1
    sed -n 's/^Icon=//p' "$1" | head -1
}

# Where the shipped icons live. The support tree carries a copy, so --repair
# works after the checkout is deleted; tests point this at a fixture.
icon_source_dir() {
    printf '%s\n' "${RBR_ICON_SOURCE_DIR:-$SCRIPT_DIR/assets/icons}"
}

icon_source_available() {
    local src
    src=$(icon_source_dir)
    [[ -d $src ]] || return 1
    local f
    for f in "$src"/rekordbox-*.png; do
        [[ -f $f ]] && return 0
    done
    return 1
}

# True once the menu entry can name an icon that actually exists.
icon_installed() {
    local size
    for size in "${ICON_SIZES[@]}"; do
        [[ -f "$ICON_ROOT/${size}x${size}/apps/$ICON_NAME.png" ]] && return 0
    done
    return 1
}

install_icon() {
    hdr "Application icon"
    local src size file dest count=0
    src=$(icon_source_dir)

    if ! icon_source_available; then
        warn "no icon assets in $src; the menu entry will fall back to a generic icon"
        return 0
    fi

    for size in "${ICON_SIZES[@]}"; do
        file="$src/rekordbox-$size.png"
        [[ -f $file ]] || continue
        dest="$ICON_ROOT/${size}x${size}/apps/$ICON_NAME.png"
        if ((DRY_RUN)); then
            printf '%s+%s install %s -> %s\n' "$C_DIM" "$C_RESET" "$file" "$dest"
        else
            ensure_dir "$(dirname "$dest")"
            run cp -f "$file" "$dest"
            record_created_file "$dest"
        fi
        count=$((count + 1))
    done

    if ((count == 0)); then
        warn "icon assets in $src are unusable; the menu entry will use a generic icon"
        return 0
    fi
    refresh_icon_cache
    pass "installed $count icon size(s) as '$ICON_NAME' under $ICON_ROOT"
}

# Only refresh a cache that exists: gtk-update-icon-cache refuses a directory
# without index.theme, and an absent cache is not an error on any desktop.
refresh_icon_cache() {
    ((DRY_RUN)) && return 0
    [[ -f "$ICON_ROOT/index.theme" ]] || return 0
    command -v gtk-update-icon-cache >/dev/null 2>&1 || return 0
    gtk-update-icon-cache -f -t "$ICON_ROOT" >/dev/null 2>&1 || true
}

# The .desktop body, shared by the menu entry and the desktop shortcut so the
# two cannot drift. With no icon installed the Icon= line is removed rather
# than left dangling at a name that resolves to nothing.
desktop_entry_content() {
    local content
    content=$(<"$TEMPLATE_DIR/rekordbox.desktop.in")
    content=${content//__EXEC__/$WRAPPER}
    if icon_installed; then
        content=${content//__ICON__/$ICON_NAME}
    else
        content=${content//$'\n'Icon=__ICON__/}
    fi
    printf '%s\n' "$content"
}

# The user's desktop directory, or failure when this session has none.
# xdg-user-dir prints $HOME when no desktop directory is configured, which
# must not be mistaken for one: writing rekordbox.desktop into $HOME is clutter.
desktop_shortcut_dir() {
    local dir=""
    if [[ -n ${RBR_DESKTOP_DIR:-} ]]; then
        printf '%s\n' "$RBR_DESKTOP_DIR"
        return 0
    fi
    if command -v xdg-user-dir >/dev/null 2>&1; then
        dir=$(xdg-user-dir DESKTOP 2>/dev/null || true)
    fi
    dir=${dir:-$HOME/Desktop}
    [[ -n $dir && $dir != "$HOME" ]] || return 1
    printf '%s\n' "$dir"
}

install_desktop_shortcut() {
    hdr "Desktop shortcut"
    local dir entry content
    if ! dir=$(desktop_shortcut_dir); then
        note "this session has no Desktop directory; skipping the shortcut"
        return 0
    fi
    # A real run must not invent ~/Desktop; a test override may.
    if [[ ! -d $dir && -z ${RBR_DESKTOP_DIR:-} ]]; then
        note "$dir does not exist; skipping the shortcut"
        return 0
    fi
    entry="$dir/rekordbox.desktop"

    if ((DRY_RUN)); then
        [[ -d $dir ]] || printf '%s+%s mkdir -p %q\n' "$C_DIM" "$C_RESET" "$dir"
        printf '%s+%s write %s (Exec=%s)\n' "$C_DIM" "$C_RESET" "$entry" "$WRAPPER"
        printf '%s+%s chmod 755 %s\n' "$C_DIM" "$C_RESET" "$entry"
        if command -v gio >/dev/null 2>&1; then
            printf '%s+%s gio set %s metadata::trusted true\n' "$C_DIM" "$C_RESET" "$entry"
        fi
        return 0
    fi

    [[ -d $dir ]] || ensure_dir "$dir"

    if [[ -e $entry ]] && ! is_managed_file "$entry"; then
        local backup
        backup="$entry.bak.$(timestamp)"
        cp -a "$entry" "$backup"
        warn "existing $entry backed up to $backup"
    fi

    content=$(desktop_entry_content)
    printf '%s\n' "$content" >"$entry"
    # Most desktops will not launch a .desktop file that is not executable.
    chmod 755 "$entry"
    pass "installed $entry -> $WRAPPER"

    # GNOME needs this metadata flag; everywhere else it is harmless. Best
    # effort only: the user can still right-click -> Allow Launching.
    if command -v gio >/dev/null 2>&1; then
        gio set "$entry" metadata::trusted true >/dev/null 2>&1 || true
    fi
    write_state desktop_shortcut "$entry"
}

install_support_tree() {
    hdr "Installer support files"
    local ref=${REF_USED:-master}

    if [[ $SCRIPT_DIR == "$SUPPORT_DIR" ]]; then
        pass "already running from $SUPPORT_DIR"
    else
        ensure_dir "$SUPPORT_DIR"
        run cp -a "$SCRIPT_DIR/install.sh" "$SUPPORT_DIR/install.sh"
        run cp -a "$SCRIPT_DIR/lib" "$SUPPORT_DIR/"
        run cp -a "$SCRIPT_DIR/templates" "$SUPPORT_DIR/"
        if [[ -d $SCRIPT_DIR/assets ]]; then
            run cp -a "$SCRIPT_DIR/assets" "$SUPPORT_DIR/"
        fi
        pass "copied installer files to $SUPPORT_DIR"
    fi

    ensure_dir "$SUPPORT_DIR/bin"
    ensure_dir "$SUPPORT_DIR/state"

    fetch_pdbcheck "$ref"

    write_state version "$VERSION"
    write_state backend "$DISTRO_BACKEND"
    write_state upstream_ref "$ref"
    write_state install_date "$(date -Is)"
    # Remember where this snapshot came from so a repair run from the support
    # tree can re-exec the checkout instead of using frozen code.
    if [[ $SCRIPT_DIR != "$SUPPORT_DIR" ]]; then
        write_state source_dir "$SCRIPT_DIR"
    fi
    # A run that skips the backend (--install-rekordbox on an installed host)
    # has no checkout to inspect; keep the commit recorded by the real install
    # instead of blanking it.
    local commit
    case $DISTRO_BACKEND in
        docker) commit=$(current_commit "$SUPPORT_DIR/upstream/rekordbox-linux") ;;
        *) commit=$(current_commit "$WORK_DIR/upstream/rekordbox-wine") ;;
    esac
    [[ -n $commit ]] && write_state commit "$commit"
    return 0
}

fetch_pdbcheck() {
    local ref=$1 dest="$SUPPORT_DIR/bin/pdbcheck.py"
    if ((DRY_RUN)); then
        printf '%s+%s curl %s/bin/pdbcheck.py -> %s\n' \
            "$C_DIM" "$C_RESET" "https://raw.githubusercontent.com/MrNorm/rekordbox-wine/$ref" "$dest"
        return 0
    fi
    if [[ $ref == "<latest-release-tag>" ]]; then
        ref=master
    fi
    if curl -fsSL "https://raw.githubusercontent.com/MrNorm/rekordbox-wine/$ref/bin/pdbcheck.py" \
        -o "$dest" 2>/dev/null; then
        chmod 755 "$dest"
        pass "pdbcheck.py available at $dest"
    else
        warn "could not download pdbcheck.py; USB export validation will use the packaged copy if present"
        rm -f "$dest"
    fi
}

install_wrapper() {
    hdr "Launcher wrapper"
    local runner content tmp
    if [[ $DISTRO_BACKEND == docker ]]; then
        runner="$SUPPORT_DIR/upstream/rekordbox-linux/run.sh"
    else
        runner=/usr/bin/rekordbox-wine
    fi

    if ((DRY_RUN)); then
        printf '%s+%s write wrapper %q -> %q\n' "$C_DIM" "$C_RESET" "$WRAPPER" "$runner"
        return 0
    fi

    ensure_dir "$BIN_DIR"
    if [[ -e $WRAPPER ]] && ! is_managed_file "$WRAPPER"; then
        local backup
        backup="$WRAPPER.bak.$(timestamp)"
        cp -a "$WRAPPER" "$backup"
        warn "existing $WRAPPER backed up to $backup"
    fi

    content=$(<"$TEMPLATE_DIR/rekordbox.wrapper.in")
    content=${content//__RUNNER__/$runner}
    content=${content//__SUPPORT_DIR__/$SUPPORT_DIR}

    tmp=$(mktemp "$BIN_DIR/.rekordbox-wrapper.XXXXXX")
    printf '%s\n' "$content" >"$tmp"
    chmod 755 "$tmp"
    mv -f "$tmp" "$WRAPPER"
    pass "installed $WRAPPER -> $runner"

    case ":${PATH:-}:" in
        *":$BIN_DIR:"*) ;;
        *) warn "$BIN_DIR is not on PATH; use $WRAPPER or add it to PATH" ;;
    esac
}

install_desktop_entry() {
    hdr "Application menu"
    local entry="$APPS_DIR/rekordbox.desktop"
    local hidden="$APPS_DIR/rekordbox-wine.desktop"
    local exec_value content icon_note=""

    icon_note=", Icon=$ICON_NAME"
    if ((DRY_RUN)) && ! icon_installed && ! icon_source_available; then
        icon_note=""
    fi

    if ((DRY_RUN)); then
        printf '%s+%s write %s (Exec=%s%s)\n' "$C_DIM" "$C_RESET" "$entry" "$WRAPPER" "$icon_note"
        printf '%s+%s write %s (Hidden=true)\n' "$C_DIM" "$C_RESET" "$hidden"
        return 0
    fi

    ensure_dir "$APPS_DIR"

    if [[ -f $entry ]]; then
        exec_value=$(desktop_exec_value "$entry" || true)
        if grep -qF "$DESKTOP_MARKER" "$entry" || [[ $exec_value == "$WRAPPER" ]]; then
            : # managed by us, or already points at the wrapper
        elif [[ $exec_value == *wine* || $exec_value == *run.sh* ]]; then
            local backup
            backup="$entry.bak.$(timestamp)"
            cp -a "$entry" "$backup"
            warn "replaced $entry (it launched Wine or a checkout directly); backup at $backup"
        else
            pass "existing user-managed $entry left untouched"
            install_hidden_entry "$hidden"
            return 0
        fi
    fi

    content=$(desktop_entry_content)
    printf '%s\n' "$content" >"$entry"
    chmod 644 "$entry"
    pass "installed $entry -> $WRAPPER"

    install_hidden_entry "$hidden"

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    fi
}

# Upstream installs a system-wide "rekordbox (Wine)" entry. Shadow it at the
# user level so the menu shows one rekordbox, and that one goes through the
# wrapper. Never hide a user's own customised entry.
install_hidden_entry() {
    local hidden=$1 content
    if [[ -f $hidden ]] && ! grep -qF "$DESKTOP_MARKER" "$hidden" && ! grep -qx 'Hidden=true' "$hidden"; then
        warn "user-managed $hidden left untouched; the menu may show two rekordbox entries"
        return 0
    fi
    content=$(<"$TEMPLATE_DIR/rekordbox-wine.hidden.desktop.in")
    printf '%s\n' "$content" >"$hidden"
    chmod 644 "$hidden"
    pass "hid upstream's duplicate entry via $hidden"
}

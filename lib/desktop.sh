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

is_managed_file() {
    [[ -f $1 ]] || return 1
    grep -qF "$MANAGED_MARKER" "$1" || grep -qF "$DESKTOP_MARKER" "$1"
}

desktop_exec_value() {
    [[ -r $1 ]] || return 1
    sed -n 's/^Exec=//p' "$1" | head -1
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
        pass "copied installer files to $SUPPORT_DIR"
    fi

    ensure_dir "$SUPPORT_DIR/bin"
    ensure_dir "$SUPPORT_DIR/state"

    fetch_pdbcheck "$ref"

    write_state version "$VERSION"
    write_state backend "$DISTRO_BACKEND"
    write_state upstream_ref "$ref"
    write_state install_date "$(date -Is)"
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
    local exec_value content

    if ((DRY_RUN)); then
        printf '%s+%s write %s (Exec=%s)\n' "$C_DIM" "$C_RESET" "$entry" "$WRAPPER"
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

    content=$(<"$TEMPLATE_DIR/rekordbox.desktop.in")
    content=${content//__EXEC__/$WRAPPER}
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

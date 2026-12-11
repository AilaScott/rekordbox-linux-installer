#!/usr/bin/env bash
# shellcheck shell=bash
# Post-install verification. Read-only: --repair exists for fixing things.

[[ -n ${_RBR_VERIFY_SH:-} ]] && return 0
_RBR_VERIFY_SH=1

package_version() {
    local backend=$1
    case $backend in
        arch)
            if pacman -Q rekordbox-wine-git >/dev/null 2>&1; then
                pacman -Q rekordbox-wine-git 2>/dev/null | awk '{print $2}'
            elif pacman -Q rekordbox-wine >/dev/null 2>&1; then
                pacman -Q rekordbox-wine 2>/dev/null | awk '{print $2}'
            fi
            ;;
        debian)
            dpkg-query -W -f='${Version}' rekordbox-wine 2>/dev/null || true
            ;;
        fedora)
            rpm -q --qf '%{VERSION}-%{RELEASE}' rekordbox-wine 2>/dev/null || true
            ;;
        docker)
            docker image inspect -f '{{.Id}}' rekordbox-wine 2>/dev/null | cut -c1-12 || true
            ;;
    esac
}

verify_package() {
    local backend=$1 version
    case $backend in
        arch)
            if is_arch_installed; then
                version=$(package_version arch)
                pass "rekordbox-wine package installed${version:+ ($version)}"
            else
                fail "rekordbox-wine is not installed by pacman"
            fi
            ;;
        debian)
            if is_debian_installed; then
                version=$(package_version debian)
                pass "rekordbox-wine package installed${version:+ ($version)}"
            else
                fail "rekordbox-wine is not installed by dpkg"
            fi
            ;;
        fedora)
            if is_fedora_installed; then
                version=$(package_version fedora)
                pass "rekordbox-wine package installed${version:+ ($version)}"
            else
                fail "rekordbox-wine is not installed by rpm"
            fi
            ;;
        docker)
            if is_docker_installed; then
                version=$(package_version docker)
                pass "Docker image rekordbox-wine present${version:+ ($version)}"
            else
                fail "Docker image rekordbox-wine is missing"
            fi
            ;;
    esac

    if [[ $backend == docker ]]; then
        if ((DRY_RUN)); then
            printf '%s+%s docker run --rm --entrypoint /usr/share/rekordbox-wine/bin/rbw-runtime-check rekordbox-wine\n' \
                "$C_DIM" "$C_RESET"
        elif docker run --rm --entrypoint /usr/share/rekordbox-wine/bin/rbw-runtime-check \
            rekordbox-wine >/dev/null 2>&1; then
            pass "the container's Wine runtime still resolves its system libraries"
        else
            fail "the container's Wine runtime cannot resolve its system libraries"
            note "Rebuild the image: install.sh --backend docker --reinstall"
        fi
    elif [[ -x /usr/share/rekordbox-wine/bin/rbw-runtime-check ]]; then
        if /usr/share/rekordbox-wine/bin/rbw-runtime-check; then
            pass "the bundled Wine runtime still resolves its system libraries"
        else
            fail "the bundled Wine runtime cannot resolve its system libraries"
            note "Reinstall the rekordbox-wine package."
        fi
    else
        warn "rbw-runtime-check is missing; cannot confirm the Wine runtime's libraries"
    fi
}

verify_launcher() {
    local backend=$1 exe
    if [[ ! -x $WRAPPER ]]; then
        fail "wrapper missing or not executable: $WRAPPER"
    else
        pass "wrapper present: $WRAPPER"
    fi

    exe=$(rekordbox_exe_path)
    if [[ -z $exe ]]; then
        warn "rekordbox itself is not installed in the prefix yet"
        note "Next step: $SUPPORT_DIR/install.sh --install-rekordbox"
        return 0
    fi

    if ((DRY_RUN)); then
        if [[ $backend == docker ]]; then
            printf '%s+%s %q --check\n' "$C_DIM" "$C_RESET" "$SUPPORT_DIR/upstream/rekordbox-linux/run.sh"
        else
            printf '%s+%s /usr/bin/rekordbox-wine --check\n' "$C_DIM" "$C_RESET"
        fi
        return 0
    fi

    if [[ $backend == docker ]]; then
        if "$SUPPORT_DIR/upstream/rekordbox-linux/run.sh" --check; then
            pass "the container health check passed"
        else
            fail "run.sh --check reported problems (see above)"
        fi
    else
        if /usr/bin/rekordbox-wine --check; then
            pass "rekordbox-wine --check passed"
        else
            fail "rekordbox-wine --check reported problems (see above)"
        fi
    fi
}

# rekordbox itself, not the package: is the installed build one upstream has
# actually measured? And if not, what is the shortest path back to one?
verify_rekordbox_version() {
    local installed status newest
    installed=$(installed_rekordbox_version)
    [[ -n $installed ]] || return 0

    newest=$(newest_measured_version)
    status=$(rekordbox_measurement_status "$installed")
    case $status in
        measured)
            pass "rekordbox $installed is a measured upstream version"
            ;;
        unmeasured)
            warn "rekordbox $installed has NOT been measured upstream"
            note "Measured: $(measured_rekordbox_summary)"
            note "An unmeasured build on this Wine stack produced"
            note "\"unexpected application error\" at startup (7.2.19)."
            ;;
        *)
            warn "cannot compare rekordbox $installed with upstream's measured list"
            note "The list is normally shipped by the rekordbox-wine package."
            ;;
    esac

    if [[ -n $newest && $installed != "$newest" ]]; then
        note "Newest measured build is $newest. To switch to it:"
        note "  mv \"$(dirname "$(rekordbox_exe_path)")\" \"$(dirname "$(rekordbox_exe_path)")-old\""
        note "  $SUPPORT_DIR/install.sh --install-rekordbox --rekordbox-version $newest"
    fi
}

verify_controller() {
    local existing node acl
    if [[ -n $CONTROLLER_VID_PID ]]; then
        if existing=$(find_covering_rule "${CONTROLLER_VID_PID%%:*}" "${CONTROLLER_VID_PID##*:}"); then
            pass "$CONTROLLER_VID_PID is covered by $existing"
        else
            warn "no udev rule covers $CONTROLLER_VID_PID yet"
        fi
    elif existing=$(find_covering_rule 2b73); then
        pass "Pioneer/AlphaTheta controllers are covered by $existing"
    else
        warn "no Pioneer/AlphaTheta udev rule found"
        note "Controllers may still work if the distribution grants hidraw access another way."
    fi

    node=$(compgen -G '/dev/hidraw*' | head -1 || true)
    if [[ -z $node ]]; then
        note "no /dev/hidraw* device present; connect the controller to test it"
        return 0
    fi

    pass "HID node present: $node"
    if command -v getfacl >/dev/null 2>&1; then
        acl=$(getfacl -p "$node" 2>/dev/null | grep -E "^user:${USER}:|^group:audio" | head -1 || true)
        if [[ -n $acl ]]; then
            pass "HID access: $acl"
        else
            note "no ACL for $USER on $node"
            note "WineUSB usually reaches the controller through usbfs, so this is not fatal."
            note "If the controller is not detected, replug it, or run:"
            note "  sudo udevadm trigger --subsystem-match=hidraw"
        fi
    fi
}

verify_desktop() {
    local entry="$APPS_DIR/rekordbox.desktop" hidden="$APPS_DIR/rekordbox-wine.desktop" exec_value
    if [[ ! -f $entry ]]; then
        fail "desktop entry missing: $entry"
        return 0
    fi
    exec_value=$(desktop_exec_value "$entry" || true)
    if [[ $exec_value == "$WRAPPER" ]]; then
        pass "desktop entry launches the wrapper"
    else
        fail "desktop entry launches '${exec_value:-nothing}', not the wrapper"
    fi
    if [[ -f $hidden ]] && grep -qx 'Hidden=true' "$hidden"; then
        pass "upstream's duplicate menu entry is hidden"
    else
        warn "upstream's duplicate menu entry is not hidden; the menu may show two rekordbox entries"
    fi
}

# The icon and the shortcut are integration, not runtime: warn, never fail.
verify_icon() {
    local entry="$APPS_DIR/rekordbox.desktop" value found="" f
    [[ -f $entry ]] || return 0
    value=$(desktop_icon_value "$entry" || true)
    if [[ -z $value ]]; then
        warn "desktop entry has no Icon= line; the menu shows a generic icon"
        note "Re-run: $SUPPORT_DIR/install.sh --repair"
        return 0
    fi
    if [[ $value == /* ]]; then
        if [[ -r $value ]]; then
            pass "desktop icon: $value"
        else
            warn "desktop entry names an icon that does not exist: $value"
            note "Re-run: $SUPPORT_DIR/install.sh --repair"
        fi
        return 0
    fi
    for f in "$ICON_ROOT"/*/apps/"$value".*; do
        [[ -f $f ]] && { found=$f; break; }
    done
    if [[ -n $found ]]; then
        pass "desktop icon '$value' resolves to $found"
    else
        warn "icon '$value' is not installed under $ICON_ROOT; the menu shows a generic icon"
        note "Re-run: $SUPPORT_DIR/install.sh --repair"
    fi
}

verify_desktop_shortcut() {
    local shortcut
    shortcut=$(read_state desktop_shortcut)
    [[ -n $shortcut ]] || return 0
    if [[ ! -f $shortcut ]]; then
        warn "desktop shortcut is gone: $shortcut"
        note "Re-run: $SUPPORT_DIR/install.sh --repair"
    elif [[ ! -x $shortcut ]]; then
        warn "desktop shortcut is not executable, so many desktops will not launch it: $shortcut"
        note "chmod 755 \"$shortcut\""
    else
        pass "desktop shortcut: $shortcut"
    fi
}

# Wine opens the block device to read the FAT boot sector; udisks grants the
# seat user the mounted filesystem, not the node. Warn, never fail: a stick the
# user cannot read may simply not be in use right now.
verify_usb_access() {
    local parts name unreadable="" total=0
    parts=$(usb_vfat_partitions)
    if [[ -z $parts ]]; then
        note "no FAT32 stick attached; skipping the volume-access check"
        return 0
    fi
    while IFS= read -r name; do
        [[ -n $name ]] || continue
        total=$((total + 1))
        [[ -r /dev/$name ]] || unreadable="${unreadable:+$unreadable }/dev/$name"
    done <<<"$parts"
    if [[ -z $unreadable ]]; then
        pass "Wine can read the FAT32 stick's boot sector ($total partition(s))"
        return 0
    fi
    warn "Wine cannot read ${unreadable}, so rekordbox will show the stick as inaccessible"
    note "Fix now:  sudo setfacl -m \"u:$USER:r--\" ${unreadable%% *}"
    if find_usb_access_rule >/dev/null 2>&1; then
        note "The rule is installed; replug the stick so udev applies it."
    else
        note "Persist it: $SUPPORT_DIR/install.sh --repair   (adds the scoped udev rule)"
    fi
}

# pdbcheck.py flags the export as a problem when its hardcoded demo-track probes
# are absent, which every real library is (upstream issue #7). Structural
# failure is the header/table check: a FAIL line or a table out of range.
pdbcheck_structurally_sound() {
    local out=$1
    [[ $out == *"VERDICT:"* ]] || return 1
    ! grep -qE 'FAIL:|OUT OF RANGE' <<<"$out"
}

verify_usb_export() {
    local base pdb="" checker="" out
    for base in "/run/media/$USER" "/media/$USER" /mnt; do
        [[ -d $base ]] || continue
        pdb=$(find "$base" -maxdepth 5 -path '*/PIONEER/rekordbox/export.pdb' -print -quit 2>/dev/null || true)
        [[ -n $pdb ]] && break
    done
    if [[ -z $pdb ]]; then
        note "no exported USB stick mounted; skipping export.pdb validation"
        return 0
    fi

    if [[ -x /usr/share/rekordbox-wine/bin/pdbcheck.py ]]; then
        checker=/usr/share/rekordbox-wine/bin/pdbcheck.py
    elif [[ -x "$SUPPORT_DIR/bin/pdbcheck.py" ]]; then
        checker="$SUPPORT_DIR/bin/pdbcheck.py"
    fi

    if [[ -z $checker ]]; then
        warn "export.pdb found at $pdb, but pdbcheck.py is not available"
        return 0
    fi

    if ((DRY_RUN)); then
        printf '%s+%s python3 %q %q\n' "$C_DIM" "$C_RESET" "$checker" "$pdb"
        return 0
    fi

    out=$(python3 "$checker" "$pdb" 2>&1 || true)
    printf '%s\n' "$out"
    if [[ $out != *"VERDICT:"* ]]; then
        fail "pdbcheck did not produce a verdict: $pdb"
    elif ! pdbcheck_structurally_sound "$out"; then
        fail "export.pdb failed structural validation: $pdb"
    else
        pass "export.pdb header and tables are structurally sound: $pdb"
        if [[ $out != *"VERDICT: structurally sound"* ]]; then
            note "pdbcheck's demo-track probes are absent; that is expected for a real"
            note "library (upstream issue #7). Structural validation only; it does not"
            note "promise playback on every deck."
        fi
    fi
}

print_caveats() {
    hdr "Known limitations"
    note "Controller: upstream measures on a DDJ-400. The FLX4 (2b73:0045) has"
    note "passed a full performance pass on Zorin OS 18.2 with rekordbox 7.2.18,"
    note "with no per-device rule. Other hardware is untested."
    note "USB export: an XDJ-AZ on firmware 1.30 loaded and played a stick exported"
    note "from rekordbox 7.2.18 on Linux, with no track failures. One deck and one"
    note "firmware; other hardware is untested. pdbcheck.py validates structure only."
    note "USB media: rekordbox accepts FAT32 only. exFAT is rejected as badly formatted."
    note "Version: rekordbox 7.2.19 is unmeasured and produced \"unexpected application"
    note "error\" at startup on this Wine stack. Install a measured build (7.2.18) instead."
    note "Updates: if rekordbox offers to update itself, decline. It installs a newer"
    note "build that crashes here, and the launcher would start that instead of 7.2.18."
}

verify_main() {
    reset_fail_count
    hdr "Verification"
    if ((DRY_RUN)); then
        note "Would verify: package, bundled Wine runtime, launcher, controller"
        note "HID access, FAT32 stick access, desktop entry, and export.pdb if a"
        note "stick is mounted."
        print_caveats
        return 0
    fi
    local backend=$DISTRO_BACKEND
    [[ -n $backend ]] || backend=$(read_state backend)
    backend=${backend:-arch}

    info "Host:     ${HOST_NAME:-unknown}"
    info "Backend:  $backend"
    info "Upstream: $(read_state upstream_ref) $(read_state commit)"

    verify_package "$backend"
    verify_launcher "$backend"
    verify_rekordbox_version
    verify_controller
    verify_usb_access
    verify_desktop
    verify_icon
    verify_desktop_shortcut
    verify_usb_export

    hdr "Summary"
    if ((FAIL_COUNT == 0)); then
        pass "all required checks passed"
    else
        fail "$FAIL_COUNT required check(s) failed"
    fi
    if [[ -n ${LOG_FILE:-} ]]; then
        info "Full log: $LOG_FILE"
    fi
    print_caveats
    ((FAIL_COUNT == 0))
}

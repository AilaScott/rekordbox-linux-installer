#!/usr/bin/env bash
# rekordbox-linux-installer — detect the host and orchestrate an isolated
# rekordbox install. It never runs `wine` from PATH: the native path uses the
# package's own launcher, the Docker path uses lewinfox's run.sh, and the
# desktop entry always points at the wrapper this installer generates.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
TEMPLATE_DIR="$SCRIPT_DIR/templates"
export SCRIPT_DIR TEMPLATE_DIR

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/detect.sh
source "$SCRIPT_DIR/lib/detect.sh"
# shellcheck source=lib/udev.sh
source "$SCRIPT_DIR/lib/udev.sh"
# shellcheck source=lib/preflight.sh
source "$SCRIPT_DIR/lib/preflight.sh"
# shellcheck source=lib/rekordbox-version.sh
source "$SCRIPT_DIR/lib/rekordbox-version.sh"
# shellcheck source=lib/backend-arch.sh
source "$SCRIPT_DIR/lib/backend-arch.sh"
# shellcheck source=lib/backend-debian.sh
source "$SCRIPT_DIR/lib/backend-debian.sh"
# shellcheck source=lib/backend-fedora.sh
source "$SCRIPT_DIR/lib/backend-fedora.sh"
# shellcheck source=lib/backend-docker.sh
source "$SCRIPT_DIR/lib/backend-docker.sh"
# shellcheck source=lib/desktop.sh
source "$SCRIPT_DIR/lib/desktop.sh"
# shellcheck source=lib/verify.sh
source "$SCRIPT_DIR/lib/verify.sh"
# shellcheck source=lib/uninstall.sh
source "$SCRIPT_DIR/lib/uninstall.sh"

usage() {
    cat <<EOF
$PROGRAM $VERSION

Usage: install.sh [options]

Detects the host (pacman, apt-get, dnf, or Docker) and installs rekordbox on
an isolated, patched Wine. System Wine is never used or modified.

Options:
  --controller-vid-pid VID:PID  Add a hidraw rule for this controller.
                                Example: --controller-vid-pid 2b73:0045
                                Default: prompt if a terminal is available.
  --no-usb-access               Skip the udev rule that lets Wine read the FAT32
                                boot sector on USB sticks. Without it rekordbox
                                marks an exported stick inaccessible.
  --backend NAME                Force arch, debian, fedora, or docker.
  --non-interactive             Never prompt. Fail if user input is needed.
  --dry-run                     Print every command, create nothing.
  --preflight                   Run checks and print the verdict, then exit.
  --verify                      Verify an existing installation; no changes.
  --repair                      Rewrite the wrapper, menu entry, and udev rule.
  --reinstall                   Install again even if already present.
  --from-source                 Arch only: compile via makepkg instead of the
                                prebuilt release (20-60 minutes).
  --upstream-ref REF            Pin Debian/Fedora builds to a tag or commit.
                                Default: the latest GitHub release tag.
  --docker-ref REF              lewinfox checkout ref (default: master).
  --install-rekordbox           Install rekordbox itself. Uses the newest version
                                upstream has measured (7.2.18), not the newest
                                published. The vendor removes old builds from its
                                archive, so you may need to supply the file.
  --rekordbox-version X.Y.Z     Install exactly this rekordbox version. A local
                                installer is used when one is present; otherwise
                                the vendor's rolling ver. 7 FAQ archive is tried.
                                It keeps at most the previous release.
                                Implies --install-rekordbox.
  --rekordbox-exe PATH          Install this exact installer (.exe or .zip).
                                Skips the download and the version choice. A zip
                                with a pinned SHA256 is identified by its hash,
                                so its filename does not have to match.
                                Implies --install-rekordbox.
  --allow-unmeasured            Install a rekordbox release upstream has not
                                measured. Without a version, falls back to the
                                newest build the vendor lists when the measured
                                one is no longer downloadable. Without this flag
                                an unmeasured build is refused. --force does NOT
                                imply this.
  --uninstall                   Remove the wrapper, menu entries, desktop
                                shortcut, icon, support files, and any
                                installer-created udev rules.
  --force                       Proceed on an untested host or too-old distro.
  -h, --help                    Show this help.

Examples:
  ./install.sh --dry-run
  ./install.sh --preflight
  ./install.sh --controller-vid-pid 2b73:0045
  ./install.sh --backend docker
  ./install.sh --verify
  ./install.sh --uninstall
  ./install.sh --install-rekordbox --rekordbox-version 7.2.18

Caveats:
  * Upstream's controller measurements used a DDJ-400. The FLX4 (2b73:0045) has
    since passed a full performance pass on Zorin OS 18.2 with rekordbox 7.2.18:
    detection, PC MASTER OUT, jog wheels, LEDs, pads, FX, and hot cues, with no
    per-device rule. Other hardware is untested.
  * USB export: an XDJ-AZ on firmware 1.30 loaded and played a FAT32 stick
    exported from rekordbox 7.2.18 on Linux, with no track failures. It had never
    been touched by Windows. One deck, one firmware; other hardware is untested.
    pdbcheck.py validates the database structure, not playback.
  * rekordbox accepts FAT32 USB sticks only; exFAT is rejected.
  * rekordbox: upstream has measured 7.2.18, and this installer installs that
    build. rekordbox 7.2.19 is NOT measured and produced "unexpected application
    error" at startup on this Wine stack. Unmeasured releases are refused unless
    --allow-unmeasured is given. The vendor archive keeps at most one previous
    build and can drop a measured build entirely; if it does, supply the file
    with --rekordbox-exe.
    Archive: https://rekordbox.com/en/support/faq/v7/#faq-q700017
  * Updates: decline rekordbox's own update prompt. It installs a newer build,
    the launcher starts the highest version it finds, and that build crashes on
    this Wine stack. Stay on 7.2.18.
EOF
}

parse_args() {
    while (($#)); do
        case $1 in
            --controller-vid-pid)
                (($# >= 2)) || usage_error "--controller-vid-pid needs a value (VID:PID)"
                CONTROLLER_VID_PID=$2
                shift 2
                ;;
            --controller-vid-pid=*)
                CONTROLLER_VID_PID=${1#*=}
                shift
                ;;
            --backend)
                (($# >= 2)) || usage_error "--backend needs a value"
                DISTRO_BACKEND=$2
                shift 2
                ;;
            --backend=*)
                DISTRO_BACKEND=${1#*=}
                shift
                ;;
            --upstream-ref)
                (($# >= 2)) || usage_error "--upstream-ref needs a value"
                UPSTREAM_REF=$2
                shift 2
                ;;
            --upstream-ref=*)
                UPSTREAM_REF=${1#*=}
                shift
                ;;
            --docker-ref)
                (($# >= 2)) || usage_error "--docker-ref needs a value"
                DOCKER_REF=$2
                shift 2
                ;;
            --docker-ref=*)
                DOCKER_REF=${1#*=}
                shift
                ;;
            --rekordbox-version)
                (($# >= 2)) || usage_error "--rekordbox-version needs a value (e.g. 7.2.18)"
                REKORDBOX_VERSION=$2
                REKORDBOX_EXPLICIT=1
                shift 2
                ;;
            --rekordbox-version=*)
                REKORDBOX_VERSION=${1#*=}
                REKORDBOX_EXPLICIT=1
                shift
                ;;
            --rekordbox-exe)
                (($# >= 2)) || usage_error "--rekordbox-exe needs a path"
                REKORDBOX_EXE=$2
                REKORDBOX_EXPLICIT=1
                shift 2
                ;;
            --rekordbox-exe=*)
                REKORDBOX_EXE=${1#*=}
                REKORDBOX_EXPLICIT=1
                shift
                ;;
            --allow-unmeasured) ALLOW_UNMEASURED=1; shift ;;
            --no-usb-access) NO_USB_ACCESS=1; shift ;;
            --non-interactive | -y) NON_INTERACTIVE=1; shift ;;
            --dry-run) DRY_RUN=1; shift ;;
            --force) FORCE=1; shift ;;
            --from-source) FROM_SOURCE=1; shift ;;
            --verify) VERIFY_ONLY=1; shift ;;
            --repair) REPAIR_ONLY=1; shift ;;
            --reinstall) REINSTALL=1; shift ;;
            --preflight) PREFLIGHT_ONLY=1; shift ;;
            --uninstall) UNINSTALL=1; shift ;;
            --install-rekordbox) INSTALL_REKORDBOX=1; REKORDBOX_EXPLICIT=1; shift ;;
            -h | --help) SHOW_HELP=1; shift ;;
            *) usage_error "unknown option: $1" ;;
        esac
    done

    if [[ -n $DISTRO_BACKEND ]]; then
        case $DISTRO_BACKEND in
            arch | debian | fedora | docker) ;;
            *) usage_error "--backend must be arch, debian, fedora, or docker" ;;
        esac
    fi
    if [[ -n $CONTROLLER_VID_PID ]] && ! valid_vid_pid "$CONTROLLER_VID_PID"; then
        usage_error "--controller-vid-pid must look like 2b73:0045"
    fi
    if [[ -n $UPSTREAM_REF && ! $UPSTREAM_REF =~ ^[A-Za-z0-9._/-]+$ ]]; then
        usage_error "--upstream-ref contains unsupported characters"
    fi
    if [[ -n $DOCKER_REF && ! $DOCKER_REF =~ ^[A-Za-z0-9._/-]+$ ]]; then
        usage_error "--docker-ref contains unsupported characters"
    fi
    if [[ -n $REKORDBOX_VERSION && ! $REKORDBOX_VERSION =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
        usage_error "--rekordbox-version must look like 7.2.18"
    fi
    if [[ -n $REKORDBOX_VERSION && -n $REKORDBOX_EXE ]]; then
        usage_error "--rekordbox-version and --rekordbox-exe cannot be combined"
    fi
    if ((VERIFY_ONLY && REINSTALL)); then
        usage_error "--verify and --reinstall cannot be combined"
    fi
    if ((UNINSTALL && (VERIFY_ONLY || REINSTALL || REPAIR_ONLY || PREFLIGHT_ONLY || INSTALL_REKORDBOX))); then
        usage_error "--uninstall cannot be combined with install, verify, repair, or preflight modes"
    fi
    if [[ -n $REKORDBOX_VERSION || -n $REKORDBOX_EXE ]]; then
        INSTALL_REKORDBOX=1
    fi
}

refuse_root() {
    if ((EUID == 0)); then
        die "do not run this installer as root. Only package installation and udev writes use sudo."
    fi
}

setup_logging() {
    ((DRY_RUN)) && return 0
    local dir size=0
    dir="$WORK_DIR"
    mkdir -p "$dir" || {
        printf 'warning: cannot create %s; logging to the terminal only\n' "$dir" >&2
        return 0
    }
    LOG_FILE="$dir/install.log"
    if [[ -f $LOG_FILE ]]; then
        size=$(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
    fi
    if ((size > 5242880)); then
        mv -f "$LOG_FILE" "$LOG_FILE.1"
    fi
    printf '\n=== %s %s ===\n' "$(date -Is)" "$PROGRAM" >>"$LOG_FILE"
    exec > >(tee -a "$LOG_FILE") 2>&1
}

init_tmp() {
    ((DRY_RUN)) && return 0
    TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/rekordbox-installer.XXXXXX")
}

cleanup() {
    stop_heartbeat
    if [[ -n ${TMP_DIR:-} && -d $TMP_DIR ]]; then
        rm -rf "$TMP_DIR"
    fi
}

no_backend() {
    hdr "No supported backend"
    info "This host has no pacman, apt-get, dnf, or working Docker."
    info ""
    info "Supported paths:"
    info "  Arch              pacman + curl"
    info "  Debian/Ubuntu     apt-get + git + build tools"
    info "  Fedora            dnf + git + build tools"
    info "  Any host + Docker docker + make + git"
    die "install one of those, or use --backend to override the detection"
}

# Prints the measured/unmeasured verdict and returns 1 when the build must be
# refused. Kept separate because a chosen file can change the version.
rekordbox_policy_check() {
    local version=$1 status
    status=$(rekordbox_measured_status_with_fetch "$version")
    case $status in
        measured)
            info "rekordbox $version is measured upstream; installing it"
            return 0
            ;;
        unknown)
            warn "cannot read the measured-version list; proceeding with $version"
            note "Check the result afterwards: $SUPPORT_DIR/install.sh --verify"
            return 0
            ;;
        unmeasured)
            if ((ALLOW_UNMEASURED)); then
                warn "rekordbox $version has NOT been measured upstream (--allow-unmeasured)"
                note "An unmeasured release on this Wine stack produced"
                note "\"unexpected application error\" at startup."
                return 0
            fi
            hdr "rekordbox $version is not a measured version"
            note "Upstream has measured: $(measured_rekordbox_summary)"
            note "An unmeasured release on this Wine stack produced"
            note "\"unexpected application error\" at startup."
            note ""
            note "Your options:"
            note "  1. Install a measured build instead:"
            note "       $SUPPORT_DIR/install.sh --install-rekordbox --rekordbox-version $(newest_measured_version)"
            note "  2. Install a file you already have:"
            note "       $SUPPORT_DIR/install.sh --install-rekordbox --rekordbox-exe /path/to/Install_rekordbox_x64_*.zip"
            note "  3. Install $version anyway, at your own risk:"
            note "       $SUPPORT_DIR/install.sh --install-rekordbox --allow-unmeasured"
            return 1
            ;;
    esac
    return 0
}

maybe_install_rekordbox() {
    local exe runner
    local installer="" version=""
    local installed_version listed picked v tries

    exe=$(rekordbox_exe_path)
    installed_version=$(installed_rekordbox_version)
    if [[ -n $exe ]]; then
        if [[ -n $REKORDBOX_VERSION && $installed_version != "$REKORDBOX_VERSION" ]]; then
            warn "rekordbox $installed_version is installed, but --rekordbox-version asked for $REKORDBOX_VERSION"
            note "This installer does not downgrade in place. Move the old build aside:"
            note "  mv \"$(dirname "$exe")\" \"$(dirname "$exe")-old\""
            note "then rerun this installer."
        else
            pass "rekordbox is installed: $exe"
        fi
        return 0
    fi

    if ! ((INSTALL_REKORDBOX)); then
        if ((NON_INTERACTIVE)) || [[ ! -t 0 ]]; then
            note "rekordbox itself is not installed yet"
            note "Next step: $SUPPORT_DIR/install.sh --install-rekordbox"
            return 0
        fi
        if ! ask_yes_no "Install rekordbox itself now? (~660 MB) The vendor may no longer serve the measured build, and a file you already have will do." y; then
            note "skipped; run '$SUPPORT_DIR/install.sh --install-rekordbox' when ready"
            return 0
        fi
    fi

    if ! ((DRY_RUN)) && [[ -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
        warn "no graphical session; the rekordbox installer cannot run here"
        note "Run '$SUPPORT_DIR/install.sh --install-rekordbox' from your desktop session later."
        return 0
    fi

    # ------------------------------------------------------ what to install
    if [[ -n $REKORDBOX_EXE ]]; then
        if [[ ! -f $REKORDBOX_EXE ]]; then
            die "--rekordbox-exe does not exist: $REKORDBOX_EXE"
        fi
        version=$(installer_file_version "$REKORDBOX_EXE")
        if [[ -z $version ]]; then
            die "cannot identify a rekordbox version in $(basename "$REKORDBOX_EXE").
       A zip with a pinned SHA256 is identified by its hash; otherwise the filename
       must contain the version, e.g. Install_rekordbox_x64_7_2_18.zip. Renaming a
       mirror's copy to that pattern is enough."
        fi
        if [[ $REKORDBOX_EXE == *.zip ]]; then
            listed=$(rekordbox_known_sha256 "$version" || true)
            if [[ -n $listed && $(file_sha256 "$REKORDBOX_EXE") != "$listed" ]]; then
                die "that zip is not the measured rekordbox $version build.
       expected $listed
       got      $(file_sha256 "$REKORDBOX_EXE")
       Check where the file came from. If you trust it and it is only a repack,
       unpack it and pass the .exe instead: --rekordbox-exe /path/to/installer.exe"
            elif [[ -z $listed ]]; then
                warn "no pinned SHA256 for rekordbox $version; the zip cannot be verified"
            fi
            if ((DRY_RUN)); then
                printf '%s+%s unzip -o %q %q\n' "$C_DIM" "$C_RESET" "$REKORDBOX_EXE" '*.exe'
                installer="${REKORDBOX_EXE%.zip}.exe"
            else
                installer=$(unpack_rekordbox_zip "$REKORDBOX_EXE") \
                    || die "could not unpack $(basename "$REKORDBOX_EXE")"
            fi
        else
            installer=$REKORDBOX_EXE
        fi
    elif [[ -n $REKORDBOX_VERSION ]]; then
        version=$REKORDBOX_VERSION
    else
        # No version named: install the newest build upstream has measured, not
        # the newest build the vendor publishes. That distinction is the whole
        # reason this option exists: 7.2.19 was published, unmeasured, and
        # crashed with "unexpected application error" on this Wine stack.
        version=$(newest_measured_version)
        if [[ -z $version ]]; then
            # No host package yet (Docker, or a fresh Debian/Fedora host):
            # fetch upstream's list once rather than guessing.
            fetch_measured_rekordbox_versions
            version=$(newest_measured_version)
        fi
        if [[ -z $version ]]; then
            if ((DRY_RUN)); then
                note "No measured-version list is readable in this environment,"
                note "so the dry run cannot name a default build. A real run would"
                note "stop here and ask for --rekordbox-version or --rekordbox-exe."
            else
                warn "cannot read the measured-version list; no default build to pick"
                note "Name one explicitly, or pass an installer you already have:"
                note "  $SUPPORT_DIR/install.sh --install-rekordbox --rekordbox-version 7.2.18"
                note "  $SUPPORT_DIR/install.sh --install-rekordbox --rekordbox-exe /path/to/Install_rekordbox_x64_*.zip"
            fi
            return 0
        fi
        info "Upstream has measured: $(measured_rekordbox_summary)"
        info "Newest measured build:  $version"

        # The vendor removes old builds without warning. With explicit consent,
        # fall back to whatever it currently lists rather than dead-ending.
        if ((ALLOW_UNMEASURED)) && [[ -z $(rekordbox_release_url "$version") ]]; then
            listed=$(newest_listed_version)
            if [[ -n $listed && $listed != "$version" ]]; then
                warn "rekordbox $version is no longer downloadable from the vendor"
                note "using the newest build the archive lists, $listed (--allow-unmeasured)"
                version=$listed
            fi
        fi
    fi

    # ------------------------------------------------------ measured or not
    rekordbox_policy_check "$version" || return 1

    # ------------------------------------------------------ get the installer
    if [[ -z $installer ]]; then
        hdr "Getting rekordbox $version"
        if ! prepare_rekordbox_installer "$version"; then
            # With explicit consent and no named version, try the vendor's
            # current build after the dead URL has been evicted from the cache.
            if ((ALLOW_UNMEASURED)) && [[ -z $REKORDBOX_VERSION ]]; then
                listed=$(newest_listed_version)
                if [[ -n $listed && $listed != "$version" ]]; then
                    note "falling back to $listed (--allow-unmeasured)"
                    version=$listed
                    rekordbox_policy_check "$version" || return 1
                    if prepare_rekordbox_installer "$version"; then
                        installer=$REKORDBOX_INSTALLER_PATH
                    fi
                fi
            fi
        else
            installer=$REKORDBOX_INSTALLER_PATH
        fi

        if [[ -z $installer ]]; then
            rekordbox_supply_own_hint "$version"
            if ((NON_INTERACTIVE)) || [[ ! -t 0 ]]; then
                return 1
            fi
            if ! ask_yes_no "Choose the installer file now?" y; then
                return 1
            fi
            tries=0
            while ((tries < 3)); do
                picked=$(pick_installer_file) || picked=""
                if [[ -z $picked ]]; then
                    note "no file chosen"
                    return 1
                fi
                if v=$(stage_installer_file "$picked" "$version"); then
                    installer=$(stage_installer_exe "$picked") \
                        || { warn "could not unpack $(basename "$picked")"; return 1; }
                    version=$v
                    break
                fi
                tries=$((tries + 1))
                warn "that file was not usable; choose another"
            done
            if [[ -z $installer ]]; then
                return 1
            fi
            # A different file can be a different version.
            rekordbox_policy_check "$version" || return 1
        fi
        [[ -n $installer ]] || die "internal: no installer path after preparation"
    fi

    hdr "Installing rekordbox $version"
    if [[ $DISTRO_BACKEND == docker ]]; then
        runner="$SUPPORT_DIR/upstream/rekordbox-linux/run.sh"
    else
        runner=/usr/bin/rekordbox-wine
    fi

    local target="$installer" ok_install=0
    if [[ $DISTRO_BACKEND == docker ]] && ((DRY_RUN == 0)); then
        # run.sh bind-mounts the host cache at /home/dj/.cache; anything
        # outside it is invisible to the container.
        local cache
        if ! target=$(container_installer_path "$installer"); then
            cache="${XDG_CACHE_HOME:-$HOME/.cache}/rekordbox-wine"
            note "copying the installer into the container-visible cache"
            ensure_dir "$cache"
            run cp -a "$installer" "$cache/"
            target=$(container_installer_path "$cache/$(basename "$installer")") \
                || die "could not stage the installer into $cache"
        fi
        info "Container path: $target"
    fi

    info "Installer: $target"
    if run_long "Installing rekordbox $version" \
        "the installer runs for 2-10 minutes and ends with one language dialog" \
        -- "$runner" --install "$target"; then
        ok_install=1
    fi

    if ((DRY_RUN)); then
        note "would record rekordbox $version in the install state"
        return 0
    fi

    if ! ((ok_install)); then
        warn "the rekordbox download/install did not finish"
        note "Try again later: $SUPPORT_DIR/install.sh --install-rekordbox"
        return 0
    fi

    exe=$(rekordbox_exe_path)
    installed_version=$(installed_rekordbox_version)
    if [[ -z $exe ]]; then
        fail "the installer finished but no rekordbox.exe appeared in the prefix"
        note "Check the log: ${LOG_FILE:-the terminal}"
        return 0
    fi
    pass "rekordbox installed: $exe"
    write_state rekordbox_version "$installed_version"
    write_state rekordbox_measured "$(rekordbox_measurement_status "$installed_version")"
    if [[ -n $version && $installed_version != "$version" ]]; then
        warn "installed rekordbox $installed_version, expected $version"
        note "Upstream's launcher installs the newest file it finds in the prefix."
    fi
}

repair_integration() {
    hdr "Repair"
    DISTRO_BACKEND=${DISTRO_BACKEND:-$(read_state backend)}
    REF_USED=$(read_state upstream_ref)
    REF_USED=${REF_USED:-master}
    resolve_controller_vid_pid
    install_support_tree
    install_wrapper
    install_controller_rule
    install_usb_access_rule
    install_icon
    install_desktop_entry
    install_desktop_shortcut
    verify_main
}

main() {
    parse_args "$@"

    if ((SHOW_HELP)); then
        usage
        exit 0
    fi

    # Repairing from the installed snapshot would use frozen code. Prefer the
    # checkout it was copied from when that checkout is still present.
    maybe_reexec_from_source "$@"

    refuse_root
    setup_logging
    trap on_error ERR
    trap cleanup EXIT
    init_tmp

    detect_host_info

    if ((UNINSTALL)); then
        DISTRO_BACKEND=$(detect_backend)
        uninstall_main
        exit 0
    fi

    if [[ -z $DISTRO_BACKEND ]]; then
        DISTRO_BACKEND=$(detect_backend)
    fi
    if [[ $DISTRO_BACKEND == none ]]; then
        no_backend
    fi

    hdr "Host"
    info "Host:    ${HOST_NAME:-unknown}"
    info "Backend: $DISTRO_BACKEND"
    [[ -n $UPSTREAM_REF ]] && info "Upstream ref: $UPSTREAM_REF"

    if ((PREFLIGHT_ONLY)); then
        preflight_all || exit 1
        exit 0
    fi

    # Verification is read-only and must work on a host that is missing build
    # tools, so it runs before the preflight gate.
    if ((VERIFY_ONLY)); then
        verify_main
        exit $?
    fi

    preflight_all || exit 1

    if ((REPAIR_ONLY)); then
        if ! ((DRY_RUN)) && ! is_backend_installed "$DISTRO_BACKEND"; then
            die "rekordbox-wine is not installed by $DISTRO_BACKEND; nothing to repair. Run ./install.sh first."
        fi
        repair_integration
        exit $?
    fi

    if is_backend_installed "$DISTRO_BACKEND"; then
        if ((REINSTALL)); then
            note "reinstalling at your request"
        elif ((INSTALL_REKORDBOX)); then
            # Only rekordbox itself is wanted here; the package is already in
            # place, so skip the build entirely. This is also the path the
            # wrapper takes for a bare `rekordbox --install`.
            note "rekordbox-wine is already installed; skipping the package build"
            SKIP_BACKEND=1
            DISTRO_BACKEND=${DISTRO_BACKEND:-$(read_state backend)}
            REF_USED=${REF_USED:-$(read_state upstream_ref)}
            REF_USED=${REF_USED:-master}
        elif ((DRY_RUN)); then
            # A dry run exists to show the commands. Stopping at "already
            # installed" would hide every one of them.
            note "rekordbox-wine is already installed by $DISTRO_BACKEND"
            note "A real run would offer verify, repair, or reinstall here;"
            note "the dry run continues so every command is printed."
        elif ((NON_INTERACTIVE)); then
            verify_main
            exit $?
        else
            local choice
            choice=$(ask_menu "Another rekordbox-wine install is present. What now?" \
                "Verify the installation" \
                "Repair the wrapper and menu entry" \
                "Reinstall" \
                "Cancel")
            case $choice in
                1)
                    verify_main
                    exit $?
                    ;;
                2)
                    repair_integration
                    exit $?
                    ;;
                3)
                    note "reinstalling"
                    ;;
                *)
                    note "cancelled"
                    exit 0
                    ;;
            esac
        fi
    fi

    if ((SKIP_BACKEND)); then
        note "backend: skipped (rekordbox-wine is already installed)"
    else
        run_backend
    fi
    install_support_tree
    install_wrapper
    install_controller_rule
    install_usb_access_rule
    install_icon
    install_desktop_entry
    install_desktop_shortcut
    if ! maybe_install_rekordbox; then
        if ((REKORDBOX_EXPLICIT)); then
            exit 1
        fi
        warn "skipping rekordbox itself; rekordbox-wine and the launcher are installed"
    fi

    if ((DRY_RUN)); then
        hdr "Dry run complete"
        note "No files were created and no packages were installed."
        exit 0
    fi

    if verify_main; then
        hdr "Done"
        note "Launch:    $WRAPPER"
        note "Verify:    $WRAPPER --check"
        note "Repair:    $SUPPORT_DIR/install.sh --repair"
        note "Uninstall: $SUPPORT_DIR/install.sh --uninstall"
    else
        hdr "Finished with problems"
        note "Review the FAIL lines above; the full log is at ${LOG_FILE:-the terminal}."
        exit 1
    fi
}

main "$@"

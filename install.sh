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
  --install-rekordbox           Download and install rekordbox itself.
  --uninstall                   Remove the wrapper, menu entries, support
                                files, and installer-created udev rules.
  --force                       Proceed on an untested host or too-old distro.
  -h, --help                    Show this help.

Examples:
  ./install.sh --dry-run
  ./install.sh --preflight
  ./install.sh --controller-vid-pid 2b73:0045
  ./install.sh --backend docker
  ./install.sh --verify
  ./install.sh --uninstall

Caveats:
  * The FLX4 (2b73:0045) is expected to work but is NOT confirmed. Upstream's
    measurements used a DDJ-400.
  * USB export is structurally validated, never verified in a real CDJ.
  * rekordbox accepts FAT32 USB sticks only; exFAT is rejected.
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
            --non-interactive | -y) NON_INTERACTIVE=1; shift ;;
            --dry-run) DRY_RUN=1; shift ;;
            --force) FORCE=1; shift ;;
            --from-source) FROM_SOURCE=1; shift ;;
            --verify) VERIFY_ONLY=1; shift ;;
            --repair) REPAIR_ONLY=1; shift ;;
            --reinstall) REINSTALL=1; shift ;;
            --preflight) PREFLIGHT_ONLY=1; shift ;;
            --uninstall) UNINSTALL=1; shift ;;
            --install-rekordbox) INSTALL_REKORDBOX=1; shift ;;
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
    if ((VERIFY_ONLY && REINSTALL)); then
        usage_error "--verify and --reinstall cannot be combined"
    fi
    if ((UNINSTALL && (VERIFY_ONLY || REINSTALL || REPAIR_ONLY || PREFLIGHT_ONLY || INSTALL_REKORDBOX))); then
        usage_error "--uninstall cannot be combined with install, verify, repair, or preflight modes"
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

maybe_install_rekordbox() {
    local exe runner
    exe=$(rekordbox_exe_path)
    if [[ -n $exe ]]; then
        pass "rekordbox is installed: $exe"
        return 0
    fi

    if ! ((INSTALL_REKORDBOX)); then
        if ((NON_INTERACTIVE)) || [[ ! -t 0 ]]; then
            note "rekordbox itself is not installed yet"
            note "Next step: $WRAPPER --install"
            return 0
        fi
        if ! ask_yes_no "Download and install rekordbox itself now? (~660 MB, no account needed to install)" y; then
            note "skipped; run '$WRAPPER --install' when ready"
            return 0
        fi
    fi

    if [[ -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
        warn "no graphical session; the rekordbox installer cannot run here"
        note "Run '$WRAPPER --install' from your desktop session later."
        return 0
    fi

    hdr "Installing rekordbox"
    if [[ $DISTRO_BACKEND == docker ]]; then
        runner="$SUPPORT_DIR/upstream/rekordbox-linux/run.sh"
    else
        runner=/usr/bin/rekordbox-wine
    fi

    if ! run "$runner" --install --latest; then
        warn "the rekordbox download/install did not finish"
        note "Try again later: $WRAPPER --install"
    else
        pass "rekordbox installed"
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
    install_desktop_entry
    verify_main
}

main() {
    parse_args "$@"

    if ((SHOW_HELP)); then
        usage
        exit 0
    fi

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

    run_backend
    install_support_tree
    install_wrapper
    install_controller_rule
    install_desktop_entry
    maybe_install_rekordbox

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

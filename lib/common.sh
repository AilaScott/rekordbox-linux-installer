#!/usr/bin/env bash
# shellcheck shell=bash
# Shared helpers. Sourced by install.sh and the backends; never executed alone.
#
# Conventions for this project:
#   * every mutating command goes through run() or sudo_run(), which honour DRY_RUN
#   * value-returning functions print to stdout and send chatter to stderr
#   * sudo is only used for package installation and files under /etc

[[ -n ${_RBR_COMMON_SH:-} ]] && return 0
_RBR_COMMON_SH=1

PROGRAM=rekordbox-linux-installer
VERSION=0.1.0

# --------------------------------------------------------------------- paths
# Everything the installer owns lives under XDG paths. The support tree is
# copied out of the checkout so deleting the checkout cannot break the menu
# entry or the wrapper.
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
SUPPORT_DIR="$DATA_HOME/rekordbox-linux-installer"
WORK_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/rekordbox-linux-installer"
APPS_DIR="$DATA_HOME/applications"
ICON_ROOT="$DATA_HOME/icons/hicolor"
ICON_NAME="rekordbox"
BIN_DIR="$HOME/.local/bin"
WRAPPER="$BIN_DIR/rekordbox"

MRNORM_REPO="https://github.com/MrNorm/rekordbox-wine.git"
MRNORM_API="https://api.github.com/repos/MrNorm/rekordbox-wine"
MRNORM_INSTALL_URL="https://raw.githubusercontent.com/MrNorm/rekordbox-wine/master/bin/install.sh"
LEWINFOX_REPO="https://github.com/lewinfox/rekordbox-linux.git"

# -------------------------------------------------------------------- state
DRY_RUN=0
NON_INTERACTIVE=0
FORCE=0
FROM_SOURCE=0
VERIFY_ONLY=0
REPAIR_ONLY=0
REINSTALL=0
PREFLIGHT_ONLY=0
UNINSTALL=0
NO_USB_ACCESS=0
INSTALL_REKORDBOX=0
REKORDBOX_VERSION=""
REKORDBOX_EXE=""
REKORDBOX_INSTALLER_PATH=""
REKORDBOX_EXPLICIT=0
ALLOW_UNMEASURED=0
HEARTBEAT_PID=""
SKIP_BACKEND=0
SHOW_HELP=0
DISTRO_BACKEND=""
CONTROLLER_VID_PID=""
UPSTREAM_REF=""
DOCKER_REF="master"
REF_USED=""
LOG_FILE=""
TMP_DIR=""
FAIL_COUNT=0
DOCKER_OK=""
HOST_ID=""
HOST_LIKE=""
HOST_VERSION=""
HOST_NAME=""
HOST_UBUNTU_CODENAME=""
HOST_TIER=""
HOST_TIER_REASON=""
HOST_IMMUTABLE=0

# ------------------------------------------------------------------- colours
# Decided before stdout is redirected to the log, because a pipe is not a tty.
if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_RED=$'\033[31m'
    C_BLUE=$'\033[34m'
else
    C_RESET=""
    C_BOLD=""
    C_DIM=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
fi

# ------------------------------------------------------------------- logging
hdr() {
    printf '\n%s==> %s%s\n' "$C_BOLD" "$*" "$C_RESET"
}

info() {
    printf '%s\n' "$*"
}

note() {
    printf '        %s\n' "$*"
}

pass() {
    printf '  %sPASS%s  %s\n' "$C_GREEN" "$C_RESET" "$*"
}

warn() {
    printf '  %sWARN%s  %s\n' "$C_YELLOW" "$C_RESET" "$*"
}

fail() {
    printf '  %sFAIL%s  %s\n' "$C_RED" "$C_RESET" "$*"
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

reset_fail_count() {
    FAIL_COUNT=0
}

die() {
    printf '\n%serror:%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
    if [[ -n ${LOG_FILE:-} ]]; then
        printf '       full log: %s\n' "$LOG_FILE" >&2
    fi
    exit 1
}

usage_error() {
    printf '%serror:%s %s\n\n' "$C_RED" "$C_RESET" "$*" >&2
    printf "Run '%s --help' for usage.\n" "$PROGRAM" >&2
    exit 2
}

on_error() {
    local rc=$?
    printf '\n%serror:%s installer failed at line %s (exit %s)\n' \
        "$C_RED" "$C_RESET" "${BASH_LINENO[0]:-?}" "$rc" >&2
    if [[ -n ${LOG_FILE:-} ]]; then
        printf '       full log: %s\n' "$LOG_FILE" >&2
    fi
    exit "$rc"
}

# ------------------------------------------------------------------ dry run
# run() is the only way a command that changes the machine gets executed.
run() {
    if ((DRY_RUN)); then
        printf '%s+%s ' "$C_DIM" "$C_RESET"
        printf '%q ' "$@"
        printf '\n'
        return 0
    fi
    "$@"
}

sudo_run() {
    if ((DRY_RUN)); then
        run sudo "$@"
    elif ((NON_INTERACTIVE)); then
        sudo -n "$@"
    else
        sudo "$@"
    fi
}

# ------------------------------------------------------------------ progress
# fmt_duration 95 -> "1m35s". Elapsed time, not a percentage: nobody can know
# what fraction of a Wine build is left, and an honest clock beats a fake bar.
fmt_duration() {
    local s=$1
    if ((s >= 3600)); then
        printf '%dh%02dm%02ds' $((s / 3600)) $(((s % 3600) / 60)) $((s % 60))
    elif ((s >= 60)); then
        printf '%dm%02ds' $((s / 60)) $((s % 60))
    else
        printf '%ds' "$s"
    fi
}

# A ticker that proves the installer is alive during the long steps, where the
# underlying tool is silent for minutes at a stretch. It writes to stdout (the
# log), sleeps a long time, and does nothing else, so it never perturbs the
# build. Tests shorten it with RBR_HEARTBEAT_SECONDS.
start_heartbeat() {
    local label=$1 interval="${RBR_HEARTBEAT_SECONDS:-60}"
    ((DRY_RUN)) && return 0
    (
        local start=$SECONDS elapsed
        while sleep "$interval"; do
            elapsed=$((SECONDS - start))
            printf '  ...  %s elapsed, still building (%s). Silence here is normal.\n' \
                "$(fmt_duration "$elapsed")" "$label"
        done
    ) &
    HEARTBEAT_PID=$!
    return 0
}

stop_heartbeat() {
    if [[ -n ${HEARTBEAT_PID:-} ]]; then
        kill "$HEARTBEAT_PID" 2>/dev/null || true
        wait "$HEARTBEAT_PID" 2>/dev/null || true
        HEARTBEAT_PID=""
    fi
    return 0
}

# run_long <label> <expectation> -- <command...>
#
# The four long steps (Wine compile x3, container build, rekordbox install) go
# through here. It states what is about to happen and how long it takes, forces
# line buffering so compiler output is not buried in block buffers and flush
# bursts, ticks while the step is silent, and honours --dry-run with a single
# "+" line like run() does.
run_long() {
    local label=$1 expect=$2
    shift 2
    [[ ${1:-} == -- ]] && shift
    local -a cmd=("$@")

    if ((DRY_RUN)); then
        printf '%s+%s' "$C_DIM" "$C_RESET"
        local arg
        for arg in "${cmd[@]}"; do
            printf ' %q' "$arg"
        done
        printf '\n'
        return 0
    fi

    [[ ${#cmd[@]} -gt 0 ]] || { die "internal: run_long needs a command"; }

    hdr "$label"
    note "$expect"
    note "Silences of a minute or two are normal: the tool prints in bursts."
    note "This is not hung. Ctrl-C stops it; rerunning picks up where it can."
    note "Progress is also written to ${LOG_FILE:-the terminal}"

    local start=$SECONDS
    # stdbuf makes libc-based children (gcc, mingw, dpkg, rpmbuild) line-buffer
    # into our tee pipe instead of 4 KB bursts, which is most of why a healthy
    # build looked dead.
    if command -v stdbuf >/dev/null 2>&1; then
        cmd=(stdbuf -oL -eL "${cmd[@]}")
    fi

    start_heartbeat "$label"
    # `|| rc=$?` and not `if ! cmd; then rc=$?`: inside the negated branch $?
    # is the status of the `!`, which is 0, so a failed build would look like a
    # successful one.
    local rc=0
    "${cmd[@]}" || rc=$?
    if ((rc != 0)); then
        stop_heartbeat
        printf '\n%sstep failed after %s:%s %s (exit %s)\n' \
            "$C_RED" "$C_RESET" "$(fmt_duration $((SECONDS - start)))" "$label" "$rc" >&2
        return "$rc"
    fi
    stop_heartbeat
    pass "$label finished in $(fmt_duration $((SECONDS - start)))"
    return 0
}

# mkdir that is visible in --dry-run.
ensure_dir() {
    local dir=$1
    if ((DRY_RUN)); then
        printf '%s+%s mkdir -p %q\n' "$C_DIM" "$C_RESET" "$dir"
        return 0
    fi
    mkdir -p "$dir"
}

# --------------------------------------------------------------------- input
ask_yes_no() {
    local prompt=$1 default=${2:-y} suffix reply
    if ((NON_INTERACTIVE)) || [[ ! -t 0 ]]; then
        [[ $default == y ]]
        return
    fi
    if [[ $default == y ]]; then suffix='[Y/n]'; else suffix='[y/N]'; fi
    read -r -p "$prompt $suffix " reply || reply=""
    reply=${reply:-$default}
    [[ $reply =~ ^[Yy] ]]
}

ask_value() {
    local prompt=$1 default=${2:-} reply
    if ((NON_INTERACTIVE)) || [[ ! -t 0 ]]; then
        printf '%s\n' "$default"
        return 0
    fi
    if [[ -n $default ]]; then
        read -r -p "$prompt [$default]: " reply || reply=""
    else
        read -r -p "$prompt: " reply || reply=""
    fi
    printf '%s\n' "${reply:-$default}"
}

# Prints the chosen 1-based index. Defaults to 1 without a terminal.
ask_menu() {
    local prompt=$1
    shift
    local -a options=("$@")
    local i choice
    if ((NON_INTERACTIVE)) || [[ ! -t 0 ]]; then
        printf '1\n'
        return 0
    fi
    printf '%s\n' "$prompt"
    for i in "${!options[@]}"; do
        printf '  %d) %s\n' "$((i + 1))" "${options[$i]}"
    done
    read -r -p "Choice [1]: " choice || choice=1
    if ! [[ $choice =~ ^[0-9]+$ ]] || ((choice < 1 || choice > ${#options[@]})); then
        choice=1
    fi
    printf '%s\n' "$choice"
}

# ------------------------------------------------------------------- checks
require_cmd() {
    local bin=$1 hint=${2:-}
    if ! command -v "$bin" >/dev/null 2>&1; then
        if [[ -n $hint ]]; then
            die "$bin is required. $hint"
        else
            die "$bin is required but was not found in PATH"
        fi
    fi
}

# version_ge A B -> true when A >= B, comparing dot-separated numeric fields.
version_ge() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        n = split(a, x, "."); split(b, y, ".");
        for (i = 1; i <= 4; i++) {
            xv = (i <= n && x[i] != "") ? x[i] + 0 : 0;
            yv = (y[i] != "") ? y[i] + 0 : 0;
            if (xv > yv) exit 0;
            if (xv < yv) exit 1;
        }
        exit 0;
    }'
}

timestamp() {
    date +%Y%m%d-%H%M%S
}

# --------------------------------------------------------------- state files
write_state() {
    local key=$1 value=$2 dir="$SUPPORT_DIR/state"
    if ((DRY_RUN)); then
        printf '%s+%s write state/%s = %s\n' "$C_DIM" "$C_RESET" "$key" "$value"
        return 0
    fi
    mkdir -p "$dir"
    printf '%s\n' "$value" >"$dir/$key"
}

read_state() {
    local key=$1
    if [[ -r "$SUPPORT_DIR/state/$key" ]]; then
        head -1 "$SUPPORT_DIR/state/$key"
    fi
}

# The support tree is a snapshot: it carries no source of newer installer code.
# If it recorded the checkout it was copied from, and that checkout still
# exists, run that instead of repairing from a frozen copy. RBR_SNAPSHOT_REEXEC
# is exported so a mis-recorded path cannot make this loop.
maybe_reexec_from_source() {
    [[ -n ${RBR_SNAPSHOT_REEXEC:-} ]] && return 0
    [[ -n ${SCRIPT_DIR:-} && $SCRIPT_DIR == "$SUPPORT_DIR" ]] || return 0

    local origin runner
    origin=$(read_state source_dir)
    [[ -n $origin ]] || return 0
    origin=$(readlink -f "$origin" 2>/dev/null || true)
    [[ -n $origin && $origin != "$SUPPORT_DIR" ]] || return 0

    runner="$origin/install.sh"
    if [[ ! -x $runner ]]; then
        note "the checkout recorded at $origin is gone; using the installed snapshot"
        note "Restore the checkout to pick up installer updates."
        return 0
    fi

    note "using the checkout at $origin (the installed copy is a snapshot)"
    export RBR_SNAPSHOT_REEXEC=1
    exec "$runner" "$@"
}

record_created_file() {
    local path=$1 file="$SUPPORT_DIR/state/created-files"
    if ((DRY_RUN)); then
        printf '%s+%s record created %s\n' "$C_DIM" "$C_RESET" "$path"
        return 0
    fi
    mkdir -p "$(dirname "$file")"
    # Idempotent: icons are rewritten on every install and on --repair.
    grep -qxF "$path" "$file" 2>/dev/null || printf '%s\n' "$path" >>"$file"
}

# Install a root-owned file only when it does not exist. Existing files are
# reported, never overwritten: upstream and the user both own files in /etc.
install_root_file() {
    local path=$1 content=$2 tmp
    if [[ -e $path ]]; then
        if [[ "$(cat "$path" 2>/dev/null)" == "$content" ]]; then
            pass "$path already present"
        else
            warn "$path exists with different content; leaving it untouched"
        fi
        return 0
    fi
    if ((DRY_RUN)); then
        printf '%s+%s install root file %q\n' "$C_DIM" "$C_RESET" "$path"
        return 0
    fi
    tmp=$(mktemp)
    printf '%s\n' "$content" >"$tmp"
    if sudo_run install -Dm644 "$tmp" "$path"; then
        record_created_file "$path"
    else
        fail "could not install $path"
    fi
    rm -f "$tmp"
}

# ------------------------------------------------------------------ upstream
latest_release_tag() {
    local repo=$1
    curl -fsSL "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null \
        | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' \
        | head -1
}

# Resolves the ref native builds use. Pinning to the latest release keeps the
# Debian/Fedora source builds aligned with the Arch release asset.
resolve_mrnorm_ref() {
    if [[ -n $UPSTREAM_REF ]]; then
        printf '%s\n' "$UPSTREAM_REF"
        return 0
    fi
    if ((DRY_RUN)); then
        printf '%s\n' "<latest-release-tag>"
        return 0
    fi
    local tag
    tag=$(latest_release_tag MrNorm/rekordbox-wine || true)
    if [[ -z $tag ]]; then
        printf 'warning: could not resolve the latest release tag; using master\n' >&2
        printf 'master\n'
        return 0
    fi
    printf '%s\n' "$tag"
}

# clone_repo <url> <dest> <ref>
# Reuses an existing checkout, but cleans it so a failed earlier build cannot
# leave a half-staged debian/ or build/ directory behind.
clone_repo() {
    local repo=$1 dest=$2 ref=$3
    [[ -n $ref ]] || die "internal: empty upstream ref"
    if [[ -d "$dest/.git" ]]; then
        run git -C "$dest" fetch --depth 1 origin "$ref"
        run git -C "$dest" checkout --force FETCH_HEAD
        run git -C "$dest" clean -fdxq
    else
        run mkdir -p "$(dirname "$dest")"
        if [[ $ref =~ ^[0-9a-fA-F]{7,40}$ ]]; then
            run git clone --depth 1 "$repo" "$dest"
            run git -C "$dest" checkout --force "$ref"
        else
            run git clone --depth 1 --branch "$ref" "$repo" "$dest"
        fi
    fi
}

current_commit() {
    git -C "$1" rev-parse --short HEAD 2>/dev/null || true
}

# --------------------------------------------------------------- dispatchers
run_backend() {
    case $DISTRO_BACKEND in
        arch) run_arch_backend ;;
        debian) run_debian_backend ;;
        fedora) run_fedora_backend ;;
        docker) run_docker_backend ;;
        *) die "internal: no backend for '$DISTRO_BACKEND'" ;;
    esac
}

is_backend_installed() {
    case $1 in
        arch) is_arch_installed ;;
        debian) is_debian_installed ;;
        fedora) is_fedora_installed ;;
        docker) is_docker_installed ;;
        *) return 1 ;;
    esac
}

# Resolves the installed rekordbox.exe, if rekordbox itself has been installed.
# The launcher remembers a non-default prefix in this file, so honour it too.
rekordbox_exe_path() {
    local prefix="${XDG_DATA_HOME:-$HOME/.local/share}/rekordbox-wine/prefix"
    local remembered="${XDG_CONFIG_HOME:-$HOME/.config}/rekordbox-wine/prefix"
    if [[ ! -d "$prefix/drive_c/Program Files/rekordbox" && -r $remembered ]]; then
        prefix=$(head -1 "$remembered")
    fi
    find "$prefix/drive_c/Program Files/rekordbox" -maxdepth 2 -name 'rekordbox.exe' \
        -print -quit 2>/dev/null || true
}

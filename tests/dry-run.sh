#!/usr/bin/env bash
# Runs the installer against every backend in --dry-run mode with a temporary
# HOME. Fails if any command that mutates the machine is executed, and poisons
# `wine`/`sudo` so an accidental call is impossible to miss.
#
# SC2016: the single-quoted strings below are fake scripts written to disk, so
# they must not expand here.
# shellcheck disable=SC2016
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/rbr-dry-run.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

FAKE="$TMP/bin"
HOME_DIR="$TMP/home"
mkdir -p "$FAKE" "$HOME_DIR"
export HOME="$HOME_DIR"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_CONFIG_HOME="$HOME/.config"
export PATH="$FAKE:$PATH"
export WINE_CALLED="$TMP/wine-called"
export SUDO_CALLED="$TMP/sudo-called"

failures=0
fail() {
    printf 'FAIL  %s\n' "$*" >&2
    failures=$((failures + 1))
}
ok() {
    printf 'PASS  %s\n' "$*"
}

write_fake() {
    local name=$1
    shift
    {
        printf '#!/usr/bin/env bash\n'
        printf '%s\n' "$@"
    } >"$FAKE/$name"
    chmod 755 "$FAKE/$name"
}

# Poison pills: these must never run under --dry-run.
write_fake wine 'printf "wine called\n" >>"$WINE_CALLED"; exit 99'
write_fake sudo 'printf "sudo called\n" >>"$SUDO_CALLED"; exit 99'

# Read-only probes used by detection and preflight.
write_fake pacman 'case "${1:-}" in -Qq) exit 1 ;; *) exit 0 ;; esac'
write_fake apt-get 'exit 0'
write_fake dnf 'exit 0'
write_fake make 'exit 0'
write_fake git 'exit 0'
write_fake curl 'exit 0'
write_fake lsblk 'exit 0'
write_fake systemctl 'exit 0'
write_fake update-desktop-database 'exit 0'
write_fake udevadm 'exit 0'
write_fake docker '
case "${1:-}" in
  info) exit 0 ;;
  image) [[ ${2:-} == inspect ]] && exit 1; exit 0 ;;
  *) exit 0 ;;
esac'
write_fake lsusb 'printf "Bus 001 Device 002: ID 2b73:0045 Pioneer DJ Corporation DDJ-FLX4\n"'
write_fake pw-cli 'exit 0'

run_backend() {
    local backend=$1 pattern=$2 out="$TMP/$1.out"
    if ! "$ROOT/install.sh" \
        --backend "$backend" \
        --dry-run \
        --non-interactive \
        --force \
        --controller-vid-pid 2b73:0045 >"$out" 2>&1; then
        fail "$backend dry-run exited non-zero"
        sed -n '1,40p' "$out" >&2
        return 0
    fi
    if ! grep -q "$pattern" "$out"; then
        fail "$backend dry-run did not mention: $pattern"
        return 0
    fi
    ok "$backend dry-run"
}

run_backend arch 'bash .*install\.sh'
run_backend debian 'build-deb\.sh'
run_backend fedora 'build-rpm\.sh'
run_backend docker 'make container'

if [[ -e $WINE_CALLED ]]; then
    fail "the installer invoked wine from PATH"
else
    ok "wine was never invoked"
fi
if [[ -e $SUDO_CALLED ]]; then
    fail "the installer invoked sudo during --dry-run"
else
    ok "sudo was never invoked"
fi

leftovers=$(find "$HOME_DIR" -mindepth 1 -print -quit 2>/dev/null || true)
if [[ -n $leftovers ]]; then
    fail "--dry-run created files under HOME: $leftovers"
else
    ok "no files created under HOME"
fi

if ! "$ROOT/install.sh" --help >/dev/null 2>&1; then
    fail "--help exited non-zero"
else
    ok "--help"
fi

# Verification is read-only: it must not fall through into a backend build.
verify_out="$TMP/verify.out"
if ! "$ROOT/install.sh" --verify --dry-run >"$verify_out" 2>&1; then
    fail "--verify --dry-run exited non-zero"
elif grep -qE 'build-deb\.sh|build-rpm\.sh|make container|makepkg' "$verify_out"; then
    fail "--verify --dry-run started a backend build"
else
    ok "--verify --dry-run"
fi

# Repair is also read-only under --dry-run, even when nothing is installed.
repair_out="$TMP/repair.out"
if ! "$ROOT/install.sh" --repair --dry-run --force --non-interactive \
    --controller-vid-pid 2b73:0045 >"$repair_out" 2>&1; then
    fail "--repair --dry-run exited non-zero"
elif grep -qE 'build-deb\.sh|build-rpm\.sh|make container|makepkg' "$repair_out"; then
    fail "--repair --dry-run started a backend build"
else
    ok "--repair --dry-run"
fi

if ! "$ROOT/install.sh" --dry-run --non-interactive --force --uninstall >/dev/null 2>&1; then
    fail "--uninstall --dry-run exited non-zero"
else
    ok "--uninstall --dry-run"
fi

if ((failures > 0)); then
    printf '\n%d dry-run check(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\nAll dry-run checks passed.\n'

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
# Keep the shortcut printing inside the throwaway tree; without this the run
# would look at the real ~/Desktop before deciding to skip.
export RBR_DESKTOP_DIR="$TMP/Desktop"
mkdir -p "$RBR_DESKTOP_DIR"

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

# The desktop integration is printed too: an icon copy per size and the
# shortcut write, with no files touched.
if grep -q 'icons/hicolor/256x256/apps/rekordbox.png' "$TMP/arch.out"; then
    ok "dry run prints the icon install"
else
    fail "the dry run did not print the icon install"
fi
if grep -qF "$RBR_DESKTOP_DIR/rekordbox.desktop" "$TMP/arch.out"; then
    ok "dry run prints the desktop shortcut"
else
    fail "the dry run did not print the desktop shortcut"
fi

# The scoped FAT32 access rule is part of a default install: the dry run either
# prints the rule it would write or reports an existing covering rule.
if grep -qE '60-rekordbox-usb-access\.rules|FAT32 USB access is already granted' \
    "$TMP/arch.out"; then
    ok "dry run covers the USB stick access rule"
else
    fail "the dry run did not cover the USB stick access rule"
fi

# --no-usb-access must skip it and say so, rather than silently omitting it.
opt_out="$TMP/usb-opt-out.out"
if ! "$ROOT/install.sh" --backend arch --dry-run --non-interactive --force \
    --controller-vid-pid 2b73:0045 --no-usb-access >"$opt_out" 2>&1; then
    fail "--no-usb-access dry-run exited non-zero"
elif ! grep -q 'skipped at your request' "$opt_out"; then
    fail "--no-usb-access did not say the USB access rule was skipped"
elif grep -q '60-rekordbox-usb-access\.rules\|FAT32 USB access is already granted' "$opt_out"; then
    fail "--no-usb-access still installed or reported the USB access rule"
else
    ok "--no-usb-access skips the USB access rule"
fi
if "$ROOT/install.sh" --help 2>/dev/null | grep -q -- '--no-usb-access'; then
    ok "--help documents --no-usb-access"
else
    fail "--help does not document --no-usb-access"
fi
help_out=$("$ROOT/install.sh" --help 2>/dev/null || true)
if [[ $help_out == *XDJ-AZ* && $help_out == *1.30* ]]; then
    ok "--help states the XDJ-AZ export result precisely"
else
    fail "--help omits the XDJ-AZ firmware 1.30 export result"
fi
if [[ $help_out == *"at most the previous release"* ]]; then
    ok "--help describes the vendor archive as rolling"
else
    fail "--help still implies the vendor archive is permanent"
fi
if [[ $help_out == *"keeps 7.2.17 and"* ]]; then
    fail "--help still claims the archive keeps 7.2.17 and 7.2.18"
elif [[ $help_out == *7.2.17* ]]; then
    fail "--help still names 7.2.17"
else
    ok "--help makes no stale archive claim"
fi
if [[ $help_out == *"decline rekordbox's own update prompt"* ]]; then
    ok "--help warns about rekordbox's update prompt"
else
    fail "--help does not warn about rekordbox's update prompt"
fi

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
elif ! grep -q "if rekordbox offers to update itself, decline" "$verify_out"; then
    fail "--verify does not warn about rekordbox's update prompt"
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

# ------------------------------------------------------------ version policy
# Fixtures keep this independent of what the host has installed and of the
# network: the measured list and the vendor archive are both local files here.
printf '7.2.17\n7.2.18\n' >"$TMP/measured.txt"
cat >"$TMP/faq.html" <<'HTML'
<li><a href="https://cdn.rekordbox.com/files/20260805131857/Install_rekordbox_x64_7_2_18.zip">Windows(64bit)</a></li>
<li><a href="https://cdn.rekordbox.com/files/20260727162550/Install_rekordbox_x64_7_2_17.zip">Windows(64bit)</a></li>
HTML
export REKORDBOX_SUPPORTED_FILE="$TMP/measured.txt"
export RBR_REKORDBOX_FAQ_HTML="$TMP/faq.html"

policy_run() {
    local out=$1
    shift
    "$ROOT/install.sh" --backend debian --dry-run --non-interactive --force \
        --controller-vid-pid 2b73:0045 "$@" >"$out" 2>&1
}

# An unmeasured release is refused, and the refusal names the way out.
if policy_run "$TMP/policy-719.out" --rekordbox-version 7.2.19; then
    fail "an unmeasured rekordbox version was accepted without --allow-unmeasured"
elif ! grep -q -- '--allow-unmeasured' "$TMP/policy-719.out"; then
    fail "the unmeasured refusal did not mention --allow-unmeasured"
elif grep -qE 'rekordbox-wine --install|/usr/bin/rekordbox-wine --install' "$TMP/policy-719.out"; then
    fail "an unmeasured version reached the install step"
else
    ok "unmeasured rekordbox is refused"
fi

# --force is about hosts, not about versions. It must not imply consent.
if policy_run "$TMP/policy-force.out" --rekordbox-version 7.2.19 --force; then
    fail "--force bypassed the unmeasured-version refusal"
else
    ok "--force does not bypass the unmeasured-version refusal"
fi

# With explicit consent it proceeds, and says so.
if ! policy_run "$TMP/policy-allow.out" --rekordbox-version 7.2.19 --allow-unmeasured; then
    fail "--allow-unmeasured did not let an unmeasured version through"
elif ! grep -q 'has NOT been measured' "$TMP/policy-allow.out"; then
    fail "--allow-unmeasured did not warn that the version is unmeasured"
else
    ok "--allow-unmeasured installs an unmeasured version after warning"
fi

# A measured version resolves to the vendor archive link, without downloading.
if ! policy_run "$TMP/policy-718.out" --rekordbox-version 7.2.18; then
    fail "--rekordbox-version 7.2.18 --dry-run exited non-zero"
elif ! grep -q 'Install_rekordbox_x64_7_2_18.zip' "$TMP/policy-718.out"; then
    fail "the 7.2.18 dry run did not name the installer"
elif grep -q 'has NOT been measured' "$TMP/policy-718.out"; then
    fail "7.2.18 was treated as unmeasured"
else
    ok "--rekordbox-version 7.2.18 resolves to a download"
fi

# A named zip is still checked against its pin: naming a file is not consent to
# install bytes that were never measured.
printf 'not the measured build\n' >"$TMP/Install_rekordbox_x64_7_2_18.zip"
if policy_run "$TMP/policy-badzip.out" \
    --rekordbox-exe "$TMP/Install_rekordbox_x64_7_2_18.zip"; then
    fail "a zip that does not match its pinned SHA256 was accepted"
elif ! grep -q 'is not the measured rekordbox 7.2.18 build' "$TMP/policy-badzip.out"; then
    fail "the zip refusal did not explain the mismatch"
else
    ok "a zip that does not match its pin is refused"
fi

if ((failures > 0)); then
    printf '\n%d dry-run check(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\nAll dry-run checks passed.\n'

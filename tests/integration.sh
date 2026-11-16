#!/usr/bin/env bash
# Exercises the user-level integration against a throwaway HOME: support tree,
# wrapper, desktop entries, idempotency, and uninstall. No package manager, no
# sudo, no network.
#
# SC2016: the single-quoted strings below are fake scripts written to disk.
# SC1091: the sourced libraries are resolved through a variable.
# shellcheck disable=SC2016,SC1091
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/rbr-integration.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

FAKE="$TMP/bin"
export HOME="$TMP/home"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$FAKE" "$HOME"

# Only the probes the integration path touches.
for cmd in udevadm update-desktop-database; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$FAKE/$cmd"
    chmod 755 "$FAKE/$cmd"
done
# Keep the pdbcheck fetch offline and deterministic.
printf '#!/usr/bin/env bash\nexit 1\n' >"$FAKE/curl"
chmod 755 "$FAKE/curl"
export PATH="$FAKE:$PATH"

failures=0
t_fail() {
    printf 'FAIL  %s\n' "$*" >&2
    failures=$((failures + 1))
}
t_ok() {
    printf 'PASS  %s\n' "$*"
}

# expect <description> <command...>: pass when the command succeeds.
expect() {
    local desc=$1
    shift
    if "$@"; then t_ok "$desc"; else t_fail "$desc"; fi
}

# expect_not <description> <command...>: pass when the command fails.
expect_not() {
    local desc=$1
    shift
    if "$@"; then t_fail "$desc"; else t_ok "$desc"; fi
}

SCRIPT_DIR="$ROOT"
TEMPLATE_DIR="$ROOT/templates"
RULES_DIR="$TMP/rules"
mkdir -p "$RULES_DIR"
UDEV_RULE_DIRS=("$RULES_DIR")
export SCRIPT_DIR TEMPLATE_DIR

# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
# shellcheck source=../lib/udev.sh
source "$ROOT/lib/udev.sh"
# shellcheck source=../lib/desktop.sh
source "$ROOT/lib/desktop.sh"
# shellcheck source=../lib/verify.sh
source "$ROOT/lib/verify.sh"
# shellcheck source=../lib/uninstall.sh
source "$ROOT/lib/uninstall.sh"

DISTRO_BACKEND=debian
REF_USED=master
NON_INTERACTIVE=1

install_support_tree
install_wrapper

# An upstream-looking entry that launches the package launcher must be replaced
# only if it points at Wine; this one is upstream's, so it is ours to manage.
ensure_dir "$APPS_DIR"
printf '[Desktop Entry]\nExec=/usr/bin/rekordbox-wine\n' >"$APPS_DIR/rekordbox.desktop"
install_desktop_entry

# ---------------------------------------------------------------------- checks
expect "support tree copied" test -x "$SUPPORT_DIR/install.sh"
expect "lib copied" test -d "$SUPPORT_DIR/lib"
expect "templates copied" test -d "$SUPPORT_DIR/templates"
expect "backend recorded" test "$(read_state backend)" = debian

expect "wrapper installed" test -x "$WRAPPER"
expect "wrapper points at the package launcher" \
    grep -qF 'RUNNER="/usr/bin/rekordbox-wine"' "$WRAPPER"
expect_not "wrapper never execs bare wine" \
    grep -Eq '(^|[[:space:]])exec wine([[:space:]]|$)' "$WRAPPER"

# A bare --install is re-routed through the installer, because upstream's
# launcher would otherwise install whatever the vendor publishes, measured or
# not. An explicit installer path must still pass straight through.
expect "wrapper re-routes a bare --install" \
    grep -qF 'install.sh" --install-rekordbox' "$WRAPPER"

FAKE_RUNNER="$TMP/fake-runner"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"%s"\n' "$TMP/runner-args" >"$FAKE_RUNNER"
chmod 755 "$FAKE_RUNNER"
sed -i "s|^RUNNER=.*|RUNNER=\"$FAKE_RUNNER\"|" "$WRAPPER"
"$WRAPPER" --install "$TMP/Install_rekordbox_x64_7_2_18.exe" || true
expect "an explicit installer path reaches the launcher" \
    grep -qxF -- "$TMP/Install_rekordbox_x64_7_2_18.exe" "$TMP/runner-args"
install_wrapper >/dev/null

exec_value=$(desktop_exec_value "$APPS_DIR/rekordbox.desktop")
expect "desktop Exec resolves to the wrapper" test "$exec_value" = "$WRAPPER"
expect "duplicate entry hidden" grep -qx 'Hidden=true' "$APPS_DIR/rekordbox-wine.desktop"

# The replaced upstream entry must have been backed up, not destroyed.
backups=("$APPS_DIR"/rekordbox.desktop.bak.*)
expect "previous entry backed up" test -e "${backups[0]}"

# ----------------------------------------------------------------- idempotency
before=$(find "$HOME" -type f -printf '%P\n' | sort)
install_support_tree >/dev/null
install_wrapper >/dev/null
install_desktop_entry >/dev/null
after=$(find "$HOME" -type f -printf '%P\n' | sort)
expect "re-run is idempotent" test "$before" = "$after"

# A user-managed entry with no marker and no wine must be left alone.
printf '[Desktop Entry]\nName=my rekordbox\nExec=/opt/mine\n' >"$APPS_DIR/rekordbox.desktop"
install_desktop_entry >/dev/null
expect "user-managed entry left untouched" grep -qF 'Exec=/opt/mine' "$APPS_DIR/rekordbox.desktop"

# ------------------------------------------------------------------- uninstall
uninstall_main >/dev/null
expect "uninstall removed the wrapper" test ! -e "$WRAPPER"
expect "uninstall removed the hidden entry" test ! -e "$APPS_DIR/rekordbox-wine.desktop"
expect "uninstall removed the support tree" test ! -d "$SUPPORT_DIR"
expect "uninstall left the user-managed entry" test -e "$APPS_DIR/rekordbox.desktop"

# --------------------------------------------------------------- udev coverage
covered() {
    find_covering_rule "$@" >/dev/null
}

expect_not "no rule means uncovered" covered 2b73 0045

printf 'KERNEL=="hidraw*", ATTRS{idVendor}=="2b73", MODE="0660", TAG+="uaccess"\n' \
    >"$RULES_DIR/60-vendor.rules"
expect "vendor-wide rule covers any product" covered 2b73 0045
expect "vendor-wide rule is case-insensitive" covered 2B73 0045

rm -f "$RULES_DIR"/*.rules
printf 'KERNEL=="hidraw*", ATTRS{idVendor}=="2b73", ATTRS{idProduct}=="1000", MODE="0660"\n' \
    >"$RULES_DIR/60-product.rules"
expect_not "a different product is not covered" covered 2b73 0045
printf 'KERNEL=="hidraw*", ATTRS{idVendor}=="2b73", ATTRS{idProduct}=="0045", MODE="0660"\n' \
    >>"$RULES_DIR/60-product.rules"
expect "the matching product is covered" covered 2b73 0045

# A comment mentioning the device must not count as coverage.
rm -f "$RULES_DIR"/*.rules
printf '# example: ATTRS{idVendor}=="2b73", ATTRS{idProduct}=="0045"\n' \
    >"$RULES_DIR/60-comment.rules"
expect_not "comments do not count as coverage" covered 2b73 0045

# ----------------------------------------------------------- long-step progress
# run_long wraps every 20-minute build. A failure it swallowed would make the
# installer report a broken build as installed, so its exit status is load
# bearing, and a quiet step has to say that quiet is normal.
RBR_HEARTBEAT_SECONDS=1
export RBR_HEARTBEAT_SECONDS
if run_long "test step" "one second" -- bash -c 'exit 7' >"$TMP/run-long.out" 2>&1; then
    t_fail "run_long reported a failed command as success"
else
    t_ok "run_long propagates a failed command"
fi
expect "run_long reports the exit status" grep -q 'exit 7' "$TMP/run-long.out"
expect "run_long reports how long it ran" grep -q 'step failed after' "$TMP/run-long.out"
expect "run_long names the step that failed" grep -q 'test step (exit 7)' "$TMP/run-long.out"
expect "run_long says a silent step is not hung" \
    grep -q 'This is not hung' "$TMP/run-long.out"
if run_long "test step" "instant" -- true >"$TMP/run-long-ok.out" 2>&1; then
    t_ok "run_long succeeds when the command succeeds"
else
    t_fail "run_long failed a successful command"
fi

if ((failures > 0)); then
    printf '\n%d integration check(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\nAll integration checks passed.\n'

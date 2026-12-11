#!/usr/bin/env bash
# Version policy and the vendor archive index, offline.
#
# Everything here runs against a fixture of the ver. 7 FAQ page and a fixture
# measured list, with curl poisoned. That makes the checks meaningful on a host
# that has no rekordbox-wine package, which is exactly where the default build
# choice has to work (Debian/Fedora before the package exists, Docker).
#
# SC2016: fixture and fake-script bodies are single-quoted on purpose.
# SC1091: the sourced libraries are resolved through a variable.
# shellcheck disable=SC2016,SC1091
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/rbr-version.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$HOME" "$TMP/bin"

CURL_CALLED="$TMP/curl-called"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\nexit 1\n' "$CURL_CALLED" >"$TMP/bin/curl"
chmod 755 "$TMP/bin/curl"
export PATH="$TMP/bin:$PATH"

# A trimmed copy of rekordbox.com/en/support/faq/v7/#faq-q700017: two live
# Windows links, an older Mac link, and the commented-out 7.0.6 block that must
# not be treated as an offer.
cat >"$TMP/faq.html" <<'HTML'
<p><strong>ver. 7.2.18</strong></p>
<ul>
<li><a href="https://cdn.rekordbox.com/files/20260805131857/Install_rekordbox_x64_7_2_18.zip">Windows(64bit)</a></li>
<li><a href="https://cdn.rekordbox.com/files/20260805123505/Install_rekordbox_7_2_18.pkg_.zip">Mac</a></li>
</ul>
<p><strong>ver. 7.2.17</strong></p>
<ul>
<li><a href="https://cdn.rekordbox.com/files/20260727162550/Install_rekordbox_x64_7_2_17.zip">Windows(64bit)</a></li>
</ul>
<!--
<li><a href="https://prodcms.rekordbox.com/wp-content/uploads/2024/11/Install_rekordbox_x64_7_0_6.zip">Windows(64bit)</a></li>
-->
HTML

printf '7.2.17\n7.2.18\n' >"$TMP/measured.txt"

export RBR_REKORDBOX_FAQ_HTML="$TMP/faq.html"
export REKORDBOX_SUPPORTED_FILE="$TMP/measured.txt"
export RBR_SUPPORTED_FILES="$TMP/measured.txt"

SCRIPT_DIR="$ROOT"
TEMPLATE_DIR="$ROOT/templates"
export SCRIPT_DIR TEMPLATE_DIR

# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
# shellcheck source=../lib/rekordbox-version.sh
source "$ROOT/lib/rekordbox-version.sh"

DRY_RUN=1
NON_INTERACTIVE=1

failures=0
t_fail() {
    printf 'FAIL  %s\n' "$*" >&2
    failures=$((failures + 1))
}
t_ok() {
    printf 'PASS  %s\n' "$*"
}

expect_eq() {
    local desc=$1 want=$2 got=$3
    if [[ $want == "$got" ]]; then t_ok "$desc"; else
        t_fail "$desc (wanted '$want', got '$got')"
    fi
}

# ------------------------------------------------------------ measured list
expect_eq "measured list is read from the fixture" \
    "7.2.17 7.2.18" "$(measured_rekordbox_versions | paste -sd' ' -)"
expect_eq "newest measured build is 7.2.18" "7.2.18" "$(newest_measured_version)"
expect_eq "7.2.18 is measured" "measured" "$(rekordbox_measurement_status 7.2.18)"
expect_eq "7.2.19 is unmeasured" "unmeasured" "$(rekordbox_measurement_status 7.2.19)"

saved=$RBR_SUPPORTED_FILES
RBR_SUPPORTED_FILES="$TMP/missing.txt"
expect_eq "no readable list means unknown, not unmeasured" \
    "unknown" "$(rekordbox_measurement_status 7.2.18)"
RBR_SUPPORTED_FILES=$saved

# ------------------------------------------------------------- archive index
expect_eq "the FAQ archive is the source of the 7.2.18 URL" \
    "https://cdn.rekordbox.com/files/20260805131857/Install_rekordbox_x64_7_2_18.zip" \
    "$(rekordbox_release_url 7.2.18)"
expect_eq "the FAQ archive is the source of the 7.2.17 URL" \
    "https://cdn.rekordbox.com/files/20260727162550/Install_rekordbox_x64_7_2_17.zip" \
    "$(rekordbox_release_url 7.2.17)"
expect_eq "an unlisted version has no URL" "" "$(rekordbox_release_url 7.2.19)"
expect_eq "the commented-out 7.0.6 block is ignored" "" "$(rekordbox_release_url 7.0.6)"
expect_eq "Mac packages are not offered" "0" \
    "$(rekordbox_release_index | grep -c 'pkg_' || true)"

# The archive is rolling: one day it carries the build we want, the next it
# carries only its successor. This fixture is the state we found in Dec 2026.
cat >"$TMP/faq-current.html" <<'HTML'
<p><strong>ver. 7.2.20</strong></p>
<ul>
<li><a href="https://cdn.rekordbox.com/files/20261119142457/Install_rekordbox_x64_7_2_20.zip">Windows(64bit)</a></li>
</ul>
HTML
saved_faq=$RBR_REKORDBOX_FAQ_HTML
RBR_REKORDBOX_FAQ_HTML="$TMP/faq-current.html"
expect_eq "the rolling archive currently lists only 7.2.20" "7.2.20" \
    "$(newest_listed_version)"
expect_eq "a build the archive dropped has no URL" "" \
    "$(rekordbox_release_url 7.2.18)"
expect_eq "the build the archive still carries resolves" \
    "https://cdn.rekordbox.com/files/20261119142457/Install_rekordbox_x64_7_2_20.zip" \
    "$(rekordbox_release_url 7.2.20)"
RBR_REKORDBOX_FAQ_HTML=$saved_faq

# ----------------------------------------------------- identity and guidance
expect_eq "a pinned zip is identified by its hash, not its name" "7.2.18" \
    "$(rekordbox_version_for_sha256 b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3)"
if rekordbox_version_for_sha256 deadbeef >/dev/null; then
    t_fail "an unknown hash must not be identified as a version"
else
    t_ok "an unknown hash is not identified"
fi

hint=$(rekordbox_supply_own_hint 7.2.18 2>&1)
for want in "Install_rekordbox_x64_7_2_18.zip" \
    "b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3" \
    "--rekordbox-exe"; do
    if [[ $hint == *"$want"* ]]; then
        t_ok "the supply-it-yourself hint mentions ${want%% *}"
    else
        t_fail "the supply-it-yourself hint omits $want"
    fi
done

# A missing archive entry is a clean failure, not a guessed CDN path.
RBR_REKORDBOX_FAQ_HTML="$TMP/faq-current.html"
DRY_RUN=0
rc=0
prepare_rekordbox_installer 7.2.18 >"$TMP/prep-missing.out" 2>&1 || rc=$?
expect_eq "a dropped measured build fails cleanly" 1 "$rc"
if grep -qF 'do not list rekordbox 7.2.18' "$TMP/prep-missing.out" \
    && grep -qF 'archive currently lists: 7.2.20' "$TMP/prep-missing.out"; then
    t_ok "the failure names the current archive contents"
else
    t_fail "the failure did not name the current archive contents"
fi
DRY_RUN=1
RBR_REKORDBOX_FAQ_HTML=$saved_faq

# A 403 on a URL that the page still advertised means the build was deleted.
mkdir -p "$TMP/bin403"
cat >"$TMP/bin403/curl" <<'FAKE'
#!/usr/bin/env bash
printf '403'
exit 22
FAKE
chmod 755 "$TMP/bin403/curl"
mkdir -p "$(dirname "$(rekordbox_faq_cache)")"
printf 'stale page\n' >"$(rekordbox_faq_cache)"
DRY_RUN=0
saved_path=$PATH
PATH="$TMP/bin403:$PATH"
rc=0
prepare_rekordbox_installer 7.2.18 >"$TMP/prep-403.out" 2>&1 || rc=$?
PATH=$saved_path
DRY_RUN=1
expect_eq "an HTTP 403 is reported as a removed build" 1 "$rc"
if grep -qF 'no longer serves rekordbox 7.2.18 (HTTP 403)' "$TMP/prep-403.out"; then
    t_ok "the 403 message names the removed build"
else
    t_fail "the 403 message did not name the removed build"
fi
if [[ -e $(rekordbox_faq_cache) ]]; then
    t_fail "a page that produced a 403 should be evicted from the cache"
else
    t_ok "the stale FAQ page was evicted"
fi
# The 403 path legitimately probed the download page; start the dry-run
# network assertion from a clean slate.
rm -f "$CURL_CALLED"

# A mirror's differently-named zip is only used when its hash matches.
mkdir -p "$HOME/Downloads"
printf 'not the vendor zip\n' >"$HOME/Downloads/rekordbox-7.2.18.zip"
expect_eq "a zip with the wrong hash is not auto-used" "" \
    "$(find_verified_installer 7.2.18)"
rm -f "$HOME/Downloads/rekordbox-7.2.18.zip"

# ---------------------------------------------------------------- integrity
expect_eq "7.2.17's pinned hash comes from upstream's recipe" \
    "518fb7d11d0484715420f410d29eb7b406d7c18cfee7bf68fb613321c8b8b181" \
    "$(rekordbox_known_sha256 7.2.17)"
expect_eq "7.2.18's pinned hash is the measured one" \
    "b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3" \
    "$(rekordbox_known_sha256 7.2.18)"
if rekordbox_known_sha256 7.2.19 >/dev/null; then
    t_fail "an unmeasured version should carry no pinned hash"
else
    t_ok "an unmeasured version carries no pinned hash"
fi

# ------------------------------------------------------- installer staging
# Not run in a command substitution: prepare_rekordbox_installer records its
# result in a global, which a subshell would discard.
prepare_rekordbox_installer 7.2.18 >"$TMP/prep-718.out" 2>&1
out=$(cat "$TMP/prep-718.out")
expect_eq "dry run resolves the URL from the archive" 1 \
    "$(grep -c '20260805131857/Install_rekordbox_x64_7_2_18.zip' <<<"$out" || true)"
expect_eq "dry run shows the unzip step" 1 "$(grep -c '^+ unzip' <<<"$out" || true)"
expect_eq "dry run records where the exe would land" \
    "${XDG_CACHE_HOME}/rekordbox-wine/Install_rekordbox_x64_7_2_18.exe" \
    "$REKORDBOX_INSTALLER_PATH"
if [[ -f $CURL_CALLED ]]; then
    t_fail "--dry-run made a network request (curl $(cat "$CURL_CALLED"))"
else
    t_ok "--dry-run made no network request"
fi

prepare_rekordbox_installer 7.2.19 >"$TMP/prep-719.out" 2>&1
if grep -qF 'rekordbox.com/en/support/faq/v7' "$TMP/prep-719.out"; then
    t_ok "dry run still plans a FAQ refresh for an unlisted version"
else
    t_fail "dry run did not say where an unlisted version would be looked for"
fi

# A local installer wins over the network, in every mode.
mkdir -p "$XDG_CACHE_HOME/rekordbox-wine"
: >"$XDG_CACHE_HOME/rekordbox-wine/Install_rekordbox_x64_7_2_18.exe"
prepare_rekordbox_installer 7.2.18 >"$TMP/prep-local.out" 2>&1
expect_eq "a local .exe is used as-is" \
    "$XDG_CACHE_HOME/rekordbox-wine/Install_rekordbox_x64_7_2_18.exe" \
    "$REKORDBOX_INSTALLER_PATH"
if [[ -s $TMP/prep-local.out ]]; then
    t_fail "a local installer should not print commands (got: $(head -1 "$TMP/prep-local.out"))"
else
    t_ok "a local installer needs no commands"
fi

# ------------------------------------------------------------- container map
expect_eq "the cache maps into lewinfox's container" \
    "/home/dj/.cache/rekordbox-wine/Install_rekordbox_x64_7_2_18.exe" \
    "$(container_installer_path "$XDG_CACHE_HOME/rekordbox-wine/Install_rekordbox_x64_7_2_18.exe")"
if container_installer_path "$TMP/elsewhere.exe" >/dev/null; then
    t_fail "a path outside the cache must not map into the container"
else
    t_ok "a path outside the cache does not map into the container"
fi

# ------------------------------------------------------------ installed/applied
# The prefix is the prefix the launcher remembers, and the version comes from
# the directory name rekordbox installs itself into.
mkdir -p "$XDG_DATA_HOME/rekordbox-wine/prefix/drive_c/Program Files/rekordbox/rekordbox 7.2.18"
: >"$XDG_DATA_HOME/rekordbox-wine/prefix/drive_c/Program Files/rekordbox/rekordbox 7.2.18/rekordbox.exe"
expect_eq "the installed build is read from the prefix" "7.2.18" "$(installed_rekordbox_version)"

# ----------------------------------------------------- supplying the file
# A file the user supplies is identified by hash first, name second.
expect_eq "a vendor-style filename gives up its version" "7.2.16" \
    "$(installer_file_version "$TMP/Install_rekordbox_x64_7_2_16.zip")"

mirror="$TMP/rekordbox-7.2.18.0311.zip"
printf 'not a real zip\n' >"$mirror"
expect_eq "a mirror filename alone proves nothing" "" \
    "$(installer_file_version "$mirror")"

# The Uptodown case: the name is foreign, the bytes are the measured build.
declare -f file_sha256 >"$TMP/file_sha256.fn"
file_sha256() {
    printf '%s\n' b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3
}
expect_eq "a pinned hash identifies a foreign filename" "7.2.18" \
    "$(installer_file_version "$mirror")"
expect_eq "a verified file is accepted by the picker" "7.2.18" \
    "$(stage_installer_file "$mirror" "" 2>/dev/null)"
# shellcheck source=/dev/null
source "$TMP/file_sha256.fn"

# Same name, wrong bytes: the picker refuses rather than trusting the name.
printf 'tampered\n' >"$TMP/Install_rekordbox_x64_7_2_18.zip"
rc=0
stage_installer_file "$TMP/Install_rekordbox_x64_7_2_18.zip" "" \
    >"$TMP/stage-bad.out" 2>&1 || rc=$?
expect_eq "the picker refuses a zip that does not match its pin" 1 "$rc"
if grep -qF 'does not match the pinned value' "$TMP/stage-bad.out"; then
    t_ok "the refusal names the pin mismatch"
else
    t_fail "the refusal did not explain the pin mismatch"
fi

# A .exe cannot be pin-checked, so it is accepted by name and no more.
: >"$TMP/Install_rekordbox_x64_7_2_18.exe"
expect_eq "an .exe is identified by its filename" "7.2.18" \
    "$(stage_installer_file "$TMP/Install_rekordbox_x64_7_2_18.exe" "" 2>/dev/null)"

if ((failures > 0)); then
    printf '\n%d version check(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\nAll version checks passed.\n'

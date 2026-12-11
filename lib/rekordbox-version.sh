#!/usr/bin/env bash
# shellcheck shell=bash
# Which rekordbox build to install, and how to get it.
#
# Two vendor facts shape this file:
#
#   1. The download page lists exactly one installer, the current release.
#   2. The ver. 7 FAQ (faq-q700017) keeps a *rolling* archive. At most it
#      carries the previous release; older builds are removed outright and
#      their CDN URLs start returning 403. The URLs live in the page's HTML and
#      carry an opaque timestamp directory, so the page is the index: never
#      construct a CDN path.
#
# Upstream's fetcher only reads the download page, so an older build looks
# unavailable to it. This library reads both pages and can therefore download
# a build the fetcher would not offer. That matters because 7.2.19 (and any
# newer unmeasured release) may crash at startup on this Wine stack, and the
# fix is to install a measured version instead.
#
# A measured build can disappear from the vendor's archive at any time. That is
# expected, not an error: the caller falls back to a local, hash-verified file
# and, if none exists, tells the user to supply one. See
# rekordbox_supply_own_hint.
#
# Installing is still `$runner --install <exe>`: upstream owns the install.

[[ -n ${_RBR_REKORDBOX_VERSION_SH:-} ]] && return 0
_RBR_REKORDBOX_VERSION_SH=1

RBR_FAQ_URL="https://rekordbox.com/en/support/faq/v7/"
RBR_DOWNLOAD_URL="https://rekordbox.com/en/download/"

# ---------------------------------------------------------------- measured
# The versions upstream has actually measured, one per line. The installed
# package ships this file, so it is the authority for the binary we install;
# for the Docker path (no host package) a copy is fetched once and cached.
#
# RBR_SUPPORTED_FILES overrides the candidate list, colon-separated. Tests use
# it so the answer does not depend on what this host happens to have installed.
measured_rekordbox_versions() {
    local f v
    local -a files
    if [[ -n ${RBR_SUPPORTED_FILES:-} ]]; then
        IFS=: read -r -a files <<<"$RBR_SUPPORTED_FILES"
    else
        files=(
            "${REKORDBOX_SUPPORTED_FILE:-}"
            /usr/share/rekordbox-wine/supported-rekordbox.txt
            /usr/share/rekordbox-wine/upstream/supported-rekordbox.txt
            /usr/share/doc/rekordbox-wine/supported-rekordbox.txt.gz
            "$SUPPORT_DIR/state/known-rekordbox-versions"
        )
    fi
    for f in "${files[@]}"; do
        [[ -n $f && -r $f ]] || continue
        if [[ $f == *.gz ]]; then
            v=$(gzip -dc "$f" 2>/dev/null \
                | grep -E '^[[:space:]]*[0-9]+(\.[0-9]+)+[[:space:]]*$' \
                | awk '{print $1}')
        else
            v=$(grep -E '^[[:space:]]*[0-9]+(\.[0-9]+)+[[:space:]]*$' "$f" \
                | awk '{print $1}')
        fi
        [[ -n $v ]] && { printf '%s\n' "$v"; return 0; }
    done
    return 0
}

# Prints the measured list as a one-line, comma-separated string for messages.
measured_rekordbox_summary() {
    local joined
    joined=$(measured_rekordbox_versions | paste -sd, - | sed 's/,/, /g')
    printf '%s\n' "${joined:-none recorded}"
}

# Highest version in the measured list, e.g. "7.2.18". This is the default
# install target: newest measured, not newest published.
newest_measured_version() {
    measured_rekordbox_versions | sort -V | tail -1
}

# measured | unmeasured | unknown. "unknown" means no list could be read, which
# is a warning rather than a refusal: a network or packaging gap must not
# silently decide what the user is allowed to run.
rekordbox_measurement_status() {
    local want=$1 v list
    list=$(measured_rekordbox_versions)
    [[ -n $list ]] || { printf 'unknown\n'; return 0; }
    while IFS= read -r v; do
        [[ $v == "$want" ]] && { printf 'measured\n'; return 0; }
    done <<<"$list"
    printf 'unmeasured\n'
}

# Downloads the list from the pinned upstream ref, for hosts without the
# package (Docker backend, pre-install). Cached, and silently a no-op offline.
fetch_measured_rekordbox_versions() {
    ((DRY_RUN)) && return 0
    local dest
    dest="$SUPPORT_DIR/state/known-rekordbox-versions"
    mkdir -p "$SUPPORT_DIR/state" 2>/dev/null || return 0
    curl -fsSL --max-time 60 \
        "https://raw.githubusercontent.com/MrNorm/rekordbox-wine/${UPSTREAM_REF:-master}/upstream/supported-rekordbox.txt" \
        -o "$dest" 2>/dev/null || true
    [[ -s $dest ]] || rm -f "$dest"
    return 0
}

# No list readable? Get one copy from upstream, then answer again.
rekordbox_measured_status_with_fetch() {
    local status
    status=$(rekordbox_measurement_status "$1")
    if [[ $status == unknown ]]; then
        fetch_measured_rekordbox_versions
        status=$(rekordbox_measurement_status "$1")
    fi
    printf '%s\n' "$status"
}

# ------------------------------------------------------------------ archive
# The FAQ page is the only index of previous builds. Cached for a week: the
# links change when a release ships, not every day.
rekordbox_faq_cache() {
    printf '%s\n' "$WORK_DIR/rekordbox-faq-v7.html"
}

# Prints the FAQ page HTML. Honours these, in order:
#   RBR_REKORDBOX_FAQ_HTML  a local file (tests use this; never touches net)
#   a cached copy younger than RBR_FAQ_TTL_SECONDS (default 7 days)
#   a fresh download
# Under --dry-run only the first two are used: a dry run makes no requests.
rekordbox_faq_html() {
    local cache ttl age html tmp
    if [[ -n ${RBR_REKORDBOX_FAQ_HTML:-} && -r ${RBR_REKORDBOX_FAQ_HTML:-} ]]; then
        cat "$RBR_REKORDBOX_FAQ_HTML"
        return 0
    fi
    cache=$(rekordbox_faq_cache)
    ttl="${RBR_FAQ_TTL_SECONDS:-604800}"
    if [[ -r $cache ]]; then
        age=$(( $(date +%s) - $(stat -c %Y "$cache" 2>/dev/null || printf 0) ))
        if ((age < ttl)); then
            cat "$cache"
            return 0
        fi
    fi
    ((DRY_RUN)) && return 1
    tmp="$cache.$$"
    if html=$(curl -fsSL --max-time 60 "$RBR_FAQ_URL" 2>/dev/null) && [[ -n $html ]]; then
        ensure_dir "$WORK_DIR"
        printf '%s\n' "$html" >"$tmp" && mv -f "$tmp" "$cache"
        printf '%s\n' "$html"
        return 0
    fi
    rm -f "$tmp"
    # A stale copy beats no copy when the network is down.
    [[ -r $cache ]] && { cat "$cache"; return 0; }
    return 1
}

# Every installer URL the vendor currently points at, as "version url" lines:
# the FAQ archive first, then the download page (the current release). Callers
# normally use rekordbox_release_url; this is exposed for tests and --verify.
rekordbox_release_index() {
    local html
    {
        if html=$(rekordbox_faq_html); then
            printf '%s\n' "$html"
        fi
        if ! ((DRY_RUN)) \
            && html=$(curl -fsSL --max-time 60 "$RBR_DOWNLOAD_URL" 2>/dev/null); then
            printf '%s\n' "$html"
        fi
    } | grep -oE 'https://cdn\.rekordbox\.com/files/[0-9]+/Install_rekordbox_x64_[0-9_]+\.zip' \
      | awk '{
            f = $0; sub(/.*Install_rekordbox_x64_/, "", f); sub(/\.zip$/, "", f);
            gsub(/_/, ".", f);
            if (!(f in seen)) { print f, $0; seen[f] = 1 }
        }'
}

# Prints the URL for an exact version, or nothing when the vendor does not
# list it. Never constructs a CDN path: unlisted versions are genuinely gone.
rekordbox_release_url() {
    local want=$1
    [[ -n $want ]] || return 0
    rekordbox_release_index | awk -v v="$want" '$1 == v { print $2; exit }'
}

# Highest version the vendor currently lists, archive plus download page.
# Empty when nothing could be read (offline, dry run without a cache).
newest_listed_version() {
    rekordbox_release_index | awk '{ print $1 }' | sort -V | tail -1
}

# A cached FAQ page can outlive the links it mentions. Calling this after a
# 403/404 forces the next lookup to re-read the page instead of retrying a URL
# the vendor has already removed.
rekordbox_faq_invalidate() {
    rm -f "$(rekordbox_faq_cache)"
}

# --------------------------------------------------------------- integrity
# SHA256 of the zip we expect for a version, when we have measured it.
#
# 7.2.17 comes from upstream's recipes/rb7.recipe, which was verified against
# a download direct from rekordbox.com.
# 7.2.18 was measured here on 2026-11-12: downloaded from the FAQ link, hash
# compared with the journalled value in upstream docs/investigation/JOURNAL.md.
#
# A version with no pin is not refused: it is downloaded, hashed, and the hash
# is reported so it can be pinned. Refusing unknown hashes would make every
# vendor update a manual code change.
rekordbox_known_sha256() {
    case $1 in
        7.2.17) printf '%s\n' 518fb7d11d0484715420f410d29eb7b406d7c18cfee7bf68fb613321c8b8b181 ;;
        7.2.18) printf '%s\n' b89e36879dcb1dfb34fd245f55a20f993f72d6aed31a21f841a29e125e69a1a3 ;;
        *) return 1 ;;
    esac
}

# Every version this file has a hash for. Keep in step with the case above.
rekordbox_pinned_versions() {
    printf '%s\n' 7.2.17 7.2.18
}

file_sha256() {
    sha256sum "$1" 2>/dev/null | cut -d' ' -f1
}

# Maps a zip's SHA256 back to the version it was measured as. This is how a
# mirror's copy is identified: the filename is untrusted metadata, the hash is
# the identity. Prints nothing and returns 1 for an unknown hash.
rekordbox_version_for_sha256() {
    local sha=$1 v
    [[ -n $sha ]] || return 1
    for v in $(rekordbox_pinned_versions); do
        if [[ $(rekordbox_known_sha256 "$v") == "$sha" ]]; then
            printf '%s\n' "$v"
            return 0
        fi
    done
    return 1
}

# -------------------------------------------------------------- installers
# Where a user-supplied installer may live. lewinfox binds the host cache into
# the container, and this is also where downloads are staged.
rekordbox_installer_dirs() {
    local d
    local -a dirs=()
    for d in \
        "${XDG_CACHE_HOME:-$HOME/.cache}/rekordbox-wine" \
        "$SUPPORT_DIR/state/installers" \
        "${PWD:-$(pwd)}" \
        "${SCRIPT_DIR:-/nonexistent}/artifacts"; do
        [[ -n $d && -d $d ]] && dirs+=("$d")
    done
    ((${#dirs[@]})) && printf '%s\n' "${dirs[@]}"
    return 0
}

# Version string out of an installer filename: Install_rekordbox_x64_7_2_18.exe
rekordbox_installer_version_of() {
    local v
    v=$(basename "$1" | sed -E 's/.*Install_rekordbox_x64_([0-9_]+)\.(exe|zip).*/\1/; s/_/./g')
    [[ $v =~ ^[0-9]+(\.[0-9]+)+$ ]] && printf '%s\n' "$v"
    return 0
}

# Finds a local installer (.exe preferred) for an exact version.
find_cached_installer() {
    local want=$1 under="${1//./_}" d f name
    while IFS= read -r d; do
        for name in "Install_rekordbox_x64_$under.exe" "Install_rekordbox_x64_$under.zip"; do
            [[ -f "$d/$name" ]] && { printf '%s\n' "$d/$name"; return 0; }
        done
    done < <(rekordbox_installer_dirs)
    # A renamed copy still counts: match the version, not just the exact name.
    while IFS= read -r d; do
        for f in "$d"/Install_rekordbox_x64_"${under}"*.exe \
                  "$d"/Install_rekordbox_x64_"${under}"*.zip; do
            [[ -f $f ]] && { printf '%s\n' "$f"; return 0; }
        done
    done < <(rekordbox_installer_dirs)
    return 0
}

# Every installer version present on this machine, one per line.
cached_installer_versions() {
    local d f v
    while IFS= read -r d; do
        for f in "$d"/Install_rekordbox_x64_*.exe "$d"/Install_rekordbox_x64_*.zip; do
            [[ -f $f ]] || continue
            v=$(rekordbox_installer_version_of "$f")
            [[ -n $v ]] && printf '%s\n' "$v"
        done
    done < <(rekordbox_installer_dirs)
    return 0
}

# Downloads folders are scanned for *hash-verified* zips only. A bare .exe is
# not auto-selected from there: its name proves nothing and its hash is not
# pinned, so it stays behind an explicit --rekordbox-exe.
rekordbox_download_dirs() {
    local d
    for d in "${XDG_DOWNLOAD_DIR:-}" "$HOME/Downloads"; do
        [[ -n $d && -d $d ]] && printf '%s\n' "$d"
    done
    return 0
}

# Prints the path of a zip whose SHA256 identifies it as <version>.
find_verified_installer() {
    local want=$1 d f v
    while IFS= read -r d; do
        for f in "$d"/*.zip; do
            [[ -f $f ]] || continue
            case $(basename "$f") in
                *"$want"* | *"${want//./_}"*) ;;
                *) continue ;;
            esac
            v=$(rekordbox_version_for_sha256 "$(file_sha256 "$f")") || continue
            if [[ $v == "$want" ]]; then
                printf '%s\n' "$f"
                return 0
            fi
        done
    done < <({ rekordbox_installer_dirs; rekordbox_download_dirs; } | awk '!seen[$0]++')
    return 0
}

# Extracts the payload .exe from a vendor zip. Prints its path.
unpack_rekordbox_zip() {
    local zip=$1 dest inner
    dest=$(dirname "$zip")
    inner=$(unzip -Z1 "$zip" 2>/dev/null | grep -m1 -E '\.exe$' || true)
    [[ -n $inner ]] || return 1
    unzip -o -q -d "$dest" "$zip" "$inner" >/dev/null 2>&1 || return 1
    printf '%s\n' "$dest/$inner"
}

# prepare_rekordbox_installer <version>
#
# Puts an .exe installer for that version on this machine and records it in
# REKORDBOX_INSTALLER_PATH (a global rather than stdout so the download banner
# and hash report can own the terminal). Returns 1 when the vendor does not
# list the version and nothing local matches.
#
# Order: a local .exe, a local .zip, then the vendor archive. Under --dry-run
# it prints the commands it would run and records the path it would produce.
prepare_rekordbox_installer() {
    local version=$1 under=${1//./_} cache zip exe url expected actual local_hit
    local code_file code listed
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/rekordbox-wine"
    zip="$cache/Install_rekordbox_x64_$under.zip"
    exe="$cache/Install_rekordbox_x64_$under.exe"
    REKORDBOX_INSTALLER_PATH=""

    # ---------------------------------------------------------- already here
    local_hit=$(find_cached_installer "$version")
    if [[ -n $local_hit ]]; then
        case $local_hit in
            *.exe)
                REKORDBOX_INSTALLER_PATH=$local_hit
                return 0
                ;;
            *.zip)
                expected=$(rekordbox_known_sha256 "$version" || true)
                actual=$(file_sha256 "$local_hit")
                if [[ -n $expected && $actual != "$expected" ]]; then
                    warn "$(basename "$local_hit") does not match the pinned SHA256 for $version; ignoring it" >&2
                    local_hit=""
                fi
                ;;
        esac
        if [[ -n $local_hit && $local_hit == *.zip ]]; then
            note "unpacking $(basename "$local_hit")" >&2
            if ((DRY_RUN)); then
                printf '%s+%s unzip -o %q %q\n' "$C_DIM" "$C_RESET" "$local_hit" '*.exe'
                REKORDBOX_INSTALLER_PATH="$(dirname "$local_hit")/Install_rekordbox_x64_$under.exe"
                return 0
            fi
            if exe=$(unpack_rekordbox_zip "$local_hit"); then
                REKORDBOX_INSTALLER_PATH=$exe
                return 0
            fi
            warn "$(basename "$local_hit") could not be unpacked; downloading again" >&2
        fi
    fi

    # ------------------------------------------------- a verified local zip
    # A mirror may name the file anything; the SHA256 is what identifies it.
    local_hit=$(find_verified_installer "$version")
    if [[ -n $local_hit ]]; then
        note "using hash-verified $(basename "$local_hit")" >&2
        if ((DRY_RUN)); then
            printf '%s+%s unzip -o %q %q\n' "$C_DIM" "$C_RESET" "$local_hit" '*.exe'
            REKORDBOX_INSTALLER_PATH="$(dirname "$local_hit")/Install_rekordbox_x64_$under.exe"
            return 0
        fi
        if exe=$(unpack_rekordbox_zip "$local_hit"); then
            REKORDBOX_INSTALLER_PATH=$exe
            return 0
        fi
        warn "$(basename "$local_hit") could not be unpacked; downloading again" >&2
    fi

    # ------------------------------------------------------------- the URL
    url=$(rekordbox_release_url "$version")

    if ((DRY_RUN)); then
        # No request is made here, so the URL is only known when a recent FAQ
        # cache exists. Say where it would come from either way.
        if [[ -z $url ]]; then
            printf '%s+%s curl -fsSL %q > %q\n' \
                "$C_DIM" "$C_RESET" "$RBR_FAQ_URL" "$(rekordbox_faq_cache)"
            url="<Install_rekordbox_x64_$under.zip from $RBR_FAQ_URL>"
        fi
        printf '%s+%s curl -fL %q -o %q\n' "$C_DIM" "$C_RESET" "$url" "$zip"
        printf '%s+%s unzip -o %q %q\n' "$C_DIM" "$C_RESET" "$zip" '*.exe'
        REKORDBOX_INSTALLER_PATH=$exe
        return 0
    fi

    if [[ -z $url ]]; then
        note "the vendor's ver. 7 FAQ and download page do not list rekordbox $version" >&2
        listed=$(newest_listed_version)
        if [[ -n $listed ]]; then
            note "the archive currently lists: $listed" >&2
        else
            note "the FAQ archive is at $RBR_FAQ_URL#faq-q700017" >&2
        fi
        return 1
    fi

    ensure_dir "$cache"
    expected=$(rekordbox_known_sha256 "$version" || true)

    # A previous download that still matches its pin needs no second fetch.
    if [[ -f $zip && -n $expected ]] \
        && [[ $(file_sha256 "$zip") == "$expected" ]]; then
        pass "already downloaded: $zip" >&2
    else
        hdr "Downloading rekordbox $version"
        info "Source: $url" >&2
        info "Size:   about 660 MB. This is the slow part; it resumes if interrupted." >&2
        code_file="$cache/.http-code.$$"
        if ! run curl -fL --retry 3 --retry-delay 2 --progress-bar -C - \
            -w '%{http_code}' -o "$zip" "$url" >"$code_file"; then
            code=$(cat "$code_file" 2>/dev/null || true)
            rm -f "$zip" "$code_file"
            case $code in
                403 | 404)
                    rekordbox_faq_invalidate
                    note "the vendor no longer serves rekordbox $version (HTTP $code)" >&2
                    listed=$(newest_listed_version)
                    [[ -n $listed ]] && note "the archive currently lists: $listed" >&2
                    ;;
                000 | "")
                    note "could not reach the vendor archive for rekordbox $version" >&2
                    note "check the network, or supply the installer yourself" >&2
                    ;;
                *)
                    note "downloading rekordbox $version failed (HTTP $code)" >&2
                    ;;
            esac
            return 1
        fi
        rm -f "$code_file"
    fi

    actual=$(file_sha256 "$zip")
    if [[ -n $expected && $actual != "$expected" ]]; then
        rm -f "$zip"
        die "rekordbox $version downloaded with the wrong SHA256
       expected $expected
       got      $actual
       The file was deleted. This is either a corrupted download or the vendor
       replaced the build; try again, and pin the new hash only after checking."
    fi
    if [[ -n $expected ]]; then
        pass "SHA256 matches the pinned value for $version" >&2
    else
        warn "no pinned SHA256 for rekordbox $version; recording the one received" >&2
        note "  $actual  $(basename "$zip")" >&2
        note "Add it to rekordbox_known_sha256() in lib/rekordbox-version.sh to pin it." >&2
    fi

    if ! exe=$(unpack_rekordbox_zip "$zip"); then
        die "could not find or unpack the .exe inside $(basename "$zip")"
    fi
    REKORDBOX_INSTALLER_PATH=$exe
    return 0
}

# Printed whenever the vendor stops serving the requested measured build.
# Deliberately concrete: users otherwise assume the project is broken.
rekordbox_supply_own_hint() {
    local version=$1 under=${1//./_} expected cache cmd
    expected=$(rekordbox_known_sha256 "$version" || true)
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/rekordbox-wine"
    cmd="${SUPPORT_DIR:-.}/install.sh"
    note "Supply rekordbox $version yourself (this project does not redistribute it):"
    note "  expected file: Install_rekordbox_x64_$under.zip"
    if [[ -n $expected ]]; then
        note "  SHA256:        $expected"
    else
        note "  SHA256:        no pin recorded; the received hash will be printed"
    fi
    note "  place it in:   $cache/"
    note "  or point at it: $cmd --install-rekordbox --rekordbox-exe /path/to/file.zip"
    note "  verify it:     sha256sum /path/to/file.zip"
    note "A zip is identified by its SHA256, so the filename does not have to match."
}

# Version of a local installer: the SHA256 when it is a zip we have a pin for,
# otherwise whatever the filename says. This is what lets a mirror's
# differently-named copy be recognised.
installer_file_version() {
    local file=$1 v
    if [[ $file == *.zip ]]; then
        v=$(rekordbox_version_for_sha256 "$(file_sha256 "$file")") \
            && { printf '%s\n' "$v"; return 0; }
    fi
    v=$(rekordbox_installer_version_of "$file")
    [[ -n $v ]] && printf '%s\n' "$v"
}

# Opens a graphical file picker when one exists, otherwise asks for a path.
# Called only from an interactive run: --non-interactive never gets here.
pick_installer_file() {
    if [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
        if command -v zenity >/dev/null 2>&1; then
            zenity --file-selection --title="Select the rekordbox installer" \
                --filename="$HOME/Downloads/" \
                --file-filter="rekordbox installer (zip or exe) | *.zip *.exe" 2>/dev/null
            return
        fi
        if command -v kdialog >/dev/null 2>&1; then
            kdialog --getopenfilename "$HOME/Downloads" '*.zip *.exe|rekordbox installer' 2>/dev/null
            return
        fi
        if command -v yad >/dev/null 2>&1; then
            yad --file --title="Select the rekordbox installer" \
                --filename="$HOME/Downloads/" --file-filter='*.zip *.exe' 2>/dev/null
            return
        fi
    fi
    ask_value "Path to the rekordbox installer (.zip or .exe)" ""
}

# Validates a chosen file and prints the version it really is. A zip must match
# its pin: a mirror copy is fine, a tampered copy is not.
stage_installer_file() {
    local file=$1 requested=$2 v actual expected
    [[ -f $file ]] || { warn "not a file: $file"; return 1; }
    case $file in
        *.zip | *.exe) ;;
        *) warn "expected a .zip or .exe, got $(basename "$file")"; return 1 ;;
    esac

    v=$(installer_file_version "$file")
    if [[ -z $v ]]; then
        warn "cannot identify a rekordbox version in $(basename "$file")"
        note "A zip with a pinned SHA256 is identified by its hash; otherwise the"
        note "filename must contain the version, e.g. Install_rekordbox_x64_7_2_18.zip."
        note "Renaming a mirror's copy to that pattern is enough."
        return 1
    fi

    if [[ $file == *.zip ]]; then
        actual=$(file_sha256 "$file")
        expected=$(rekordbox_known_sha256 "$v" || true)
        if [[ -n $expected && $actual != "$expected" ]]; then
            warn "SHA256 does not match the pinned value for rekordbox $v; refusing it"
            note "  expected $expected"
            note "  got      $actual"
            return 1
        fi
        if [[ -z $expected ]]; then
            warn "no pinned SHA256 for rekordbox $v, so this zip cannot be verified"
        fi
    fi

    if [[ -n $requested && $v != "$requested" ]]; then
        ask_yes_no "The file is rekordbox $v, not $requested. Use it anyway?" n \
            || return 1
    fi
    printf '%s\n' "$v"
}

# Prints the .exe path for a validated file (unpacking a zip if needed).
stage_installer_exe() {
    local file=$1
    if [[ $file == *.zip ]]; then
        unpack_rekordbox_zip "$file"
    else
        printf '%s\n' "$file"
    fi
}

# ---------------------------------------------------------------- installed
# Version of the rekordbox currently in the prefix, e.g. "7.2.18".
installed_rekordbox_version() {
    local exe
    exe=$(rekordbox_exe_path)
    [[ -n $exe ]] || return 0
    basename "$(dirname "$exe")" | sed 's/^rekordbox //'
}

# --------------------------------------------------------------- container
# Maps a host path inside lewinfox's cache to the path inside the container,
# which bind-mounts it at /home/dj/.cache. Returns 1 for anything else, so the
# caller copies the file into the cache first.
container_installer_path() {
    local host_path=$1 cache
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/rekordbox-wine"
    if [[ $host_path == "$cache"/* ]]; then
        printf '/home/dj/.cache/rekordbox-wine/%s\n' "${host_path#"$cache"/}"
        return 0
    fi
    return 1
}

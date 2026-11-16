#!/usr/bin/env bash
# shellcheck shell=bash
# Debian/Ubuntu backend: build MrNorm's .deb from the pinned release tag.

[[ -n ${_RBR_BACKEND_DEBIAN_SH:-} ]] && return 0
_RBR_BACKEND_DEBIAN_SH=1

is_debian_installed() {
    dpkg-query -W -f='${Status}' rekordbox-wine 2>/dev/null \
        | grep -q 'install ok installed'
}

debian_explicit_build_deps() {
    sudo_run apt-get install -y \
        build-essential dpkg-dev fakeroot debhelper devscripts equivs \
        python3 curl flex bison autoconf perl \
        gcc-mingw-w64-x86-64 gcc-mingw-w64-i686 \
        libx11-dev libxext-dev libxrandr-dev libxcomposite-dev \
        libxfixes-dev libxi-dev libxcursor-dev libxinerama-dev \
        libxrender-dev libxxf86vm-dev libxkbcommon-dev libwayland-dev \
        libasound2-dev libpulse-dev libdbus-1-dev libfreetype-dev \
        libfontconfig-dev libgnutls28-dev libusb-1.0-0-dev libudev-dev \
        libpcap-dev libgl-dev libegl-dev libvulkan-dev \
        libgstreamer-plugins-base1.0-dev
}

debian_install_build_deps() {
    local control="$1"
    note "Installing build dependencies (the Wine build is large)."
    sudo_run apt-get update
    sudo_run apt-get install -y build-essential dpkg-dev fakeroot debhelper devscripts equivs

    if ((DRY_RUN)); then
        printf '%s+%s cd %q && sudo mk-build-deps --install --remove --tool %q %q\n' \
            "$C_DIM" "$C_RESET" "$WORK_DIR" "apt-get -y --no-install-recommends" "$control"
        return 0
    fi

    if (
        cd "$WORK_DIR" || exit 1
        sudo_run mk-build-deps --install --remove \
            --tool 'apt-get -y --no-install-recommends' "$control"
    ); then
        return 0
    fi

    warn "mk-build-deps failed; falling back to the explicit dependency list"
    debian_explicit_build_deps
}

run_debian_backend() {
    hdr "Debian/Ubuntu backend"
    local ref src dist deb
    ref=$(resolve_mrnorm_ref)
    REF_USED=$ref
    src="$WORK_DIR/upstream/rekordbox-wine"
    dist="$WORK_DIR/dist/debian"

    note "Upstream ref: $ref"
    clone_repo "$MRNORM_REPO" "$src" "$ref"
    debian_install_build_deps "$src/packaging/debian/control"

    if ((DRY_RUN)); then
        printf '%s+%s cd %q\n' "$C_DIM" "$C_RESET" "$src"
        run_long "Building the rekordbox-wine .deb" "dry run" \
            -- ./packaging/build-deb.sh "$dist"
        printf '%s+%s sudo apt-get install -y %q/rekordbox-wine_*.deb\n' \
            "$C_DIM" "$C_RESET" "$dist"
        return 0
    fi

    # DH_VERBOSE makes debhelper narrate each step instead of going quiet for
    # minutes; the Wine compile itself is still the slow part.
    DH_VERBOSE=1
    export DH_VERBOSE
    (
        cd "$src" || exit 1
        run_long "Building the rekordbox-wine .deb" \
            "compiles the pinned Wine and patches: 20-60 minutes, mostly silent" \
            -- ./packaging/build-deb.sh "$dist"
    )

    deb=$(find "$dist" -maxdepth 1 -name 'rekordbox-wine_*.deb' -print -quit 2>/dev/null || true)
    [[ -n $deb ]] || die "the Debian build finished but no rekordbox-wine_*.deb was found in $dist"
    sudo_run apt-get install -y "$deb"
}

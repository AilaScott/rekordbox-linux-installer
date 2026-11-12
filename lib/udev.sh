#!/usr/bin/env bash
# shellcheck shell=bash
# Controller access. The only code here that writes outside $HOME, and only
# through sudo.
#
# The 60- prefix is load-bearing. systemd consumes TAG+="uaccess" in
# 73-seat-late.rules; a rule numbered above 73 parses cleanly, applies nothing,
# and leaves the device root-only. Upstream found this the hard way.

[[ -n ${_RBR_UDEV_SH:-} ]] && return 0
_RBR_UDEV_SH=1

VID_PID_RE='^[0-9a-fA-F]{4}:[0-9a-fA-F]{4}$'

# Overridable so the tests can point at a temporary rules directory.
if [[ -z ${UDEV_RULE_DIRS+x} ]]; then
    UDEV_RULE_DIRS=(/etc/udev/rules.d /usr/lib/udev/rules.d /run/udev/rules.d)
fi

valid_vid_pid() {
    [[ $1 =~ $VID_PID_RE ]]
}

# Prints the first rule file with a line that grants a hidraw node for this
# vendor. A line with idVendor and no idProduct is vendor-wide; a line that also
# names a product covers only that product. Comments are ignored.
find_covering_rule() {
    local vid=${1,,} pid=${2:-}
    local dir file line
    shopt -s nocasematch
    for dir in "${UDEV_RULE_DIRS[@]}"; do
        [[ -d $dir ]] || continue
        for file in "$dir"/*.rules; do
            [[ -e $file ]] || continue
            while IFS= read -r line; do
                [[ $line == \#* ]] && continue
                [[ $line == *hidraw* ]] || continue
                [[ $line == *idVendor*\"$vid\"* ]] || continue
                if [[ $line != *idProduct* ]]; then
                    shopt -u nocasematch
                    printf '%s\n' "$file"
                    return 0
                fi
                if [[ -n $pid && $line == *idProduct*\"$pid\"* ]]; then
                    shopt -u nocasematch
                    printf '%s\n' "$file"
                    return 0
                fi
            done <"$file"
        done
    done
    shopt -u nocasematch
    return 1
}

# Prompts only when there is a terminal. The default is no controller, not a
# hardcoded DDJ-400 PID.
resolve_controller_vid_pid() {
    if [[ -n $CONTROLLER_VID_PID ]]; then
        if ! valid_vid_pid "$CONTROLLER_VID_PID"; then
            die "--controller-vid-pid must look like 2b73:0045 (four hex digits, colon, four hex digits)"
        fi
        CONTROLLER_VID_PID=${CONTROLLER_VID_PID,,}
        return 0
    fi

    ((NON_INTERACTIVE)) && return 0
    [[ -t 0 ]] || return 0

    local detected answer
    detected=$(lsusb 2>/dev/null \
        | sed -n 's/.*ID \([0-9a-fA-F]\{4\}\):\([0-9a-fA-F]\{4\}\).*/\1:\2/p' \
        | grep -i '^2b73:' \
        | head -1 || true)

    printf '\n'
    note "Controller setup is optional; it can be done later with --repair."
    if [[ -n $detected ]]; then
        note "Detected a Pioneer/AlphaTheta device at $detected."
    else
        note "Plug the controller in now if you have one, then run:"
        note "  lsusb | grep -i pioneer"
    fi
    answer=$(ask_value "Controller VID:PID (blank to skip)" "$detected")
    if [[ -z $answer ]]; then
        note "Skipping the per-device rule; upstream's vendor rule still applies to 2b73 devices."
        return 0
    fi
    if ! valid_vid_pid "$answer"; then
        warn "Ignoring '$answer': expected VID:PID, e.g. 2b73:0045"
        return 0
    fi
    CONTROLLER_VID_PID=${answer,,}
}

reload_udev_rules() {
    if ! command -v udevadm >/dev/null 2>&1; then
        warn "udevadm not found; reload the rules after the next boot"
        return 0
    fi
    sudo_run udevadm control --reload-rules
    sudo_run udevadm trigger --subsystem-match=hidraw
}

# Installs the vendor-wide Pioneer rule the Docker path needs. Native packages
# already ship it in /usr/lib/udev/rules.d.
install_pioneer_vendor_rule() {
    local existing content path
    if existing=$(find_covering_rule 2b73); then
        pass "Pioneer/AlphaTheta hidraw access already granted by $existing"
        return 0
    fi

    path="/etc/udev/rules.d/60-pioneer-ddj.rules"
    content=$(<"$TEMPLATE_DIR/60-rekordbox-vendor.rules.in")
    content=${content//__VID__/2b73}
    install_root_file "$path" "$content"
    if ((DRY_RUN)); then
        pass "would install $path"
        return 0
    fi
    if [[ -f $path ]]; then
        reload_udev_rules
    fi
}

install_controller_rule() {
    hdr "Controller access"

    local vid pid existing content path name
    if [[ -z $CONTROLLER_VID_PID ]]; then
        if existing=$(find_covering_rule 2b73); then
            pass "no VID:PID configured; $existing already covers Pioneer/AlphaTheta controllers"
        else
            warn "no controller VID:PID configured and no Pioneer vendor rule found"
            note "Pioneer/AlphaTheta devices use vendor 2b73; pass --controller-vid-pid to add a rule."
        fi
        return 0
    fi

    vid=${CONTROLLER_VID_PID%%:*}
    pid=${CONTROLLER_VID_PID##*:}

    if existing=$(find_covering_rule "$vid" "$pid"); then
        pass "$CONTROLLER_VID_PID is already covered by $existing"
        return 0
    fi

    name="60-rekordbox-controller-$vid-$pid.rules"
    path="/etc/udev/rules.d/$name"
    content=$(<"$TEMPLATE_DIR/60-rekordbox-controller.rules.in")
    content=${content//__VID__/$vid}
    content=${content//__PID__/$pid}

    install_root_file "$path" "$content"
    if ((DRY_RUN)); then
        pass "would install $path; replug the controller once"
        return 0
    fi
    if [[ -f $path ]]; then
        reload_udev_rules
        pass "installed $path; replug the controller once"
    else
        warn "controller rule was not created at $path"
    fi
}

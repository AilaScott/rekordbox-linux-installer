#!/usr/bin/env bash
# shellcheck shell=bash
# Device access: the controller's HID node and the FAT32 USB sticks Wine must
# read. The only code here that writes outside $HOME, and only through sudo.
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
            [[ -e $file && -r $file ]] || continue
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

# Prompts only when there is a terminal and the device is not already covered.
# The default is no per-device rule, not a hardcoded DDJ-400 PID.
resolve_controller_vid_pid() {
    local detected answer
    if [[ -n $CONTROLLER_VID_PID ]]; then
        if ! valid_vid_pid "$CONTROLLER_VID_PID"; then
            die "--controller-vid-pid must look like 2b73:0045 (four hex digits, colon, four hex digits)"
        fi
        CONTROLLER_VID_PID=${CONTROLLER_VID_PID,,}
        return 0
    fi

    # The package ships a vendor-wide rule for 2b73, which covers the FLX4 and
    # every other Pioneer/AlphaTheta controller. Asking for a VID:PID would only
    # add a redundant device-specific rule.
    if find_covering_rule 2b73 >/dev/null 2>&1; then
        return 0
    fi

    ((NON_INTERACTIVE)) && return 0
    [[ -t 0 ]] || return 0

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
    local subsystem=${1:-hidraw}
    if ! command -v udevadm >/dev/null 2>&1; then
        warn "udevadm not found; reload the rules after the next boot"
        return 0
    fi
    sudo_run udevadm control --reload-rules
    sudo_run udevadm trigger --subsystem-match="$subsystem"
}

# ----------------------------------------------------------------- USB sticks
# Wine's mountmgr runs as the desktop user and opens the partition to read the
# FAT boot sector. udisks grants the seat user access to the mounted filesystem,
# not to the block device, so mountmgr's open() fails, Wine reports the volume
# as NTFS with serial 0000-0000, and rekordbox marks the stick inaccessible
# (upstream issue #6). This rule grants the same user read access to FAT32
# partitions on USB buses, and nothing else.

# Prints every block device as "name<TAB>fstype<TAB>tran<TAB>rm". lsblk -P is
# what keeps the columns aligned: plain -o output drops an empty TRAN field, so
# a stick's partition row shifts RM into the TRAN position and every test that
# reads $3/$4 silently misses it.
lsblk_table() {
    command -v lsblk >/dev/null 2>&1 || return 0
    lsblk -P -n -o NAME,FSTYPE,TRAN,RM 2>/dev/null | awk '
        {
            name = fs = tran = rm = ""
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^NAME=/) name = substr($i, 6)
                else if ($i ~ /^FSTYPE=/) fs = substr($i, 8)
                else if ($i ~ /^TRAN=/) tran = substr($i, 6)
                else if ($i ~ /^RM=/) rm = substr($i, 4)
            }
            gsub(/"/, "", name); gsub(/"/, "", fs)
            gsub(/"/, "", tran); gsub(/"/, "", rm)
            if (name != "") printf "%s\t%s\t%s\t%s\n", name, fs, tran, rm
        }'
}

# Prints the FAT32 partitions on a USB bus, one kernel name per line. lsblk
# reports TRAN only on the parent disk, but RM is inherited by its partitions,
# so the removable flag is what identifies a stick's partitions.
usb_vfat_partitions() {
    lsblk_table | awk -F'\t' '$2 == "vfat" && ($3 == "usb" || $4 == "1") { print $1 }'
}

# Prints the first rule file that already grants uaccess on vfat block devices,
# so a distribution rule makes writing ours unnecessary. Comments are ignored.
find_usb_access_rule() {
    local dir file line
    for dir in "${UDEV_RULE_DIRS[@]}"; do
        [[ -d $dir ]] || continue
        for file in "$dir"/*.rules; do
            [[ -e $file && -r $file ]] || continue
            while IFS= read -r line; do
                [[ $line == \#* ]] && continue
                [[ $line == *uaccess* ]] || continue
                [[ $line == *SUBSYSTEM*\"block\"* ]] || continue
                [[ $line == *vfat* ]] || continue
                printf '%s\n' "$file"
                return 0
            done <"$file"
        done
    done
    return 1
}

install_usb_access_rule() {
    hdr "USB stick access"

    local existing content path
    if ((NO_USB_ACCESS)); then
        note "skipped at your request; Wine may then report FAT32 sticks as NTFS"
        note "and rekordbox will show them as inaccessible. Re-run --repair to add it."
        return 0
    fi

    if existing=$(find_usb_access_rule); then
        pass "FAT32 USB access is already granted by $existing"
        return 0
    fi

    path=/etc/udev/rules.d/60-rekordbox-usb-access.rules
    content=$(<"$TEMPLATE_DIR/60-rekordbox-usb-access.rules.in")
    install_root_file "$path" "$content"
    if ((DRY_RUN)); then
        pass "would install $path"
        return 0
    fi
    if [[ -f $path ]]; then
        reload_udev_rules block
        pass "installed $path; replug an attached stick once"
    else
        warn "USB access rule was not created at $path"
    fi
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

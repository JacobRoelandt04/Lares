#!/bin/sh
# hardware_names.sh -- the raw words this machine's parts are called by: machine.py (`lares doctor`) runs it.
#
#   hardware_names.sh [the sysfs root [cpuinfo [a directory that may hold pci.ids and usb.ids ...]]]
#
# Lines: `cpu TAB name`, `board TAB name`, `gpu TAB pci TAB vendor TAB name`, `wifi TAB bus:vendor:device TAB maker TAB name TAB the card's own name`.
# sysfs has the numbers only; the names are in the lists every distribution ships (hwdata, or pciutils' and usbutils' own). Reading an id from
# sysfs never wakes a sleeping card. HardwareNames.js (the shell) makes the short names of them.
sys=${1:-/sys} cpuinfo=${2:-/proc/cpuinfo}
if [ $# -lt 2 ]; then set --; else shift 2; fi
if [ $# -eq 0 ]; then       # hwdata's folder and pciutils' own, under every data folder (NixOS has nothing in /usr/share)
    IFS=:
    for d in /usr/share ${XDG_DATA_DIRS:-} /run/current-system/sw/share; do set -- "$@" "$d/hwdata" "$d/misc"; done
    unset IFS
fi
list() { ids=$1; shift; for d in "$@"; do [ -r "$d/$ids" ] && { echo "$d/$ids"; return; }; done; }
pci=$(list pci.ids "$@") usb=$(list usb.ids "$@")
hex() { v=$(cat "$1" 2> /dev/null); echo "${v#0x}"; }
# look <list> <maker> <device> <"subvendor subdevice">: the maker's line, the device's under it, and the line of one card of it
look() {
    [ -n "$1" ] || { printf '\t\t'; return; }
    awk -v v="$2" -v d="$3" -v s="$4" '
        /^[0-9a-f][0-9a-f][0-9a-f][0-9a-f] /  { if (in_v) exit; if ($1 == v) { in_v = 1; mk = substr($0, 7) } next }
        in_v && /^\t[0-9a-f]/  { if (in_d) exit; if ($1 == d) { in_d = 1; nm = substr($0, 8) } next }
        in_d && /^\t\t[0-9a-f]/  { if (s != "" && index($0, "\t\t" s "  ") == 1) sb = substr($0, 14) }
        END { printf "%s\t%s\t%s", mk, nm, sb }' "$1"
}
printf 'cpu\t%s\n' "$(sed -n 's/^model name[[:space:]]*: //p' "$cpuinfo" 2> /dev/null | head -n 1)"
printf 'board\t%s\n' "$(cat "$sys/class/dmi/id/board_name" 2> /dev/null)"
for d in "$sys"/bus/pci/devices/*; do
    case $(cat "$d/class" 2> /dev/null) in 0x03*) ;; *) continue ;; esac
    printf 'gpu\t%s\t%s\t%s\n' "${d##*/}" "$(hex "$d/vendor")" "$(look "$pci" "$(hex "$d/vendor")" "$(hex "$d/device")" "" | cut -f 2)"
done
for w in "$sys"/class/net/*/phy80211; do
    [ -e "$w" ] || continue
    d=${w%/phy80211}/device
    if [ -r "$d/vendor" ] && [ -r "$d/device" ]; then
        printf 'wifi\tpci:%s:%s\t%s\n' "$(hex "$d/vendor")" "$(hex "$d/device")" \
            "$(look "$pci" "$(hex "$d/vendor")" "$(hex "$d/device")" "$(hex "$d/subsystem_vendor") $(hex "$d/subsystem_device")")"
    elif [ -r "$d/../idVendor" ]; then
        printf 'wifi\tusb:%s:%s\t%s\n' "$(hex "$d/../idVendor")" "$(hex "$d/../idProduct")" "$(look "$usb" "$(hex "$d/../idVendor")" "$(hex "$d/../idProduct")" "")"
    fi
    break
done
exit 0

#!/bin/sh
# system_place.sh -- the city the system's time zone is called after, as tzdata lists it (SystemPlace.qml runs it):
#
#   system_place.sh [another root]        BE TAB +5050+00420 TAB Europe/Brussels
#
# Nothing when the zone is no city's: UTC, one that was never set.
root=${1:-}
data=${TZDIR:-$root/usr/share/zoneinfo}
[ -e "$data/zone.tab" ] || data=$root/etc/zoneinfo      # NixOS
zone=${TZ:-}
zone=${zone#:}
# one step of the link, no more: a zone may itself be a link to its neighbour (Amsterdam to Brussels)
[ -n "$zone" ] || zone=$(readlink "$root/etc/localtime") || zone=$(cat "$root/etc/timezone" 2> /dev/null)
zone=${zone##*/zoneinfo/}
zone=${zone#posix/}
zone=${zone#right/}
# an old name (US/Eastern) is in no table: tzdata.zi says which one it stands for
cat "$data/tzdata.zi" "$data/zone.tab" 2> /dev/null | awk -v zone="$zone" '
    $1 == "L" && $3 == zone { now = $2 }
    $2 ~ /^[+-][0-9]+[+-][0-9]+$/ && ($3 == zone || $3 == now) { line[$3] = $1 "\t" $2 "\t" $3 }
    END { if (zone in line) print line[zone]; else if (now in line) print line[now] }'

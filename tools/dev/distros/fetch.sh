# shellcheck shell=bash
# fetch.sh -- inside a container of tools/dev/distros.sh: `fetch <command...>` runs it again for as long as only the network fails. The package managers
# keep what they have fetched, so each try goes on where the last one broke off. Anything else that fails is said at once.
fetch() {
    local log rc n
    log=$(mktemp)
    for n in $(seq "${FETCH_TRIES:-30}"); do
        "$@" 2>&1 < /dev/null | tee "$log"; rc=${PIPESTATUS[0]}
        [ "$rc" != 0 ] || break
        grep -qiE "timed? ?out|too slow|resolv(e|ing) (host|.*: )|could not resolve|temporary failure|unable to connect|connection (refused|reset|failed|was)|network is unreachable|failed (to )?(fetch|retriev|download)|(cannot|unable to) download|download.*(failed|error)|curl error|\(curl|error in the http2|transferred a partial|unexpected eof|no route to host" "$log" || break
        echo "fetch: the network, try $n"; sleep "${FETCH_REST:-20}"
    done
    rm -f "$log"; return "$rc"
}

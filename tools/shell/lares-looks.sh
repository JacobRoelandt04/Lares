# shellcheck shell=bash disable=SC2154   # sourced by `lares`, whose paths and steps it uses
# lares-looks.sh -- `lares looks`: what the Save of a mockup keeps beside your config (config/looks.json, tools/lib/looks.py), and the shell
# that wears it. A deploy lays the values over the copy it makes (THE SNAPSHOTS in `lares`); the source is never written, but by `ship`.

looks_apply() {   # looks_apply <force>: the deployed commit again, with your looks as they are now
    local cur sha
    cur=$(deployed_current_rev)
    if [ -z "$cur" ]; then say "looks: nothing is deployed yet: the first 'lares deploy' takes them"; return 0; fi
    sha=$(commit_of "$cur") || die "looks: $REPO has no commit ${cur:0:9}, which is the deployed one: 'lares deploy' takes your looks and a commit it has"
    if [ "$(copy_name "$sha")" = "$cur" ]; then say "looks: the shell wears them already"; return 0; fi
    redeploy_cmd "$sha" "$1" looks "saved, but"
}

looks_cmd() {
    local sub=${1:-show} force=0 a rest=()
    [ "$#" -eq 0 ] || shift
    for a in "$@"; do case $a in --force) force=1 ;; *) rest+=("$a") ;; esac; done
    case $sub in
        show) [ "${#rest[@]}" -eq 0 ] || usage_error "looks"
            a=$(looks_py show "$DEPLOY_DIR/current/.looks.json") || exit 1
            if [ -n "$a" ]; then printf '%s\n' "$a"; else echo "nothing is kept in $LARES_CONFIG_DIR/config/looks.json: every look is Lares's own"; fi ;;
        apply) [ "${#rest[@]}" -eq 0 ] || usage_error "looks apply [--force]"
            looks_apply "$force" ;;
        drop) [ "${#rest[@]}" -gt 0 ] || usage_error "looks drop MODULE... [--force]"
            looks_py drop "${rest[@]}" || exit 1
            looks_apply "$force" ;;
        ship) case "${#rest[@]} ${rest[1]:-}" in "1 "|"2 --dry-run") ;; *) usage_error "looks ship MODULE [--dry-run]" ;; esac
            python3 -B "$REPO/tools/dev/mockup_promote.py" ship "${rest[@]}" --root "$REPO" --looks "$LARES_CONFIG_DIR/config/looks.json" --lares "$SELF" ;;
        *) usage_error "looks [apply | drop MODULE... | ship MODULE [--dry-run]]" ;;
    esac
}

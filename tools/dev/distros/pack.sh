# shellcheck shell=bash
# Sourced by tools/dev/distros.sh and tools/dev/login_vm.sh, in the repository's root.
pack() {   # pack <out.tar> [tree]: the public copy, what the repository holds without the paths that are never published; `tree`: as the folder is now, not HEAD
    local skip=() p
    while read -r p; do case $p in ""|"#"*) ;; *) skip+=(":(exclude)${p%/}") ;; esac; done < tools/publish/exclude.txt
    if [ "${2:-}" = tree ]; then
        git ls-files -z -co --exclude-standard -- . "${skip[@]}" | while IFS= read -r -d '' p; do [ -e "$p" ] && printf '%s\0' "$p"; done \
            | tar --null -T - -cf "$1"
    else git archive --format=tar -o "$1" HEAD -- . "${skip[@]}"; fi
}

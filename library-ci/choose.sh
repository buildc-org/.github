#!/bin/bash
# Writes this leg's component list to NAMES. It writes the list of each alternative image n to NAMES.n.
# Prints build=true or build=false for the step output.
set -euo pipefail

: "${IMAGE:?choose: IMAGE is unset}" "${BASE:?choose: BASE is unset}" "${NAMES:?choose: NAMES is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

write_image_lists() {
    local split
    split="$(closure --split "$BASE" "$@")"
    [ -z "$split" ] || awk -v n="$NAMES" '{ print $2 > ($1 == 0 ? n : n "." $1) }' <<< "$split"
}

: > "$NAMES"
build=true
case "$IMAGE" in
    collection | check)
        [ "$IMAGE" = collection ] || build=false
        every="$(closure --features)"
        mapfile -t names <<< "$every"
        write_image_lists "${names[@]}"
        ;;
    bootc)
        dir=apt
        [ "$FAMILY" = rhel ] && dir=rhel
        closure "$BASE" "bootc-base/$dir" > "$NAMES"
        ;;
    hardening-ci)
        "$tools/hardening-set.sh" "$BASE" > "$NAMES"
        ;;
    changed)
        : "${FROM:?choose: FROM is unset}"
        chosen="$(selected "$BASE")"
        changed_components="$(owned)"
        base_component="$(closure --base "$BASE")"
        if [ -z "$chosen" ] && ! grep -qxF "$base_component" <<< "$changed_components"; then
            build=false
        fi
        names=()
        [ -z "$chosen" ] || mapfile -t names <<< "$chosen"
        closed="$(closure "$BASE" ${names[@]+"${names[@]}"})"
        names=()
        [ -z "$closed" ] || mapfile -t names <<< "$closed"
        write_image_lists ${names[@]+"${names[@]}"}
        ;;
    *)
        echo "choose: no leg is named ${IMAGE}" >&2
        exit 1
        ;;
esac
for file in "$NAMES" "$NAMES".[0-9]*; do
    [ -e "$file" ] || continue
    echo "::notice::$(wc -l < "$file") components in ${IMAGE}${file#"$NAMES"}" >&2
    cat "$file" >&2
done
echo "build=${build}"

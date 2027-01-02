#!/bin/bash
# Usage: plugin-images.sh [<plugin folder>...]
# Prints a JSON list of the images that the named plugin folders build.
# Without a folder it lists every plugin folder that builds an image.
set -euo pipefail

: "${REGISTRY:?plugin-images: REGISTRY is unset}"

run_field() {
    awk -v key="$2" '/^run \{/{r=1} r&&/^\}/{r=0} r&&$1==key{gsub(/"/,"",$2);print $2}' "$1/plugin.kdl"
}

images='[]'
add() {
    local dir="$1" ref="$2" entry="$3"
    local repo="${ref%:*}"
    local tag="${ref##*:}"
    local name="${repo##*/}"
    # The publish workflow pushes to the registry path and promotes by tag.
    # A reference needs both a registry path and a tag to be released.
    if [ "$repo" != "${REGISTRY}/${name}" ] || [ "$tag" = "$ref" ]; then
        echo "::error file=${dir}/plugin.kdl::${ref} is not ${REGISTRY}/<name>:<tag>" >&2
        exit 1
    fi
    images="$(jq -c --arg dir "$dir" --arg name "$name" --arg tag "$tag" --arg entry "$entry" \
        '. + [{dir: $dir, name: $name, tag: $tag, entry: $entry}]' <<< "$images")"
}

if [ "$#" -eq 0 ]; then
    mapfile -t dirs < <(find plugins -name image.kdl -printf '%h\n' | sort)
else
    dirs=("$@")
fi

for dir in "${dirs[@]}"; do
    add "$dir" "$(run_field "$dir" image)" "$(run_field "$dir" exec)"
    while IFS= read -r used; do
        # A plugin can use an image that another project publishes.
        case "$used" in
            "${REGISTRY}/"*) add "$dir" "$used" "" ;;
        esac
    done < <(run_field "$dir" uses)
done
echo "$images"

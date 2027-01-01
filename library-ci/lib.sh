#!/bin/bash
# Each library-ci script sources this file from the root of the library under check.
# If CORE_VERSION is set, then this file clones the core library at that branch into CORE.

# A failure inside a command substitution must stop the script that sources this file.
shopt -s inherit_errexit

tools="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
components_dir="$(python3 "$tools/closure.py" --root)"
CORE=""
if [ -n "${CORE_VERSION:-}" ]; then
    CORE="${RUNNER_TEMP:?lib: RUNNER_TEMP is unset}/core"
    [ -d "$CORE" ] || git clone --quiet --depth 1 --branch "$CORE_VERSION" \
        https://github.com/buildc-org/library "$CORE"
fi

closure() {
    python3 "$tools/closure.py" ${CORE:+--library "$CORE"} "$@"
}

manifest_of() {
    local core_components_dir
    if [ -f "$components_dir/$1/component.kdl" ]; then
        echo "$components_dir/$1/component.kdl"
    elif [ -n "$CORE" ]; then
        core_components_dir="$(cd "$CORE" && python3 "$tools/closure.py" --root)"
        echo "$CORE/$core_components_dir/$1/component.kdl"
    fi
}

owned() {
    git diff -z --no-renames --name-only "$FROM" HEAD | xargs -0 -r python3 "$tools/closure.py" --owners
}

# A deleted component leaves no file in HEAD for `owned` to find. Its former dependents come from the tree at FROM.
orphaned_dependents() {
    local base="$1" old="${RUNNER_TEMP}/before" deleted names found name
    deleted="$(git diff --no-renames --diff-filter=D --name-only "$FROM" HEAD -- '*component.kdl')"
    [ -n "$deleted" ] || return 0
    if [ ! -d "$old" ]; then
        mkdir -p "$old"
        git archive "$FROM" | tar -x -C "$old"
    fi
    # If the tree at FROM holds no component for this base, then nothing there depended on a deleted component.
    (cd "$old" && closure --base "$base") > /dev/null 2>&1 || return 0
    mapfile -t names <<< "$deleted"
    found="$(cd "$old" && python3 "$tools/closure.py" --owners "${names[@]}")"
    [ -n "$found" ] || return 0
    mapfile -t names <<< "$found"
    found="$(cd "$old" && closure --dependents "$base" "${names[@]}")"
    while read -r name; do
        if [ -n "$name" ] && [ -f "$components_dir/$name/component.kdl" ]; then
            echo "$name"
        fi
    done <<< "$found"
}

selected() {
    local base="$1" changed names direct="" lost
    changed="$(owned)"
    if [ -n "$changed" ]; then
        mapfile -t names <<< "$changed"
        direct="$(closure --dependents "$base" "${names[@]}")"
    fi
    lost="$(orphaned_dependents "$base")"
    printf '%s\n' "$direct" "$lost" | sed '/^$/d' | sort -u
}

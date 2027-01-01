#!/bin/bash
set -euo pipefail
shopt -s nullglob

: "${IMAGE:?scaffold: IMAGE is unset}" "${BASE:?scaffold: BASE is unset}" "${FAMILY:?scaffold: FAMILY is unset}"
: "${ROOT:?scaffold: ROOT is unset}" "${NAMES:?scaffold: NAMES is unset}"
: "${BUILDC_BIN:?scaffold: BUILDC_BIN is unset}" "${BUILDC_ASSETS:?scaffold: BUILDC_ASSETS is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

core_library_prop() {
    [ -z "$CORE" ] || [ -f "$components_dir/$1/component.kdl" ] || printf ' library="core"'
}

# These components cannot build in a test image on their own.
skip="boot/uki build-environment/dnf build-environment/apt bootc-base/apt bootc-base/rhel"

# `create repo` reads its default library from the assets. This copy points that library at the checkout or at the clone of the core library.
assets="${RUNNER_TEMP}/scaffold-assets"
cp -a "$BUILDC_ASSETS" "$assets"
printf 'buildc {\n    source "%s"\n    description "The library under review"\n}\n' \
    "${CORE:-$PWD}" > "$assets/libraries.kdl"
BUILDC_ASSETS="$assets" "$BUILDC_BIN" create repo "$IMAGE" --root "$ROOT" --no-tui \
    --owner buildc-org --host github.com --base "$BASE"

# `create repo` derives the name of the base entry from the image reference. The entry must name the library's base component.
generated="${BASE##*/}"
generated="${generated%%:*}"
base_component="$(closure --base "$BASE")"
node="${base_component#base-image/}"
node="${node//\//.}"
entry="    ${node}$(core_library_prop "$base_component") signed=#false {"
sed -i -E "s,^    (${generated}|${node})( library=\"buildc\")? signed=#false \{,${entry}," "$ROOT/${IMAGE}.kdl"
[ -z "$CORE" ] || sed -i 's| library="buildc"| library="core"|' "$ROOT/${IMAGE}.kdl"
if [ "$(grep -cxF "$entry" "$ROOT/${IMAGE}.kdl" || true)" != 1 ]; then
    echo "::error::${IMAGE}.kdl does not list ${base_component}"
    exit 1
fi

mkdir -p "$ROOT/library"
git archive HEAD buildc.kdl "$components_dir" | tar -x -C "$ROOT/library"
python3 - "$ROOT/buildc.kdl" << 'PYTHON'
import os
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()
start = text.find("libraries ")
if start < 0:
    raise SystemExit(f"{path} has no libraries block")
depth = 0
for at in range(start, len(text)):
    if text[at] == "{":
        depth += 1
    elif text[at] == "}":
        depth -= 1
        if depth == 0:
            end = at + 1
            break
else:
    raise SystemExit(f"{path} has an unterminated libraries block")
core = os.environ.get("CORE_VERSION")
remote = f"""
    remote {{
        core {{
            source "https://github.com/buildc-org/library"
            version "{core}"
        }}
    }}""" if core else ""
block = f"""libraries default="buildc" {{
    local {{
        local-library {{ source "." }}
        buildc {{ source "library" }}
    }}{remote}
}}"""
path.write_text(text[:start] + block + text[end:])
PYTHON
printf 'security-policy {\n    network "strict"\n}\n' >> "$ROOT/buildc.kdl"

if [ "$IMAGE" = hardening-ci ]; then
    printf '\nconforms "%s"\n' "${CONFORMS:?scaffold: CONFORMS is unset}" >> "$ROOT/${IMAGE}.kdl"
    if [ "$(grep -cE '^conforms ' "$ROOT/${IMAGE}.kdl")" != 1 ]; then
        echo "::error::${IMAGE}.kdl does not declare conforms exactly once"
        exit 1
    fi
fi
for file in "$NAMES".[0-9]*; do
    "$BUILDC_BIN" create image "${IMAGE}-${file##*.}" --root "$ROOT" --no-tui --base "$base_component"
done

# Only the bootc leg compiles bootc from its source pins. Every other leg on an apt base installs the published tools.
if [ "$IMAGE" != bootc ] && grep -qx 'bootc-base.apt' "$(manifest_of "$base_component")"; then
    for file in "$ROOT/$IMAGE.kdl" "$ROOT/$IMAGE"-[0-9]*.kdl; do
        printf '\nbootc-base%s {\n    apt {\n        prebuilt-tools #true\n    }\n}\n' \
            "$(core_library_prop bootc-base/apt)" >> "$file"
    done
fi

case "$FAMILY" in
    debian | ubuntu) provider=build-environment/apt ;;
    *) provider=build-environment/dnf ;;
esac

add_component() {
    local image="$1" name="$2" library=buildc said refused="" attempt
    [ -z "$(core_library_prop "$name")" ] || library=core
    # The first attempt fetches the remote library that holds the base's imports. Only a second attempt sees the providers that those imports bring.
    # If two components each provide a dependency, then `add component` refuses. The last attempt names the build environment as the provider.
    for attempt in "" "" "$provider"; do
        if said="$("$BUILDC_BIN" add component "$name" --library "$library" --in "$image" \
            --root "$ROOT" --no-tui --dependencies ${attempt:+"$attempt"} 2>&1)"; then
            return 0
        fi
        case "$said" in
            *"already lists"*) return 0 ;;
            *"each provide it"*) refused="$said" ;;
            *) break ;;
        esac
    done
    printf '%s\n' "$refused" "$said" | uniq >&2
    return 1
}

declare -A keys_made=()
add_into() {
    local image="$1" name
    while read -r name; do
        [ -n "$name" ] || continue
        case " $skip " in *" $name "*) continue ;; esac
        add_component "$image" "$name"
        [ -z "${keys_made[$name]:-}" ] || continue
        keys_made[$name]=1
        # These components need a key in the repository before `generate` runs.
        case "$name" in
            kernel/cachyos)
                "$BUILDC_BIN" create key secureboot --root "$ROOT" --no-tui --cn "Collection CI"
                ;;
            login/access)
                "$BUILDC_BIN" create key ssh --root "$ROOT" --no-tui
                ;;
            security/signature-policy)
                mkdir -p "$ROOT/keys/private" "$ROOT/keys/public/etc/pki/containers"
                openssl ecparam -name prime256v1 -genkey -noout \
                    -out "$ROOT/keys/private/cosign.key" < /dev/null
                openssl ec -in "$ROOT/keys/private/cosign.key" -pubout \
                    -out "$ROOT/keys/public/etc/pki/containers/cosign.pub" < /dev/null
                ;;
        esac
    done < "$2"
}
add_into "$IMAGE" "$NAMES"
for file in "$NAMES".[0-9]*; do
    add_into "${IMAGE}-${file##*.}" "$file"
done
cd "$ROOT" && "$BUILDC_BIN" generate

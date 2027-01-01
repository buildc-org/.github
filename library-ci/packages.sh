#!/bin/bash
set -euo pipefail

: "${BASE:?packages: BASE is unset}" "${RUNNER_TEMP:?packages: RUNNER_TEMP is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

work="${RUNNER_TEMP}/packages"
mkdir -p "$work"
packages() {
    python3 "$tools/packages.py" ${CORE:+--library "$CORE"} "$BASE" "$@"
}
packages > "$work/lists.txt"
packages --repos > "$work/repos.sh"
packages --helpers > "$work/helpers.txt"
mounts=(-v "${PWD}:/src:ro" -v "${work}:/work:ro")
: > "$work/core-helpers.txt"
if [ -n "$CORE" ]; then
    (cd "$CORE" && python3 "$tools/packages.py" "$BASE" --helpers) > "$work/core-helpers.txt"
    mounts+=(-v "${CORE}:/core:ro")
fi
echo "::notice::$(wc -l < "$work/lists.txt") components declare packages for ${BASE}. $(grep -c 'source ' "$work/repos.sh" || true) of them take packages from an archive of their own"
# shellcheck disable=SC2016
sudo podman run --rm -i "${mounts[@]}" "$BASE" bash -euc '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    mkdir -p /ctx/lib
    while read -r helper; do cp "/core/$helper" /ctx/lib/; done < /work/core-helpers.txt
    while read -r helper; do cp "/src/$helper" /ctx/lib/; done < /work/helpers.txt
    cd /src
    bash /work/repos.sh
    apt-get update -qq
    rc=0
    while read -r component packages; do
      if apt-get install --dry-run -qq $packages > /dev/null 2>&1; then
        printf "ok   %s\n" "$component"
      else
        printf "FAIL %s\n" "$component"
        apt-get install --dry-run $packages 2>&1 | grep -E "^E:" | head -3
        rc=1
      fi
    done < /work/lists.txt
    exit $rc
'

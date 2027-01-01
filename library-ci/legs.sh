#!/bin/bash
# Prints the JSON matrix of legs for one event.
# Reads EVENT, COLLECTION, HARDENING and HARDENING_BASE. A pull request also needs FROM.
set -euo pipefail

: "${EVENT:?legs: EVENT is unset}"

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

bootc='[
  {"image":"bootc","family":"debian","base":"docker.io/library/debian:forky"},
  {"image":"bootc","family":"ubuntu","base":"docker.io/library/ubuntu:26.04"},
  {"image":"bootc","family":"rhel","base":"quay.io/rockylinux/rockylinux:10"}
]'
# The Fedora legs follow the release that the core library's base component defaults to.
fedora="$(cd "${CORE:-.}" && python3 "$tools/closure.py" --image base-image/fedora-bootc)"
systems="$(jq -nc --arg fedora "$fedora" '[
  {family: "fedora", base: $fedora},
  {family: "debian", base: "docker.io/library/debian:forky"},
  {family: "ubuntu", base: "docker.io/library/ubuntu:26.04"},
  {family: "rhel", base: "quay.io/centos-bootc/centos-bootc:stream10"}
]')"
[ -d "$components_dir/bootc-base" ] || bootc='[]'
hardening='[]'
if [ -n "${HARDENING:-}" ]; then
    hardening="$(jq -nc --arg base "$HARDENING_BASE" '[{image: "hardening-ci", family: "rhel", base: $base}]')"
fi

if [ "$EVENT" != pull_request ]; then
    collection='[]'
    if [ "${COLLECTION:-}" = true ]; then
        collection="$(jq -c 'map({image: "collection"} + .)' <<< "$systems")"
    elif [ "$EVENT" != push ]; then
        collection="$(jq -c 'map({image: "check"} + .)' <<< "$systems")"
        # A base of this library lists components of the core library. Only this leg finds a change in the core library that breaks the base.
        bases="$(python3 "$tools/probe.py" list)"
        while IFS='|' read -r dir base _; do
            [ -n "$dir" ] || continue
            collection="$(jq -c --arg family "${dir##*/}" --arg base "$base" '
              if any(.[]; .base == $base) then .
              else . + [{image: "check", family: $family, base: $base}] end' <<< "$collection")"
        done <<< "$bases"
    fi
    jq -c -s add <<< "${bootc}${hardening}${collection}"
    exit 0
fi

: "${FROM:?legs: FROM is unset}"
changed_components="$(owned)"
legs="$(jq -c 'map({image: "changed"} + .)' <<< "$systems")"

while read -r leg; do
    [ -n "$leg" ] || continue
    base="$(jq -r .base <<< "$leg")"
    dir=apt
    [ "$(jq -r .family <<< "$leg")" = rhel ] && dir=rhel
    base_component="$(closure --base "$base")"
    chosen="$(selected "$base")"
    if grep -qx "bootc-base/${dir}" <<< "$chosen" || grep -qxF "$base_component" <<< "$changed_components"; then
        legs="$(jq -c --argjson leg "$leg" '. + [$leg]' <<< "$legs")"
    fi
done <<< "$(jq -c '.[]' <<< "$bootc")"

if [ -n "${HARDENING:-}" ]; then
    files="$(git diff --no-renames --name-only "$FROM" HEAD)"
    scan=false
    base_component="$(closure --base "$HARDENING_BASE")"
    if grep -qxF "$base_component" <<< "$changed_components" \
        || grep -qE '^(\.ci/|\.github/workflows/build\.yml$|\.github/buildc-version$)' <<< "$files"; then
        scan=true
    else
        chosen="$(selected "$HARDENING_BASE")"
        scanned="$("$tools/hardening-set.sh" "$HARDENING_BASE" | sort)"
        common="$(comm -12 <(printf '%s\n' "$chosen") <(printf '%s\n' "$scanned"))"
        [ -z "$common" ] || scan=true
    fi
    if [ "$scan" = true ]; then
        legs="$(jq -c -s add <<< "${legs}${hardening}")"
    fi
fi

while read -r name; do
    [ -n "$name" ] || continue
    # Only a base component adds its own leg.
    image="$(closure --image "$name" 2> /dev/null)" || continue
    if ! command -v skopeo > /dev/null; then
        sudo apt-get update -qq >&2
        sudo apt-get install -y -qq --no-install-recommends skopeo >&2
    fi
    # A pull request holds no registry secret. A base image behind a login cannot build in a pull request.
    if ! refused="$(skopeo inspect --raw "docker://${image}" 2>&1 > /dev/null)"; then
        if ! grep -qiE 'unauthorized|denied|unable to retrieve auth token' <<< "$refused"; then
            echo "::error::${name}: skopeo could not read ${image}. ${refused}" >&2
            exit 1
        fi
        echo "::warning::no leg builds ${name} because ${image} needs a registry login" >&2
        continue
    fi
    legs="$(jq -c --arg family "${name##*/}" --arg base "$image" '
      if any(.[]; .image == "changed" and .base == $base) then .
      else . + [{image: "changed", family: $family, base: $base}] end' <<< "$legs")"
done <<< "$changed_components"
jq -c . <<< "$legs"

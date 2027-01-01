#!/bin/bash
set -euo pipefail

mapfile -t repos < <(git ls-files 'repo.sh' '*/repo.sh')
mapfile -t helpers < <(git ls-files | grep -E '(^|/)files/(.*/)?(libexec|system-generators)/' || true)
mapfile -t scripts < <(git ls-files '*.sh' | grep -vxF -f <(printf '%s\n' "${repos[@]}" "${helpers[@]}" | sed '/^$/d') || true)
[ "${#scripts[@]}" -eq 0 ] || shellcheck -s bash "${scripts[@]}"
# Only the script that sources a repo.sh reads the variables that the repo.sh sets.
[ "${#repos[@]}" -eq 0 ] || shellcheck -s bash -e SC2034 "${repos[@]}"
# A helper that ships into the image keeps its own shebang and can be POSIX sh.
[ "${#helpers[@]}" -eq 0 ] || shellcheck "${helpers[@]}"
all=("${scripts[@]}" "${repos[@]}" "${helpers[@]}")
[ "${#all[@]}" -eq 0 ] || shfmt -i 4 -ci -bn -sr -d "${all[@]}"
echo "::notice::${#scripts[@]} scripts, ${#repos[@]} repo files and ${#helpers[@]} helpers are clean"

git ls-files -z '*.py' | xargs -0 -r ruff check

shopt -s nullglob
# A pull request holds no secret and no write token.
workflows=(.github/workflows/*.yml .github/workflows/*.yaml)
mapfile -t started < <(grep -l 'pull_request' "${workflows[@]}")
found="$({
    grep -HnE 'pull_request_target|workflow_run|issue_comment' "${workflows[@]}" || true
    [ "${#started[@]}" -eq 0 ] || grep -HnE '\bsecrets\b|:[[:space:]]*["'"'"']?write' "${started[@]}" || true
} | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
if [ -n "$found" ]; then
    printf '%s\n' "$found"
    echo "::error::the workflow lines above give a pull request a secret, a write permission or the base repository's token. Remove them from every workflow that a pull request starts."
    exit 1
fi

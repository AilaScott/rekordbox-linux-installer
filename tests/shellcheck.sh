#!/usr/bin/env bash
# ShellCheck gate. The static binary is not a runtime dependency of the
# installer, so a missing shellcheck is a skip here; CI should install it.
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
cd "$ROOT"

if ! command -v shellcheck >/dev/null 2>&1; then
    printf 'SKIP  shellcheck is not installed\n'
    exit 0
fi

mapfile -t files < <(printf '%s\n' install.sh lib/*.sh tests/*.sh templates/rekordbox.wrapper.in)
shellcheck -x -S style "${files[@]}"
printf 'PASS  shellcheck (%d files)\n' "${#files[@]}"

#!/usr/bin/env bash
# Runs every test in order. Each test is self-contained and uses a temporary
# HOME, so this is safe to run on a working machine.
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
cd "$ROOT"

for test in tests/shellcheck.sh tests/detect.sh tests/version.sh tests/integration.sh tests/dry-run.sh; do
    printf '\n==> %s\n' "$test"
    bash "$test"
done

printf '\nAll test suites passed.\n'

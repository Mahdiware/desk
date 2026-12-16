#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Run every test file in an isolated process. No packages are installed and
# no system services are modified.

set -Eeuo pipefail

ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if command -v shellcheck >/dev/null 2>&1; then
    printf 'ShellCheck: '
    if shellcheck -x install.sh uninstall.sh cloudshell-desktop.sh \
        bin/cloudshell-desktop lib/*.sh modules/*/*.sh tests/*.sh; then
        printf 'clean\n'
    else
        printf 'FAILED\n'
        exit 1
    fi
else
    printf 'ShellCheck not installed; skipping static analysis\n'
fi

printf 'Bash syntax: '
for file in install.sh uninstall.sh cloudshell-desktop.sh \
    bin/cloudshell-desktop lib/*.sh modules/*/*.sh tests/*.sh; do
    bash -n "$file" || exit 1
done
printf 'clean\n'

failed=0
for file in tests/test-*.sh; do
    if bash "$file"; then
        :
    else
        failed=$(( failed + 1 ))
    fi
done

if (( failed )); then
    printf '\n%d test file(s) failed.\n' "$failed"
    exit 1
fi
printf '\nAll test files passed.\n'

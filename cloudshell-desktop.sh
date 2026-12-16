#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Backward-compatibility shim. Earlier releases installed a single script with
# this name; it now forwards to the modular entrypoint so existing paths and
# automation keep working.

set -Eeuo pipefail

_source="${BASH_SOURCE[0]}"
while [[ -L "$_source" ]]; do
    _dir="$(cd -P "$(dirname "$_source")" && pwd)"
    _target="$(readlink "$_source")"
    [[ "$_target" != /* ]] && _target="$_dir/$_target"
    _source="$_target"
done
_root="$(cd -P "$(dirname "$_source")" && pwd)"

exec bash "$_root/bin/cloudshell-desktop" "$@"

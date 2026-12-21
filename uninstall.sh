#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Uninstall Desk from user-space directories.
# User configuration, state and launch wrappers are preserved by default.

set -Eeuo pipefail

# Accept an old CSD_PREFIX/CSD_BIN_DIR from installations made before the rename.
[[ -n "${CSD_PREFIX:-}" && -z "${DESK_PREFIX+x}" ]] && DESK_PREFIX="$CSD_PREFIX"
[[ -n "${CSD_BIN_DIR:-}" && -z "${DESK_BIN_DIR+x}" ]] && DESK_BIN_DIR="$CSD_BIN_DIR"

PREFIX="${DESK_PREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/desk}"
BIN_DIR="${DESK_BIN_DIR:-$HOME/.local/bin}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/desk"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/desk"
LEGACY_PREFIX="${XDG_DATA_HOME:-$HOME/.local/share}/cloudshell-desktop"
LEGACY_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cloudshell-desktop"
LEGACY_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/cloudshell-desktop"
PURGE_CONFIG=0
YES=0

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Desk uninstaller

Usage: uninstall.sh [OPTIONS]

Options:
  --purge-config    Also remove config, package manifests and state logs
  -y, --yes         Noninteractive confirmation
  -h, --help        Show this help

By default ~/.config/desk and ~/.local/state/desk
are preserved, as are browser wrappers in ~/.local/bin.
EOF
}

while (( $# )); do
    case "$1" in
        --purge-config) PURGE_CONFIG=1; shift ;;
        -y|--yes)       YES=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
done

[[ -n "$PREFIX" && "$PREFIX" != "/" && "$PREFIX" != "$HOME" ]] || die "unsafe prefix: $PREFIX"
case "$PREFIX" in
    */desk|*/desk/*|*/cloudshell-desktop|*/cloudshell-desktop/*) ;;
    *) die "refusing to remove a directory that is not a Desk install: $PREFIX" ;;
esac

if [[ ! -d "$PREFIX" ]]; then
    printf 'Nothing to uninstall: %s does not exist.\n' "$PREFIX"
    exit 0
fi

if (( ! YES )); then
    if [[ -t 0 ]]; then
        printf 'Remove %s? [y/N] ' "$PREFIX"
        read -r answer || true
        [[ "${answer,,}" == "y" || "${answer,,}" == "yes" ]] || {
            printf 'Uninstall cancelled.\n'
            exit 0
        }
    else
        die "noninteractive uninstall requires --yes"
    fi
fi

for link in "$BIN_DIR/desk" "$BIN_DIR/cloudshell-desktop"; do
    [[ -L "$link" ]] || continue
    target="$(readlink "$link")"
    case "$target" in
        "$PREFIX"/*|"$LEGACY_PREFIX"/*)
            rm -f -- "$link"
            printf 'Removed link: %s\n' "$link"
            ;;
        *) printf 'Left unrelated link untouched: %s -> %s\n' "$link" "$target" ;;
    esac
done

rm -rf -- "$PREFIX"
printf 'Removed installation: %s\n' "$PREFIX"

if (( PURGE_CONFIG )); then
    for dir in "$CONFIG_DIR" "$STATE_DIR" "$LEGACY_CONFIG_DIR" "$LEGACY_STATE_DIR"; do
        if [[ -d "$dir" ]]; then
            rm -rf -- "$dir"
            printf 'Removed user data: %s\n' "$dir"
        fi
    done
else
    printf 'Preserved: %s and %s\n' "$CONFIG_DIR" "$STATE_DIR"
    printf 'Old configuration and state directories are left in place; use --purge-config to remove them.\n'
fi

printf 'Uninstall complete.\n'

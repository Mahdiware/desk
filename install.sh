#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Install Desk into user-space directories.
#
# Local checkout:  ./install.sh
# From GitHub:     curl -fsSL https://raw.githubusercontent.com/Mahdiware/desk/main/install.sh | bash
#
# The authoritative repository is Mahdiware/desk. Override with
# DESK_REPOSITORY (owner/repo) or DESK_ARCHIVE_URL when using a fork/mirror.

set -Eeuo pipefail

readonly APP_NAME="Desk"

# Installations made before the rename may still export CSD_* variables. Keep
# them working for one release cycle; DESK_* always wins.
for _pair in \
    DESK_REF:CSD_REF \
    DESK_ARCHIVE_URL:CSD_ARCHIVE_URL \
    DESK_ARCHIVE_SHA256:CSD_ARCHIVE_SHA256 \
    DESK_PREFIX:CSD_PREFIX \
    DESK_BIN_DIR:CSD_BIN_DIR; do
    _current="${_pair%%:*}"
    _legacy="${_pair#*:}"
    if [[ -n "${!_legacy:-}" ]] && ! [[ -v "$_current" ]]; then
        printf -v "$_current" '%s' "${!_legacy}"
    fi
done

# Accept either an owner/repo slug or a full GitHub URL from the environment
# and normalize it to the slug used by the archive URL below.
DESK_REPOSITORY="${DESK_REPOSITORY:-${DESK_REPOSITORY_SLUG:-${DESK_REPOSITORY_URL:-Mahdiware/desk}}}"
DESK_REPOSITORY="${DESK_REPOSITORY#https://github.com/}"
DESK_REPOSITORY="${DESK_REPOSITORY%.git}"
DESK_REPOSITORY="${DESK_REPOSITORY%/}"
DESK_REF="${DESK_REF:-main}"
PREFIX="${DESK_PREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/desk}"
BIN_DIR="${DESK_BIN_DIR:-$HOME/.local/bin}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/desk"
LEGACY_PREFIX="${XDG_DATA_HOME:-$HOME/.local/share}/cloudshell-desktop"
LEGACY_LINK="$BIN_DIR/cloudshell-desktop"

DO_UPDATE=0
YES=0
NO_LINK=0
TMP_DIR=""
BACKUP_DIR=""
SOURCE_DIR=""

cleanup() {
    local rc=$?
    trap - EXIT
    [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf -- "$TMP_DIR"
    exit "$rc"
}
trap cleanup EXIT

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
$APP_NAME installer

Usage: install.sh [OPTIONS]

Options:
  --update          Replace an existing installation (config is preserved)
  --prefix DIR      Install directory (default: $PREFIX)
  --bin-dir DIR     Directory for the executable link (default: $BIN_DIR)
  --no-link         Do not create/modify the executable link
  -y, --yes         Noninteractive; replace an existing install without asking
  -h, --help        Show this help

Environment:
  DESK_REPOSITORY    owner/repository for piped installs (default: Mahdiware/desk)
  DESK_REF           Branch or tag to download (default: main)
  DESK_ARCHIVE_URL   Full tarball URL, overrides DESK_REPOSITORY/DESK_REF
  DESK_ARCHIVE_SHA256  Expected sha256 of downloaded tarball (optional)
  DESK_PREFIX        Same as --prefix
EOF
}

while (( $# )); do
    case "$1" in
        --update)  DO_UPDATE=1; shift ;;
        --prefix)  [[ $# -ge 2 ]] || die "--prefix requires a value"; PREFIX="$2"; shift 2 ;;
        --bin-dir) [[ $# -ge 2 ]] || die "--bin-dir requires a value"; BIN_DIR="$2"; shift 2 ;;
        --no-link) NO_LINK=1; shift ;;
        -y|--yes)  YES=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option: $1" ;;
    esac
done

# Guard against catastrophic deletion when replacing an existing install.
validate_prefix() {
    local resolved
    [[ -n "$PREFIX" && "$PREFIX" != "/" && "$PREFIX" != "$HOME" ]] || die "unsafe install prefix: $PREFIX"
    resolved="$(realpath -m -- "$PREFIX")"
    [[ "$resolved" != "/" && "$resolved" != "$HOME" ]] || die "unsafe install prefix: $resolved"
    case "$resolved" in
        */desk|*/desk/*) ;;
        *) die "prefix must be a dedicated desk directory" ;;
    esac
}

require_tools() {
    local cmd missing=0
    for cmd in bash curl tar sha256sum rm install; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            printf 'error: required command not found: %s\n' "$cmd" >&2
            missing=1
        fi
    done
    (( missing == 0 ))
}

detect_local_source() {
    local source="${BASH_SOURCE[0]}" dir target
    if [[ ! -f "$source" ]]; then
        printf ''
        return 0
    fi
    while [[ -L "$source" ]]; do
        dir="$(cd -P "$(dirname "$source")" && pwd)"
        target="$(readlink "$source")"
        [[ "$target" != /* ]] && target="$dir/$target"
        source="$target"
    done
    (cd -P "$(dirname "$source")" && pwd)
}

verify_source_tree() {
    local dir="$1" f
    for f in install.sh uninstall.sh bin/desk lib/core.sh \
             lib/compat-env.sh lib/migration.sh lib/cli.sh \
             config/defaults.conf README.md LICENSE; do
        [[ -f "$dir/$f" ]] || die "source tree is incomplete: missing $f"
    done
}

download_source() {
    local url archive extracted
    SOURCE_DIR=""
    TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/desk-install.XXXXXXXX")"
    archive="$TMP_DIR/source.tar.gz"
    if [[ -n "${DESK_ARCHIVE_URL:-}" ]]; then
        url="$DESK_ARCHIVE_URL"
    else
        [[ "$DESK_REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die \
            "DESK_REPOSITORY is not a valid owner/repository slug: $DESK_REPOSITORY"
        url="https://github.com/${DESK_REPOSITORY}/archive/refs/heads/${DESK_REF}.tar.gz"
    fi
    printf 'Downloading source: %s\n' "$url"
    curl -fsSL --retry 3 --connect-timeout 10 --max-time 300 \
        --proto '=https' --proto-redir '=https' "$url" -o "$archive" || die "download failed"

    if [[ -n "${DESK_ARCHIVE_SHA256:-}" ]]; then
        printf '%s  %s\n' "$DESK_ARCHIVE_SHA256" "$archive" | sha256sum --check --status \
            || die "archive checksum mismatch"
        printf 'Archive checksum verified.\n'
    fi
    mkdir -p "$TMP_DIR/src"
    tar -xzf "$archive" -C "$TMP_DIR/src" || die "could not extract archive"
    extracted="$(find "$TMP_DIR/src" -mindepth 1 -maxdepth 1 -type d -print -quit)"
    [[ -n "$extracted" ]] || die "archive contains no source directory"
    verify_source_tree "$extracted"
    SOURCE_DIR="$extracted"
}

backup_config() {
    if [[ -d "$CONFIG_DIR" ]]; then
        BACKUP_DIR="$TMP_DIR/config-backup"
        mkdir -p "$BACKUP_DIR"
        cp -a "$CONFIG_DIR/." "$BACKUP_DIR/"
    fi
}

restore_config() {
    if [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
        mkdir -p "$CONFIG_DIR"
        chmod 700 "$CONFIG_DIR"
        cp -a "$BACKUP_DIR/." "$CONFIG_DIR/"
    fi
}

main() {
    require_tools || exit 1
    validate_prefix

    local mode
    SOURCE_DIR="$(detect_local_source)"
    if [[ -n "$SOURCE_DIR" ]]; then
        # `desk update` runs the installer from inside the installed prefix.
        # That copy cannot be its own source, so fetch the release instead.
        local src_real prefix_real
        src_real="$(realpath -m -- "$SOURCE_DIR")"
        prefix_real="$(realpath -m -- "$PREFIX")"
        if [[ "$src_real" == "$prefix_real" ]]; then
            if (( ! DO_UPDATE )); then
                die "refusing to update from the installation directory itself; run install.sh from a source checkout or set DESK_ARCHIVE_URL"
            fi
            SOURCE_DIR=""
            mode="GitHub source"
            download_source
        else
            mode="local checkout"
            verify_source_tree "$SOURCE_DIR"
        fi
    else
        mode="GitHub source"
        download_source
    fi

    if [[ -e "$PREFIX" ]]; then
        if (( ! DO_UPDATE )); then
            if (( YES )) || [[ -t 0 ]]; then
                if (( ! YES )); then
                    printf '%s is already installed. Update it in place? [y/N] ' "$PREFIX"
                    read -r answer || true
                    [[ "${answer,,}" == "y" || "${answer,,}" == "yes" ]] || die "installation cancelled"
                fi
                DO_UPDATE=1
            else
                die "already installed at $PREFIX (re-run with --update or --yes)"
            fi
        fi
    fi

    TMP_DIR="${TMP_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/desk-install.XXXXXXXX")}"
    backup_config

    printf 'Installing from %s into %s\n' "$mode" "$PREFIX"
    rm -rf -- "$PREFIX"
    mkdir -p "$PREFIX"
    tar -cf - --exclude='./.git' -C "$SOURCE_DIR" . | tar -xf - -C "$PREFIX"
    chmod 0755 "$PREFIX/bin/desk" "$PREFIX/uninstall.sh" "$PREFIX/install.sh"

    restore_config

    if (( ! NO_LINK )); then
        mkdir -p "$BIN_DIR"
        ln -sfn "$PREFIX/bin/desk" "$BIN_DIR/desk"
        printf 'Executable link: %s/desk\n' "$BIN_DIR"
        # An existing PATH entry from the previous installation keeps working,
        # but `desk` is the canonical command from now on.
        if [[ -L "$LEGACY_LINK" ]]; then
            case "$(readlink "$LEGACY_LINK")" in
                "$LEGACY_PREFIX"/*|"$PREFIX"/*)
                    ln -sfn "$PREFIX/bin/desk" "$LEGACY_LINK"
                    printf 'Legacy link now points to desk: %s\n' "$LEGACY_LINK"
                    ;;
            esac
        fi
    fi

    local version_output version
    version_output="$(bash "$PREFIX/bin/desk" version 2>/dev/null || true)"
    version="${version_output%%$'\n'*}"
    printf '\n%s\n' "${version:-unknown}"
    printf 'Installed to:     %s\n' "$PREFIX"
    printf 'Configuration:    %s\n' "$CONFIG_DIR"
    printf 'User config kept: %s\n' "$([[ -n "$BACKUP_DIR" ]] && printf yes || printf 'no prior config')"
    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) printf '\nAdd %s to your PATH to use desk directly.\n' "$BIN_DIR" ;;
    esac
    printf '\nNext: desk install --desktop xfce --remote selkies\n'
}

main

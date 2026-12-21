#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# OpenCode Desktop DEB installer and launch wrapper.
#
# Success is never inferred from a downloaded DEB, an APT exit code or a
# generated launcher: the installed package, the real executable and a working
# desktop entry must all be verified.

# shellcheck shell=bash

readonly OPENCODE_URL_AMD64="https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-linux-amd64.deb"
readonly OPENCODE_URL_ARM64="https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-linux-arm64.deb"
# The desktop DEB registers the package as `opencode`; older builds used
# `opencode-desktop`. Either is accepted, but a CLI-only install is not enough.
readonly OPENCODE_DESKTOP_ASSET="/opt/OpenCode/ai.opencode"

app_opencode_description() {
    printf 'OpenCode Desktop application\n'
}

opencode_installed_version() {
    local version
    version="$(pkg_installed_version opencode 2>/dev/null || true)"
    if [[ -n "$version" ]]; then
        printf '%s\n' "$version"
        return 0
    fi
    version="$(pkg_installed_version opencode-desktop 2>/dev/null || true)"
    [[ -n "$version" ]] && printf '%s\n' "$version"
}

# Resolve the command of an Exec= line, ignoring env assignments and flags.
opencode_exec_candidate() {
    python3 - "$1" <<'PY'
import shlex
import sys
try:
    words = shlex.split(sys.argv[1])
except ValueError:
    words = []
while words and (words[0] == "env" or "=" in words[0]):
    words.pop(0)
while words and words[0].startswith("-"):
    words.pop(0)
print(words[0] if words else "")
PY
}

# True when at least one OpenCode desktop entry launches a real executable.
opencode_desktop_entry_ok() {
    local desktop exec_line candidate
    local -a entries=()
    shopt -s nullglob
    entries=(/usr/share/applications/*opencode*.desktop \
             "$DESK_USER_HOME/.local/share/applications"/*opencode*.desktop)
    shopt -u nullglob
    for desktop in "${entries[@]}"; do
        exec_line="$(awk '
            /^\[Desktop Entry\]$/ { in_entry=1; next }
            /^\[/ { in_entry=0 }
            in_entry && /^Exec=/ { sub(/^Exec=/, ""); print; exit }
        ' "$desktop" 2>/dev/null || true)"
        [[ -n "$exec_line" ]] || continue
        candidate="$(opencode_exec_candidate "$exec_line")"
        [[ -n "$candidate" ]] || continue
        if [[ "$candidate" == /* ]]; then
            [[ -x "$candidate" ]] && return 0
        elif command -v "$candidate" >/dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

# Verify the *installed desktop application*. Prints the dpkg version on
# success so callers can record it; silent (non-zero) on any failure.
opencode_verify_installed() {
    local version binary
    version="$(opencode_installed_version)"
    [[ -n "$version" ]] || return 1
    binary="$(opencode_find_binary 2>/dev/null || true)"
    [[ -n "$binary" && -x "$binary" ]] || return 1
    # A CLI-only opencode package has no desktop assets in /opt/OpenCode.
    [[ -e "$OPENCODE_DESKTOP_ASSET" ]] || return 1
    opencode_desktop_entry_ok || return 1
    printf '%s\n' "$version"
}

# Hook consumed by lib/applications.sh (app_health and apps_install_one).
app_opencode_verify_installed() { opencode_verify_installed; }

app_opencode_check() {
    opencode_verify_installed >/dev/null 2>&1
}

app_opencode_binary()  { opencode_find_binary 2>/dev/null || true; }
app_opencode_package() { printf 'opencode\n'; }
app_opencode_process_pattern() { printf '/opt/OpenCode/ai.opencode\n'; }

app_opencode_install() {
    local arch url deb version
    # Idempotent: an already verified desktop install is not downloaded again.
    version="$(opencode_verify_installed 2>/dev/null || true)"
    if [[ -n "$version" ]]; then
        log_info "OpenCode Desktop already installed and verified (dpkg $version)"
        return 0
    fi

    platform_detect
    arch="$P_ARCH"
    case "$arch" in
        amd64) url="$OPENCODE_URL_AMD64" ;;
        arm64) url="$OPENCODE_URL_ARM64" ;;
        *) log_error "OpenCode Desktop DEB is not available for $arch"; return "$EX_PLATFORM" ;;
    esac
    app_deb_tmp_dir >/dev/null || return "$EX_DOWNLOAD"
    deb="$(app_deb_tmp_file opencode-desktop-linux.deb)"
    http_get "$url" "$deb" || return "$EX_DOWNLOAD"
    verify_download "$deb" "" "" "opencode-desktop-linux.deb" "OpenCode Desktop" || return "$EX_DOWNLOAD"
    deb_validate_arch "$deb" "$arch" || return "$EX_PACKAGE"
    if ! pkg_install_deb "$deb"; then
        log_error "APT failed to install the OpenCode Desktop DEB"
        return "$EX_PACKAGE"
    fi

    version="$(opencode_verify_installed 2>/dev/null || true)"
    if [[ -z "$version" ]]; then
        log_error "OpenCode Desktop installation could not be verified"
        log_error "expected: dpkg package, executable, $OPENCODE_DESKTOP_ASSET and a working desktop launcher"
        return "$EX_PACKAGE"
    fi
    pkg_record_install "opencode" "$version" "$url"
    app_deb_cleanup
    log_success "OpenCode Desktop installed and verified (dpkg $version)"
}

# Resolve the real OpenCode binary from its desktop file or PATH.
opencode_find_binary() {
    local desktop exec_line candidate
    while IFS= read -r desktop; do
        [[ -n "$desktop" ]] || continue
        exec_line="$(awk '
            /^\[Desktop Entry\]$/ { in_entry=1; next }
            /^\[/ { in_entry=0 }
            in_entry && /^Exec=/ { sub(/^Exec=/, ""); print; exit }
        ' "$desktop" 2>/dev/null || true)"
        [[ -n "$exec_line" ]] || continue
        candidate="$(opencode_exec_candidate "$exec_line")"
        [[ -n "$candidate" ]] || continue
        if [[ "$candidate" == /* && -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
        if command -v "$candidate" >/dev/null 2>&1; then
            command -v "$candidate"
            return 0
        fi
    done < <(find /usr/share/applications -maxdepth 1 -type f -iname '*opencode*.desktop' -print 2>/dev/null | sort)

    for candidate in opencode-desktop opencode; do
        if command -v "$candidate" >/dev/null 2>&1; then
            command -v "$candidate"
            return 0
        fi
    done
    return 1
}

app_opencode_configure() {
    local bin="$DESK_USER_HOME/.local/bin/opencode" real user_entry
    real="$(opencode_find_binary || true)"
    if [[ -z "$real" ]]; then
        log_error "OpenCode desktop executable could not be resolved"
        log_error "inspect /usr/share/applications/*opencode*.desktop and package contents"
        return 1
    fi
    app_write_wrapper "opencode" "$real" ""
    app_rewrite_desktop_entries '*opencode*.desktop' "$bin" \
        "$DESK_USER_HOME/.local/share/applications" 0
    app_write_bashrc_block
    # Verify the generated launcher, not just the system desktop entry.
    user_entry="$DESK_USER_HOME/.local/share/applications/opencode-desktop.desktop"
    if [[ -f "$user_entry" ]] && ! grep -q "^Exec=$bin" "$user_entry"; then
        log_error "generated OpenCode desktop launcher does not point at $bin"
        return 1
    fi
    if ! opencode_verify_installed >/dev/null 2>&1; then
        log_error "OpenCode Desktop verification failed after configuration"
        return 1
    fi
}

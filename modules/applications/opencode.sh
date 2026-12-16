#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# OpenCode Desktop DEB installer and launch wrapper.

# shellcheck shell=bash

readonly OPENCODE_URL_AMD64="https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-linux-amd64.deb"
readonly OPENCODE_URL_ARM64="https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-linux-arm64.deb"

app_opencode_description() {
    printf 'OpenCode Desktop application\n'
}

app_opencode_check() {
    local desktop
    while IFS= read -r desktop; do
        [[ -n "$desktop" ]] && return 0
    done < <(find /usr/share/applications -maxdepth 1 -type f -iname '*opencode*.desktop' -print -quit 2>/dev/null)
    command -v opencode-desktop >/dev/null 2>&1 || command -v opencode >/dev/null 2>&1
}

app_opencode_binary()  { opencode_find_binary 2>/dev/null || true; }
app_opencode_package() { printf 'opencode\n'; }
app_opencode_process_pattern() { printf '/opt/OpenCode/ai.opencode\n'; }

app_opencode_install() {
    local arch url deb version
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
    pkg_install_deb "$deb" || return "$EX_PACKAGE"
    version="$(pkg_installed_version opencode)"
    [[ -n "$version" ]] || version="$(pkg_installed_version opencode-desktop)"
    pkg_record_install "opencode" "$version" "$url"
    app_deb_cleanup
    log_success "OpenCode Desktop installed"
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
        candidate="$(python3 - "$exec_line" <<'PY'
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
)"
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
    local bin="$CSD_USER_HOME/.local/bin/opencode" real
    real="$(opencode_find_binary || true)"
    if [[ -z "$real" ]]; then
        log_error "OpenCode desktop executable could not be resolved"
        log_error "inspect /usr/share/applications/*opencode*.desktop and package contents"
        return 1
    fi
    app_write_wrapper "opencode" "$real" ""
    app_rewrite_desktop_entries '*opencode*.desktop' "$bin" \
        "$CSD_USER_HOME/.local/share/applications" 0
    app_write_bashrc_block
}

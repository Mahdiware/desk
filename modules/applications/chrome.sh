#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Google Chrome DEB installer and launch wrapper.

# shellcheck shell=bash

readonly CHROME_URL_AMD64="https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb"
readonly CHROME_URL_ARM64="https://dl.google.com/linux/direct/google-chrome-stable_current_arm64.deb"

app_chrome_description() {
    printf 'Google Chrome browser\n'
}

app_chrome_check() {
    command -v google-chrome-stable >/dev/null 2>&1
}

app_chrome_binary()   { command -v google-chrome-stable 2>/dev/null || true; }
app_chrome_package()  { printf 'google-chrome-stable\n'; }
app_chrome_process_pattern() { printf '/opt/google/chrome/chrome\n'; }

app_chrome_install() {
    local arch url deb version
    platform_detect
    arch="$P_ARCH"
    case "$arch" in
        amd64) url="$CHROME_URL_AMD64" ;;
        arm64) url="$CHROME_URL_ARM64" ;;
        *) log_error "Google Chrome DEB is not configured for $arch"; return "$EX_PLATFORM" ;;
    esac
    app_deb_tmp_dir >/dev/null || return "$EX_DOWNLOAD"
    deb="$(app_deb_tmp_file google-chrome-stable.deb)"
    http_get "$url" "$deb" || return "$EX_DOWNLOAD"
    # Google does not publish a SHA-256 for these direct DEBs; policy decides.
    verify_download "$deb" "" "" "google-chrome-stable.deb" "Google Chrome" || return "$EX_DOWNLOAD"
    deb_validate_arch "$deb" "$arch" || return "$EX_PACKAGE"
    pkg_install_deb "$deb" || return "$EX_PACKAGE"
    if ! app_chrome_check; then
        log_error "Chrome DEB installed but google-chrome-stable was not found"
        return "$EX_PACKAGE"
    fi
    version="$(pkg_installed_version google-chrome-stable)"
    pkg_record_install "google-chrome-stable" "$version" "$url"
    app_deb_cleanup
    log_success "Google Chrome installed ($version)"
}

app_chrome_configure() {
    local bin="$DESK_USER_HOME/.local/bin/chrome"
    local real
    real="$(command -v google-chrome-stable || true)"
    [[ -n "$real" ]] || {
        log_error "google-chrome-stable not found; cannot create wrapper"
        return 1
    }
    app_write_wrapper "chrome" "$real" "--disable-dev-shm-usage"
    app_rewrite_desktop_entries '*google*chrome*.desktop' "$bin" \
        "$DESK_USER_HOME/.local/share/applications" 0
    app_rewrite_desktop_entries 'google-chrome*.desktop' "$bin" \
        "$DESK_USER_HOME/.local/share/applications" 0
    app_write_bashrc_block
}

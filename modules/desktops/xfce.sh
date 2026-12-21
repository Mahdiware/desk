#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# XFCE desktop provider.

# shellcheck shell=bash

desktop_xfce_description() {
    printf 'Full XFCE desktop with terminal, file manager and utilities\n'
}

desktop_xfce_packages() {
    local -n out="$1"
    out=(
        xfce4 xfce4-goodies xfce4-terminal thunar mousepad ristretto file-roller
        dbus dbus-x11 xvfb xauth x11-xserver-utils
        fonts-dejavu-core fonts-liberation
        libgbm1 libegl1 libgl1
        curl ca-certificates openssl
        pulseaudio pulseaudio-utils
        greybird-gtk-theme elementary-xfce-icon-theme
        iproute2 xdg-utils python3 python3-xlib
        libxkbcommon-x11-0 libvulkan1 mesa-vulkan-drivers
    )
    local -a extra=()
    local value
    value="$(cfg_get EXTRA_PACKAGES 2>/dev/null || true)"
    if [[ -n "$value" ]]; then
        csv_to_array "$value" extra
        out+=("${extra[@]}")
    fi
}

desktop_xfce_session() {
    printf 'xfce4-session\n'
}

desktop_xfce_check() {
    command -v xfce4-session >/dev/null 2>&1
}

desktop_xfce_configure() {
    theme_apply "$(cfg_get THEME)"
}

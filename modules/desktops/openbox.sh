#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Openbox lightweight window manager provider.

# shellcheck shell=bash

desktop_openbox_description() {
    printf 'Lightweight Openbox window manager for low-memory containers\n'
}

desktop_openbox_packages() {
    local -n out="$1"
    out=(
        openbox obconf xterm python3-xdg
        dbus dbus-x11 xvfb xauth x11-xserver-utils
        fonts-dejavu-core fonts-liberation
        libgbm1 libegl1 libgl1
        curl ca-certificates
        pulseaudio pulseaudio-utils
        greybird-gtk-theme
        iproute2 xdg-utils python3 python3-xlib
        libxkbcommon-x11-0 libvulkan1 mesa-vulkan-drivers
    )
    local -a extra=()
    local value
    value="$(cfg_get OPENBOX_EXTRA_PACKAGES 2>/dev/null || true)"
    csv_to_array "$value" extra
    if (( ${#extra[@]} )); then out+=("${extra[@]}"); fi
    value="$(cfg_get EXTRA_PACKAGES 2>/dev/null || true)"
    if [[ -n "$value" ]]; then
        extra=()
        csv_to_array "$value" extra
        out+=("${extra[@]}")
    fi
}

desktop_openbox_session() {
    printf 'openbox-session\n'
}

desktop_openbox_check() {
    command -v openbox-session >/dev/null 2>&1
}

desktop_openbox_configure() {
    local dir="$DESK_USER_HOME/.config/openbox" panel_line
    mkdir -p "$dir"
    if is_true "$(cfg_get OPENBOX_PANEL)"; then
        if command -v tint2 >/dev/null 2>&1; then
            panel_line='tint2 &'
        else
            panel_line='# tint2 is not installed; set OPENBOX_PANEL=false or install it'
        fi
    else
        panel_line='# panel disabled by OPENBOX_PANEL=false'
    fi

    python3 - "$DESK_ROOT/templates/desktop/openbox-autostart.in" \
        "$dir/autostart" "$panel_line" <<'PY'
import sys
template, dest, panel_line = sys.argv[1:]
with open(template, encoding="utf-8") as fh:
    text = fh.read()
with open(dest, "w", encoding="utf-8") as fh:
    fh.write(text.replace("__PANEL_LINE__", panel_line))
PY

    if [[ ! -f "$dir/menu.xml" && -f /etc/xdg/openbox/menu.xml ]]; then
        cp /etc/xdg/openbox/menu.xml "$dir/menu.xml"
        log_info "installed default Openbox menu to $dir/menu.xml"
    fi
    theme_apply "$(cfg_get THEME)"
}

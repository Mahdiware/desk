#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# platform.sh - detection of the host environment.
#
# All detection results are cached and exposed as P_* globals. Overrides
# (DESK_OS_RELEASE, DESK_ARCH_OVERRIDE, DESK_MEMINFO, DESK_SYSTEMD_OVERRIDE)
# exist so tests can exercise detection without changing the host.

# shellcheck shell=bash

if [[ -n "${DESK_PLATFORM_LOADED:-}" ]]; then return 0; fi
DESK_PLATFORM_LOADED=1

P_OS_ID=""
P_OS_VERSION=""
P_OS_CODENAME=""
P_OS_PRETTY="unknown"
P_ARCH=""
P_PKG_MANAGER=""
P_CONTAINER=0
P_CLOUD_SHELL=0
P_CODESPACES=0
P_SYSTEMD=0
P_DISPLAY_SERVER="none"
P_GPU_INFO="unknown"
P_CPU_CORES=0
P_MEM_TOTAL_KB=0
P_DISK_AVAIL=""
P_PLATFORM_DETECTED=0

detect_os() {
    local file="${DESK_OS_RELEASE:-/etc/os-release}" line key value
    P_OS_ID="" P_OS_VERSION="" P_OS_CODENAME="" P_OS_PRETTY="unknown"
    if [[ -r "$file" ]]; then
        # Parse os-release without sourcing it: values may contain shell text.
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            [[ "$line" == *=* ]] || continue
            key="${line%%=*}"
            value="${line#*=}"
            value="${value%\"}"
            value="${value#\"}"
            case "$key" in
                ID) P_OS_ID="$value" ;;
                VERSION_ID) P_OS_VERSION="$value" ;;
                VERSION_CODENAME) P_OS_CODENAME="$value" ;;
                PRETTY_NAME) P_OS_PRETTY="$value" ;;
            esac
        done <"$file"
    fi
}

detect_arch() {
    if [[ -n "${DESK_ARCH_OVERRIDE:-}" ]]; then
        P_ARCH="$DESK_ARCH_OVERRIDE"
    elif command -v dpkg >/dev/null 2>&1; then
        P_ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"
    else
        case "$(uname -m)" in
            x86_64|amd64) P_ARCH="amd64" ;;
            aarch64|arm64) P_ARCH="arm64" ;;
            armv7l|armhf) P_ARCH="armhf" ;;
            *) P_ARCH="$(uname -m)" ;;
        esac
    fi
}

detect_pkg_manager() {
    P_PKG_MANAGER=""
    if command -v apt-get >/dev/null 2>&1; then
        P_PKG_MANAGER="apt-get"
    fi
}

detect_container() {
    P_CONTAINER=0
    if [[ -f /.dockerenv || -f /run/.containerenv || -n "${container:-}" ]]; then
        P_CONTAINER=1
    fi
    if (( P_CLOUD_SHELL )) || (( P_CODESPACES )); then
        P_CONTAINER=1
    fi
}

detect_cloud_shell() {
    P_CLOUD_SHELL=0
    if [[ "${CLOUD_SHELL:-}" == "true" || "${GOOGLE_CLOUD_SHELL:-}" == "true" \
          || -n "${WEB_HOST:-}" || -d "${DESK_USER_HOME}/.cloudshell" ]]; then
        P_CLOUD_SHELL=1
    fi
}

detect_codespaces() {
    P_CODESPACES=0
    if [[ "${CODESPACES:-}" == "true" \
          || -n "${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-}" ]]; then
        P_CODESPACES=1
    fi
}

detect_systemd() {
    P_SYSTEMD=0
    if [[ -n "${DESK_SYSTEMD_OVERRIDE:-}" ]]; then
        is_true "$DESK_SYSTEMD_OVERRIDE" && P_SYSTEMD=1
        return 0
    fi
    local pid1=""
    if [[ -r /proc/1/comm ]]; then
        read -r pid1 </proc/1/comm || true
    fi
    if [[ "$pid1" == "systemd" ]] && command -v systemctl >/dev/null 2>&1; then
        P_SYSTEMD=1
    fi
}

detect_display() {
    P_DISPLAY_SERVER="none"
    if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
        P_DISPLAY_SERVER="wayland"
    elif [[ -n "${DISPLAY:-}" ]]; then
        P_DISPLAY_SERVER="x11"
    elif command -v Xvfb >/dev/null 2>&1; then
        # A virtual X server can be started even when no display is present.
        P_DISPLAY_SERVER="xvfb-available"
    fi
}

detect_gpu() {
    P_GPU_INFO="none"
    local found=""
    if compgen -G '/dev/dri/renderD*' >/dev/null 2>&1; then
        found="dri"
    fi
    if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
        found="${found:+$found,}nvidia"
    fi
    if command -v vainfo >/dev/null 2>&1 && vainfo --display drm >/dev/null 2>&1; then
        found="${found:+$found,}vaapi"
    fi
    # Do not let a "no GPU" result become a non-zero function status: callers
    # run under `set -e` and detection must never abort them.
    [[ -n "$found" ]] && P_GPU_INFO="$found"
    return 0
}

detect_resources() {
    P_CPU_CORES="$(nproc 2>/dev/null || printf '1')"
    local meminfo="${DESK_MEMINFO:-/proc/meminfo}" line
    P_MEM_TOTAL_KB=0
    if [[ -r "$meminfo" ]]; then
        while IFS= read -r line; do
            if [[ "$line" == "MemTotal:"* ]]; then
                P_MEM_TOTAL_KB="$(awk '{print $2}' <<<"$line")"
                break
            fi
        done <"$meminfo"
    fi
    P_DISK_AVAIL=""
    if command -v df >/dev/null 2>&1; then
        P_DISK_AVAIL="$(df -h "${DESK_USER_HOME}" 2>/dev/null | awk 'NR==2 {print $4}')"
    fi
}

platform_detect() {
    (( P_PLATFORM_DETECTED )) && return 0
    detect_cloud_shell
    detect_codespaces
    detect_container
    detect_os
    detect_arch
    detect_pkg_manager
    detect_systemd
    detect_display
    detect_gpu
    detect_resources
    P_PLATFORM_DETECTED=1
}

platform_is_debian_like() {
    platform_detect
    [[ "$P_OS_ID" == "ubuntu" || "$P_OS_ID" == "debian" ]]
}

platform_arch_supported() {
    platform_detect
    [[ "$P_ARCH" == "amd64" || "$P_ARCH" == "arm64" ]]
}

# Strict compatibility gate for installation commands.
platform_check() {
    platform_detect
    local rc=0
    if ! platform_is_debian_like; then
        log_error "unsupported distribution: ${P_OS_PRETTY} (Debian/Ubuntu required)"
        rc=1
    fi
    if ! platform_arch_supported; then
        log_error "unsupported architecture: $P_ARCH (amd64/arm64 supported)"
        rc=1
    fi
    if [[ -z "$P_PKG_MANAGER" ]]; then
        log_error "no supported package manager found (apt-get required)"
        rc=1
    fi
    if (( ! P_SYSTEMD )); then
        log_info "systemd is not PID 1; user-space process groups will be used"
    fi
    if [[ "$P_GPU_INFO" == "none" ]]; then
        log_info "no hardware encoder detected; software encoding will be selected"
    fi
    return "$rc"
}

platform_summary() {
    platform_detect
    printf 'OS:              %s\n' "$P_OS_PRETTY"
    printf 'Distribution:    %s %s (%s)\n' "$P_OS_ID" "$P_OS_VERSION" "$P_OS_CODENAME"
    printf 'Architecture:    %s\n' "$P_ARCH"
    printf 'Package manager: %s\n' "${P_PKG_MANAGER:-none}"
    printf 'CPU cores:       %s\n' "$P_CPU_CORES"
    printf 'Memory:          %s\n' "$(human_mb "$P_MEM_TOTAL_KB")"
    printf 'Disk available:  %s\n' "${P_DISK_AVAIL:-unknown}"
    printf 'Container:       %s\n' "$(is_true "$P_CONTAINER" && printf yes || printf no)"
    printf 'Cloud Shell:     %s\n' "$(is_true "$P_CLOUD_SHELL" && printf yes || printf no)"
    printf 'Codespaces:      %s\n' "$(is_true "$P_CODESPACES" && printf yes || printf no)"
    printf 'systemd:         %s\n' "$(is_true "$P_SYSTEMD" && printf yes || printf no)"
    printf 'Display:         %s\n' "$P_DISPLAY_SERVER"
    printf 'GPU/encoder:     %s\n' "$P_GPU_INFO"
}

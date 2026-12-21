#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Selkies browser-streaming backend. Uses its own process lifecycle and
# keeps basic authentication enabled by default.

# shellcheck shell=bash

readonly SELKIES_REPO="selkies-project/selkies"
readonly SELKIES_PGID_FILE="$DESK_STATE_DIR/selkies.pgid"
readonly SELKIES_LOG_FILE="$DESK_STATE_DIR/selkies.log"
readonly SELKIES_PASSWORD_FILE="$DESK_STATE_DIR/selkies-password"

remote_selkies_description() {
    printf 'Browser-based desktop streaming (Cloud Shell Web Preview compatible)\n'
}

remote_selkies_check() {
    command -v selkies >/dev/null 2>&1
}

remote_selkies_install() {
    local arch json meta deb url sums="" digest="" tag asset
    platform_detect
    arch="$P_ARCH"
    if ! platform_arch_supported; then
        log_error "Selkies DEB resolution supports amd64/arm64 only (got $arch)"
        return "$EX_PLATFORM"
    fi

    json="$(app_tmp_file selkies-release.json)"
    meta="$(app_tmp_file selkies-asset.txt)"
    github_api_get "/repos/${SELKIES_REPO}/releases/latest" "$json" || return "$EX_DOWNLOAD"
    if ! github_select_asset "$json" "$arch" "" 0 "$meta"; then
        return "$EX_DOWNLOAD"
    fi
    read_release_meta "$meta" || return "$EX_DOWNLOAD"
    tag="$DESK_RELEASE_TAG" asset="$DESK_RELEASE_ASSET" url="$DESK_RELEASE_URL"
    digest="$DESK_RELEASE_DIGEST"

    app_deb_tmp_dir >/dev/null || return "$EX_DOWNLOAD"
    deb="$(app_deb_tmp_file "$asset")"
    http_get "$url" "$deb" || return "$EX_DOWNLOAD"

    if [[ -n "$DESK_RELEASE_SUMS_URL" ]]; then
        sums="$(app_tmp_file selkies-SHA256SUMS)"
        http_get "$DESK_RELEASE_SUMS_URL" "$sums" || return "$EX_DOWNLOAD"
    fi
    if ! verify_download "$deb" "$digest" "$sums" "$asset" "Selkies $tag"; then
        return "$EX_DOWNLOAD"
    fi
    deb_validate_arch "$deb" "$arch" || return "$EX_PACKAGE"
    pkg_install_deb "$deb" || return "$EX_PACKAGE"

    local installed
    installed="$(pkg_installed_version selkies)"
    if [[ -z "$installed" ]]; then
        log_error "Selkies installation could not be verified with dpkg"
        return "$EX_PACKAGE"
    fi
    pkg_record_install "selkies" "$installed" "$url"
    app_deb_cleanup
    log_success "installed Selkies $tag (dpkg $installed)"
}

remote_selkies_configure() {
    remote_configure_keys selkies \
        "PORT FPS BITRATE RESOLUTION ENCODING ORIGIN SELKIES_AUTH SELKIES_PUBLIC"
}

remote_selkies_validate_config() {
    local origin
    validate_port "$(cfg_get PORT)" || {
        log_error "invalid PORT: $(cfg_get PORT)"
        return "$EX_CONFIG"
    }
    validate_fps "$(cfg_get FPS)" || {
        log_error "invalid FPS: $(cfg_get FPS)"
        return "$EX_CONFIG"
    }
    validate_bitrate "$(cfg_get BITRATE)" || {
        log_error "invalid BITRATE: $(cfg_get BITRATE)"
        return "$EX_CONFIG"
    }
    validate_encoding "$(cfg_get ENCODING)" || {
        log_error "invalid ENCODING: $(cfg_get ENCODING)"
        return "$EX_CONFIG"
    }
    origin="$(cfg_get ORIGIN)"
    if [[ -n "$origin" ]] && ! validate_url "$origin"; then
        log_error "invalid ORIGIN URL: $origin"
        return "$EX_CONFIG"
    fi
    if [[ "$(cfg_get SELKIES_AUTH)" == "none" && "$(cfg_get SELKIES_PUBLIC)" == "true" ]]; then
        log_warn "SELKIES_AUTH=none with SELKIES_PUBLIC=true exposes an unauthenticated desktop"
        log_warn "this is an explicit opt-in; restrict network access yourself"
    fi
    return 0
}

# Generate a private password file once. Never log the password itself.
selkies_ensure_password() {
    if [[ "$(cfg_get SELKIES_AUTH)" != "basic" ]]; then return 0; fi
    if [[ ! -s "$SELKIES_PASSWORD_FILE" ]]; then
        private_dir "$DESK_STATE_DIR"
        if command -v openssl >/dev/null 2>&1; then
            openssl rand -hex 24 >"$SELKIES_PASSWORD_FILE"
        else
            tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32 >"$SELKIES_PASSWORD_FILE"
        fi
        chmod 600 "$SELKIES_PASSWORD_FILE"
    fi
}

# Build the environment array passed to `selkies session`. Kept as a pure
# helper (reads DESK_CFG only) so tests can verify FPS/bitrate/encoder/resolution
# enforcement without starting a real session.
# Usage: selkies_env_args OUT_ARRAY
selkies_env_args() {
    local -n out="$1"
    local fps bitrate encoding resolution origin port width height preset
    fps="$(cfg_get FPS)"
    bitrate="$(cfg_get BITRATE)"
    encoding="$(cfg_get ENCODING)"
    resolution="$(cfg_get RESOLUTION)"
    origin="$(cfg_get ORIGIN)"
    port="$(cfg_get PORT)"
    preset="$(cfg_get PRESET)"

    out=(
        "TZ=$(cfg_get TIMEZONE)"
        "SELKIES_FRAMERATE=${fps},8-60"
        "SELKIES_VIDEO_BITRATE=${bitrate},100-1000000"
        "SELKIES_USE_CPU=false"
        "SELKIES_CPU_ENCODE_THREADING=true"
        "SELKIES_DEBUG=false"
    )

    # Capability-aware encoder selection. Selkies probes the host at startup
    # and falls back to a software encoder when no hardware one is usable, so
    # hardware acceleration is never assumed here. Only `software` forces CPU.
    case "${encoding,,}" in
        software)
            out[3]="SELKIES_USE_CPU=true"
            out+=("SELKIES_ENCODER=h264enc")
            ;;
        hw|hardware|auto|none)
            out[3]="SELKIES_USE_CPU=false"
            ;;
    esac
    if [[ "$preset" == "low-bandwidth" ]]; then
        out[4]="SELKIES_CPU_ENCODE_THREADING=false"
    fi

    # RESOLUTION is honoured when SELKIES_FIXED_RESOLUTION=true. By default the
    # client negotiates resolution, which is important for mobile browsers.
    if is_true "$(cfg_get SELKIES_FIXED_RESOLUTION)" \
        && [[ "$resolution" =~ ^([0-9]{2,5})x([0-9]{2,5})$ ]]; then
        width="${BASH_REMATCH[1]}"
        height="${BASH_REMATCH[2]}"
        out+=(
            "SELKIES_MANUAL_RESOLUTION=true"
            "SELKIES_MANUAL_WIDTH=${width}"
            "SELKIES_MANUAL_HEIGHT=${height}"
        )
    fi

    if [[ -n "$origin" ]]; then
        out+=("SELKIES_ALLOWED_ORIGINS=$origin")
    elif [[ -n "${WEB_HOST:-}" ]]; then
        out+=("SELKIES_ALLOWED_ORIGINS=https://${port}-${WEB_HOST}")
    fi
}

remote_selkies_start() {
    local port fps bitrate encoding origin desktop session code public user
    remote_selkies_validate_config || return $?
    require_commands selkies curl ss || return "$EX_PLATFORM"
    selkies_ensure_password

    port="$(cfg_get PORT)"
    fps="$(cfg_get FPS)"
    bitrate="$(cfg_get BITRATE)"
    encoding="$(cfg_get ENCODING)"
    desktop="$(cfg_get DESKTOP)"
    session="$desktop"
    user="$(id -un)"

    if ! port_available_for_session "$port" "$SELKIES_PGID_FILE" "selkies"; then
        log_error "cannot start on port $port; see: desk logs"
        return "$EX_SERVICE"
    fi

    local -a env_args=()
    selkies_env_args env_args

    local -a cmd=(
        env -u DISPLAY -u WAYLAND_DISPLAY -u XAUTHORITY
        -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS
        -u PULSE_SERVER -u PULSE_RUNTIME_PATH
        "${env_args[@]}"
        "$(command -v selkies)" session "--session=${session}"
        "--port=${port}" --enable-https=false
    )
    public="$(cfg_get SELKIES_PUBLIC)"
    if is_true "$public"; then cmd+=(--public); fi
    if [[ "$(cfg_get SELKIES_AUTH)" == "basic" ]]; then
        cmd+=(--enable-basic-auth=true "--basic-auth-user=${user}"
              "--basic-auth-password-file=${SELKIES_PASSWORD_FILE}")
    else
        cmd+=(--enable-basic-auth=false)
    fi

    log_info "starting Selkies session: $desktop on port $port"
    if ! service_launch "$SELKIES_PGID_FILE" "$SELKIES_LOG_FILE" "selkies" "${cmd[@]}"; then
        return "$EX_SERVICE"
    fi

    if ! wait_http_ready "$port" 90; then
        log_error "Selkies did not become ready on port $port"
        service_tail_log "$SELKIES_LOG_FILE" 100
        remote_selkies_stop || true
        return "$EX_SERVICE"
    fi
    if ! pgroup_matches "$(cat "$SELKIES_PGID_FILE")" "selkies"; then
        log_error "Selkies process group disappeared during startup"
        service_tail_log "$SELKIES_LOG_FILE" 100
        return "$EX_SERVICE"
    fi
    code="$(http_status "$port")"

    printf '\n============================================================\n'
    printf ' XFCE/Openbox desktop + SELKIES is running\n'
    printf '============================================================\n'
    printf 'Desktop:       %s\n' "$desktop"
    printf 'Port:          %s\n' "$port"
    printf 'Frame rate:    %s FPS initial\n' "$fps"
    printf 'Bitrate:       %s Kbps initial\n' "$bitrate"
    printf 'Encoding:      %s\n' "$encoding"
    printf 'HTTP status:   %s\n' "$code"
    if [[ "$(cfg_get SELKIES_AUTH)" == "basic" ]]; then
        printf 'Login:         user %s, password below (generated, stored 0600)\n' "$user"
        printf 'Password:      %s\n' "$(cat "$SELKIES_PASSWORD_FILE")"
    else
        printf 'Authentication: DISABLED by configuration (SELKIES_AUTH=none)\n'
    fi
    printf '\nDesktop URL:   %s\n' "$(preview_url "$port")"
    printf 'Open Web Preview and select port %s if no URL is available.\n' "$port"
    printf '============================================================\n'
}

remote_selkies_stop() {
    if service_stop "$SELKIES_PGID_FILE" "selkies"; then
        log_success "Selkies session stopped"
    else
        return "$EX_SERVICE"
    fi
}

remote_selkies_status() {
    local port code
    port="$(cfg_get PORT)"
    service_status "$SELKIES_PGID_FILE" "selkies" || return 1
    code="$(http_status "$port")"
    printf 'Desktop:        %s\n' "$(cfg_get DESKTOP)"
    printf 'Remote mode:    Selkies\n'
    printf 'Port:           %s\n' "$port"
    printf 'HTTP status:    %s\n' "$code"
    printf 'Resolution:     %s (fixed: %s)\n' "$(cfg_get RESOLUTION)" \
        "$(cfg_get SELKIES_FIXED_RESOLUTION)"
    printf 'Authentication: %s\n' "$(cfg_get SELKIES_AUTH)"
    printf 'OpenCode:       %s\n' "$(app_installed_label opencode)"
    printf 'URL:           %s\n' "$(preview_url "$port")"
    # Selkies forks its actual server into a child group; verify the real
    # listener and HTTP response rather than requiring the recorded PGID.
    [[ "$code" != "000" ]] && port_in_use "$port"
}

remote_selkies_url() {
    preview_url "$(cfg_get PORT)"
}

# Non-destructive readiness checks for `remote test selkies`.
remote_selkies_test() {
    local rc=0 port
    remote_selkies_validate_config || rc=1
    if require_commands selkies curl ss; then
        log_info "selkies binary: $(command -v selkies)"
        if command -v timeout >/dev/null 2>&1; then
            local version
            version="$(timeout 15 selkies --version 2>/dev/null | head -1)"
            if [[ -n "$version" ]]; then
                log_info "$version"
            else
                log_error "selkies --version produced no output"
                rc=1
            fi
        fi
    else
        rc=1
    fi
    port="$(cfg_get PORT)"
    if port_in_use "$port"; then
        if [[ -s "$SELKIES_PGID_FILE" ]] \
            && pgroup_matches "$(cat "$SELKIES_PGID_FILE")" selkies; then
            log_info "port $port is held by the existing Selkies session"
        else
            log_error "port $port is occupied by an unrelated process"
            rc=1
        fi
    else
        log_info "port $port is free"
    fi
    if [[ "$(cfg_get SELKIES_AUTH)" == "none" && "$(cfg_get SELKIES_PUBLIC)" == "true" ]]; then
        log_warn "unauthenticated public Selkies session is explicitly configured"
    fi
    return "$rc"
}

#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# network.sh - non-destructive port inspection and preview URL helpers.
#
# This module NEVER kills a process. A port conflict is reported with the
# owning PID(s) and command line so the user can decide what to do.

# shellcheck shell=bash

if [[ -n "${DESK_NETWORK_LOADED:-}" ]]; then return 0; fi
DESK_NETWORK_LOADED=1

: "${DESK_SS:=ss}"
DESK_PORT_CONFLICT_DETAIL=""

port_in_use() {
    local port="$1"
    [[ -n "$("$DESK_SS" -H -ltn "sport = :$port" 2>/dev/null)" ]]
}

port_pids() {
    local port="$1"
    "$DESK_SS" -H -ltnp "sport = :$port" 2>/dev/null \
        | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u
}

port_detail() {
    local port="$1"
    "$DESK_SS" -ltnp "sport = :$port" 2>/dev/null || true
}

# Generic TCP readiness probe (works for non-HTTP services such as VNC).
# The ss check comes first so services bound only to ::1 are detected too.
wait_port_ready() {
    local port="$1" tries="${2:-30}" i
    for (( i = 0; i < tries; i++ )); do
        if port_in_use "$port"; then
            return 0
        fi
        if ( exec 3<>"/dev/tcp/127.0.0.1/$port" ) 2>/dev/null; then
            return 0
        fi
        sleep 1
    done
    return 1
}

# True when PORT is listening and one of its owning PIDs belongs to PGID.
# Ownership is checked with the same revalidated PGID that process.sh uses, so
# a recycled PID can never make us claim a service is ours.
port_held_by_pgid() {
    local port="$1" pgid="$2" pid
    [[ "$pgid" =~ ^[0-9]+$ ]] || return 1
    port_in_use "$port" || return 1
    while IFS= read -r pid; do
        [[ -n "$pid" ]] || continue
        [[ "$(pgid_of_pid "$pid")" == "$pgid" ]] && return 0
    done < <(port_pids "$port")
    return 1
}

http_status() {
    local port="$1" path="${2:-/}" code
    code="$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 1 --max-time 3 \
        "http://127.0.0.1:${port}${path}" 2>/dev/null || true)"
    printf '%s\n' "${code:-000}"
}

# Cloud Shell Web Preview and Codespaces both expose a port through a proxy.
preview_url() {
    local port="$1"
    if [[ -n "${WEB_HOST:-}" ]]; then
        printf 'https://%s-%s\n' "$port" "$WEB_HOST"
    elif [[ -n "${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-}" ]]; then
        printf 'https://%s-%s\n' "$port" "$GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN"
    else
        printf 'not available; forward port %s with your environment preview tool\n' "$port"
    fi
}

# Return success when the port is free, or when it is already held by the
# session identified by PGID_FILE and MATCH_PATTERN.
port_available_for_session() {
    local port="$1" pgid_file="$2" pattern="$3" hint="${4:---port}"
    local pgid="" pid detail="" name
    port_in_use "$port" || return 0
    if [[ -s "$pgid_file" ]]; then
        pgid="$(cat "$pgid_file")"
        if [[ "$pgid" =~ ^[0-9]+$ ]] && pgroup_matches "$pgid" "$pattern"; then
            return 0
        fi
    fi
    while IFS= read -r pid; do
        [[ -n "$pid" ]] || continue
        name="$(ps -o comm= -p "$pid" 2>/dev/null || printf 'unknown')"
        detail+="  PID ${pid} (${name})"$'\n'
    done < <(port_pids "$port")
    [[ -n "$detail" ]] || detail="  (owner could not be identified)"$'\n'
    DESK_PORT_CONFLICT_DETAIL="port $port is already in use by unrelated process(es):"$'\n'"${detail}"
    DESK_PORT_CONFLICT_DETAIL+="$(port_detail "$port")"
    log_error "port $port is occupied by a process this tool does not own"
    log_error "refusing to kill it. Stop it yourself or choose another port ($hint)."
    return 1
}

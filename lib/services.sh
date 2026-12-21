#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# services.sh - detached process-group session primitives.
#
# Backends decide *what* to run; this module only handles *how* to run it
# detached, record its PGID, and shut it down safely.

# shellcheck shell=bash

if [[ -n "${DESK_SERVICES_LOADED:-}" ]]; then return 0; fi
DESK_SERVICES_LOADED=1

# Usage: service_launch PGID_FILE LOG_FILE MATCH_PATTERN COMMAND...
service_launch() {
    local pgid_file="$1" log_file="$2" pattern="$3"
    shift 3
    local pid="" pgid="" i
    private_dir "${pgid_file%/*}"
    mkdir -p "${log_file%/*}"

    nohup setsid "$@" >>"$log_file" 2>&1 </dev/null &
    pid=$!
    for (( i = 0; i < 30; i++ )); do
        pgid="$(pgid_of_pid "$pid")"
        [[ "$pgid" == "$pid" ]] && break
        sleep 0.1
    done
    if [[ "$pgid" != "$pid" ]]; then
        log_error "could not create a dedicated process group for the session"
        kill -TERM "$pid" 2>/dev/null || true
        return 1
    fi
    write_pgid "$pgid_file" "$pgid"
    log_info "session launched in process group $pgid"
    printf '%s\n' "$pgid"
}

# Usage: service_stop PGID_FILE MATCH_PATTERN [GRACE_SECONDS]
service_stop() {
    local pgid_file="$1" pattern="$2" grace="${3:-15}" pgid=""
    if ! pgid="$(read_pgid "$pgid_file")"; then
        log_info "no active session (no valid PID file)"
        return 0
    fi
    if ! pgroup_matches "$pgid" "$pattern"; then
        log_warn "stale PID file: process group $pgid is not a '$pattern' session"
        clear_pgid "$pgid_file"
        return 0
    fi
    log_info "stopping session in process group $pgid"
    if pgroup_stop "$pgid" "$pattern" "$grace"; then
        clear_pgid "$pgid_file"
        return 0
    fi
    return 1
}

# Usage: service_status PGID_FILE MATCH_PATTERN
service_status() {
    local pgid_file="$1" pattern="$2" pgid=""
    if ! pgid="$(read_pgid "$pgid_file")"; then
        printf 'stopped (no valid PID file)\n'
        return 1
    fi
    if ! pgroup_matches "$pgid" "$pattern"; then
        printf 'stopped (stale PID file)\n'
        clear_pgid "$pgid_file"
        return 1
    fi
    printf 'running (process group %s)\n' "$pgid"
    return 0
}

service_tail_log() {
    local file="$1" lines="${2:-80}"
    if [[ -s "$file" ]]; then
        tail -n "$lines" "$file"
    else
        printf '(no log output yet: %s)\n' "$file"
    fi
}

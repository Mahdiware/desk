#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# process.sh - process-group helpers for user-space sessions.
#
# A recorded PGID is only trusted after its members still match the expected
# process pattern. This guards against PID/PGID reuse after a crash.

# shellcheck shell=bash

if [[ -n "${DESK_PROCESS_LOADED:-}" ]]; then return 0; fi
DESK_PROCESS_LOADED=1

pgid_of_pid() {
    local pgid
    pgid="$(ps -o pgid= -p "$1" 2>/dev/null | tr -d '[:space:]')"
    printf '%s\n' "$pgid"
}

pgroup_alive() {
    local pgid="$1"
    [[ "$pgid" =~ ^[0-9]+$ ]] && (( 10#$pgid > 1 )) || return 1
    kill -0 -- "-$pgid" 2>/dev/null
}

pgroup_matches() {
    local pgid="$1" pattern="$2"
    [[ "$pgid" =~ ^[0-9]+$ ]] || return 1
    [[ -n "$pattern" ]] || return 1
    ps -eo pgid=,args= 2>/dev/null | awk -v id="$pgid" -v pat="$pattern" '
        $1 == id && index($0, pat) { found = 1 }
        END { exit !found }
    '
}

# Graceful TERM, then KILL only if the group is still alive AND still matches.
pgroup_stop() {
    local pgid="$1" pattern="$2" grace="${3:-15}" i
    if [[ ! "$pgid" =~ ^[0-9]+$ ]] || (( 10#$pgid <= 1 )); then
        log_error "invalid process group id: $pgid"
        return 1
    fi
    pgroup_alive "$pgid" || return 0
    if ! pgroup_matches "$pgid" "$pattern"; then
        log_error "process group $pgid no longer matches '$pattern'; refusing to signal it"
        return 1
    fi
    log_info "sending TERM to process group $pgid ($pattern)"
    kill -TERM -- "-$pgid" 2>/dev/null || true
    for (( i = 0; i < grace; i++ )); do
        pgroup_alive "$pgid" || return 0
        sleep 1
    done
    if pgroup_alive "$pgid"; then
        if ! pgroup_matches "$pgid" "$pattern"; then
            log_error "process group $pgid changed identity during shutdown; not killing"
            return 1
        fi
        log_warn "process group $pgid did not exit; sending KILL"
        kill -KILL -- "-$pgid" 2>/dev/null || true
    fi
    pgroup_alive "$pgid" && return 1
    return 0
}

write_pgid() {
    local file="$1" pgid="$2"
    if [[ ! "$pgid" =~ ^[0-9]+$ ]] || (( 10#$pgid <= 1 )); then
        log_error "refusing to write invalid PGID: $pgid"
        return 1
    fi
    private_dir "${file%/*}"
    ( umask 077; printf '%s\n' "$pgid" >"$file" )
}

# Print the recorded PGID. Clears and fails on stale/invalid files.
read_pgid() {
    local file="$1" pgid
    [[ -s "$file" ]] || return 1
    pgid="$(tr -d '[:space:]' <"$file")"
    if [[ ! "$pgid" =~ ^[0-9]+$ ]] || (( 10#$pgid <= 1 )); then
        log_warn "removing invalid PID file: $file"
        rm -f "$file"
        return 1
    fi
    printf '%s\n' "$pgid"
}

clear_pgid() {
    local file="$1"
    rm -f "$file"
}

wait_http_ready() {
    local port="$1" tries="${2:-60}" i code
    for (( i = 0; i < tries; i++ )); do
        code="$(http_status "$port")"
        [[ "$code" != "000" ]] && return 0
        sleep 1
    done
    return 1
}

#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# logging.sh - centralized logging, verbosity, colour and progress reporting.

# shellcheck shell=bash

if [[ -n "${DESK_LOGGING_LOADED:-}" ]]; then return 0; fi
DESK_LOGGING_LOADED=1

: "${DESK_VERBOSE:=0}"
: "${DESK_QUIET:=0}"
: "${DESK_NO_COLOR:=0}"

DESK_LOG_STEP=0
DESK_LOG_TOTAL=1

# Colours are only used on an interactive TTY when not explicitly disabled.
logging_init_colors() {
    if (( DESK_NO_COLOR )) || [[ ! -t 1 ]] || [[ "${TERM:-dumb}" == "dumb" ]]; then
        DESK_C_RESET="" DESK_C_BOLD="" DESK_C_CYAN="" DESK_C_GREEN=""
        DESK_C_YELLOW="" DESK_C_RED="" DESK_C_DIM=""
        DESK_PROGRESS_TTY=0
    else
        DESK_C_RESET=$'\033[0m' DESK_C_BOLD=$'\033[1m' DESK_C_CYAN=$'\033[36m'
        DESK_C_GREEN=$'\033[32m' DESK_C_YELLOW=$'\033[33m' DESK_C_RED=$'\033[31m'
        DESK_C_DIM=$'\033[2m'
        DESK_PROGRESS_TTY=1
    fi
}
logging_init_colors

log_init() {
    mkdir -p "$DESK_STATE_DIR"
    ( umask 077; : >>"$DESK_LOG_FILE" )
}

# Write a timestamped line to the setup log (never to stdout).
log_file() {
    local level="$1"
    shift
    (( DESK_VERBOSE )) || [[ "$level" != "DEBUG" ]] || return 0
    mkdir -p "$DESK_STATE_DIR" 2>/dev/null || true
    printf '%s [%s] %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$level" "$*" >>"$DESK_LOG_FILE" 2>/dev/null || true
}

log_info() {
    log_file INFO "$*"
    if (( DESK_VERBOSE )) && (( ! DESK_QUIET )); then
        printf '%s%s%s\n' "$DESK_C_DIM" "$*" "$DESK_C_RESET"
    fi
}

log_success() {
    log_file OK "$*"
    (( DESK_QUIET )) || printf '%s✓%s %s\n' "$DESK_C_GREEN" "$DESK_C_RESET" "$*"
}

log_warn() {
    log_file WARN "$*"
    (( DESK_QUIET )) || printf '%swarning:%s %s\n' "$DESK_C_YELLOW" "$DESK_C_RESET" "$*" >&2
}

log_error() {
    log_file ERROR "$*"
    printf '%serror:%s %s\n' "$DESK_C_RED" "$DESK_C_RESET" "$*" >&2
}

log_debug() {
    (( DESK_VERBOSE )) || return 0
    log_file DEBUG "$*"
    (( DESK_QUIET )) || printf '%s[debug]%s %s\n' "$DESK_C_DIM" "$DESK_C_RESET" "$*"
}

# In-place progress line for long installation steps.
progress_render() {
    local label="$1" frame="${2:-}"
    local filled=$(( DESK_LOG_STEP * 18 / DESK_LOG_TOTAL ))
    local empty=$(( 18 - filled ))
    local bar
    bar="$(printf '%*s' "$filled" '' | tr ' ' '#')$(printf '%*s' "$empty" '' | tr ' ' '.')"
    if (( DESK_PROGRESS_TTY )); then
        printf '\r\033[2K%s[%s%s%s] %s/%s %s %s' \
            "$DESK_C_CYAN" "$DESK_C_BOLD" "$bar" "$DESK_C_RESET" \
            "$DESK_LOG_STEP" "$DESK_LOG_TOTAL" "$frame" "$label"
    else
        printf '[%s/%s] %s\n' "$DESK_LOG_STEP" "$DESK_LOG_TOTAL" "$label"
    fi
}

progress_clear() {
    (( DESK_PROGRESS_TTY )) && printf '\r\033[2K'
    return 0
}

progress_finish() {
    local label="$1" ok="$2"
    if (( ok )); then
        if (( DESK_PROGRESS_TTY )); then
            printf '\r\033[2K%s✓%s %s\n' "$DESK_C_GREEN" "$DESK_C_RESET" "$label"
        else
            printf '  %sdone%s\n' "$DESK_C_GREEN" "$DESK_C_RESET"
        fi
    else
        if (( DESK_PROGRESS_TTY )); then
            printf '\r\033[2K%s✗%s %s (failed)\n' "$DESK_C_RED" "$DESK_C_RESET" "$label"
        else
            printf '  %sfailed%s\n' "$DESK_C_RED" "$DESK_C_RESET"
        fi
    fi
}

# Run a step with output redirected to the setup log, showing progress.
# Usage: run_step LABEL COMMAND [ARGS...]
run_step() {
    local label="$1"
    shift
    DESK_LOG_STEP=$(( DESK_LOG_STEP + 1 ))
    log_file INFO "STEP: $label"

    if (( DESK_PROGRESS_TTY )); then
        local -a frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
        local pid idx=0 rc=0
        ( "$@" ) >>"$DESK_LOG_FILE" 2>&1 &
        pid=$!
        while kill -0 "$pid" 2>/dev/null; do
            progress_render "$label" "${frames[$((idx % ${#frames[@]}))]}"
            idx=$(( idx + 1 ))
            sleep 0.12
        done
        wait "$pid" || rc=$?
        if (( rc == 0 )); then
            progress_finish "$label" 1
        else
            progress_finish "$label" 0
            log_error "Step failed: $label (exit $rc); see $DESK_LOG_FILE"
            return "$rc"
        fi
    else
        progress_render "$label"
        local rc=0
        ( "$@" ) >>"$DESK_LOG_FILE" 2>&1 || rc=$?
        if (( rc == 0 )); then
            progress_finish "$label" 1
        else
            progress_finish "$label" 0
            log_error "Step failed: $label (exit $rc); see $DESK_LOG_FILE"
            return "$rc"
        fi
    fi
}

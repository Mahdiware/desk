#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# logging.sh - centralized logging, verbosity, colour and progress reporting.

# shellcheck shell=bash

if [[ -n "${CSD_LOGGING_LOADED:-}" ]]; then return 0; fi
CSD_LOGGING_LOADED=1

: "${CSD_VERBOSE:=0}"
: "${CSD_QUIET:=0}"
: "${CSD_NO_COLOR:=0}"

CSD_LOG_STEP=0
CSD_LOG_TOTAL=1

# Colours are only used on an interactive TTY when not explicitly disabled.
logging_init_colors() {
    if (( CSD_NO_COLOR )) || [[ ! -t 1 ]] || [[ "${TERM:-dumb}" == "dumb" ]]; then
        CSD_C_RESET="" CSD_C_BOLD="" CSD_C_CYAN="" CSD_C_GREEN=""
        CSD_C_YELLOW="" CSD_C_RED="" CSD_C_DIM=""
        CSD_PROGRESS_TTY=0
    else
        CSD_C_RESET=$'\033[0m' CSD_C_BOLD=$'\033[1m' CSD_C_CYAN=$'\033[36m'
        CSD_C_GREEN=$'\033[32m' CSD_C_YELLOW=$'\033[33m' CSD_C_RED=$'\033[31m'
        CSD_C_DIM=$'\033[2m'
        CSD_PROGRESS_TTY=1
    fi
}
logging_init_colors

log_init() {
    mkdir -p "$CSD_STATE_DIR"
    ( umask 077; : >>"$CSD_LOG_FILE" )
}

# Write a timestamped line to the setup log (never to stdout).
log_file() {
    local level="$1"
    shift
    (( CSD_VERBOSE )) || [[ "$level" != "DEBUG" ]] || return 0
    mkdir -p "$CSD_STATE_DIR" 2>/dev/null || true
    printf '%s [%s] %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$level" "$*" >>"$CSD_LOG_FILE" 2>/dev/null || true
}

log_info() {
    log_file INFO "$*"
    if (( CSD_VERBOSE )) && (( ! CSD_QUIET )); then
        printf '%s%s%s\n' "$CSD_C_DIM" "$*" "$CSD_C_RESET"
    fi
}

log_success() {
    log_file OK "$*"
    (( CSD_QUIET )) || printf '%s✓%s %s\n' "$CSD_C_GREEN" "$CSD_C_RESET" "$*"
}

log_warn() {
    log_file WARN "$*"
    (( CSD_QUIET )) || printf '%swarning:%s %s\n' "$CSD_C_YELLOW" "$CSD_C_RESET" "$*" >&2
}

log_error() {
    log_file ERROR "$*"
    printf '%serror:%s %s\n' "$CSD_C_RED" "$CSD_C_RESET" "$*" >&2
}

log_debug() {
    (( CSD_VERBOSE )) || return 0
    log_file DEBUG "$*"
    (( CSD_QUIET )) || printf '%s[debug]%s %s\n' "$CSD_C_DIM" "$CSD_C_RESET" "$*"
}

# In-place progress line for long installation steps.
progress_render() {
    local label="$1" frame="${2:-}"
    local filled=$(( CSD_LOG_STEP * 18 / CSD_LOG_TOTAL ))
    local empty=$(( 18 - filled ))
    local bar
    bar="$(printf '%*s' "$filled" '' | tr ' ' '#')$(printf '%*s' "$empty" '' | tr ' ' '.')"
    if (( CSD_PROGRESS_TTY )); then
        printf '\r\033[2K%s[%s%s%s] %s/%s %s %s' \
            "$CSD_C_CYAN" "$CSD_C_BOLD" "$bar" "$CSD_C_RESET" \
            "$CSD_LOG_STEP" "$CSD_LOG_TOTAL" "$frame" "$label"
    else
        printf '[%s/%s] %s\n' "$CSD_LOG_STEP" "$CSD_LOG_TOTAL" "$label"
    fi
}

progress_clear() {
    (( CSD_PROGRESS_TTY )) && printf '\r\033[2K'
    return 0
}

progress_finish() {
    local label="$1" ok="$2"
    if (( ok )); then
        if (( CSD_PROGRESS_TTY )); then
            printf '\r\033[2K%s✓%s %s\n' "$CSD_C_GREEN" "$CSD_C_RESET" "$label"
        else
            printf '  %sdone%s\n' "$CSD_C_GREEN" "$CSD_C_RESET"
        fi
    else
        if (( CSD_PROGRESS_TTY )); then
            printf '\r\033[2K%s✗%s %s (failed)\n' "$CSD_C_RED" "$CSD_C_RESET" "$label"
        else
            printf '  %sfailed%s\n' "$CSD_C_RED" "$CSD_C_RESET"
        fi
    fi
}

# Run a step with output redirected to the setup log, showing progress.
# Usage: run_step LABEL COMMAND [ARGS...]
run_step() {
    local label="$1"
    shift
    CSD_LOG_STEP=$(( CSD_LOG_STEP + 1 ))
    log_file INFO "STEP: $label"

    if (( CSD_PROGRESS_TTY )); then
        local -a frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
        local pid idx=0 rc=0
        ( "$@" ) >>"$CSD_LOG_FILE" 2>&1 &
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
            log_error "Step failed: $label (exit $rc); see $CSD_LOG_FILE"
            return "$rc"
        fi
    else
        progress_render "$label"
        local rc=0
        ( "$@" ) >>"$CSD_LOG_FILE" 2>&1 || rc=$?
        if (( rc == 0 )); then
            progress_finish "$label" 1
        else
            progress_finish "$label" 0
            log_error "Step failed: $label (exit $rc); see $CSD_LOG_FILE"
            return "$rc"
        fi
    fi
}

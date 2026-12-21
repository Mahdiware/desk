#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# management.sh - backup/restore, non-destructive backend/desktop tests,
# security audit, configuration validation, password rotation, session info
# and observed-resource reporting. All commands are user-space only.

# shellcheck shell=bash
# shellcheck disable=SC2034

if [[ -n "${DESK_MANAGEMENT_LOADED:-}" ]]; then return 0; fi
DESK_MANAGEMENT_LOADED=1

# ---------------------------------------------------------------------------
# backup / restore
# ---------------------------------------------------------------------------

desk_default_backup_path() {
    printf '%s/backup-%s.tar.gz\n' "$DESK_STATE_DIR" "$(date -u '+%Y%m%dT%H%M%SZ')"
}

_desk_cleanup_backup_stage() {
    [[ -n "${DESK_BACKUP_STAGE:-}" && -d "$DESK_BACKUP_STAGE" ]] && rm -rf -- "$DESK_BACKUP_STAGE"
    return 0
}

cmd_backup() {
    local archive="" force=0 stage tmp
    while (( $# )); do
        case "$1" in
            -o|--output) [[ $# -ge 2 ]] || { log_error "--output requires a path"; return "$EX_USAGE"; }
                         archive="$2"; shift 2 ;;
            --force)     force=1; shift ;;
            -h|--help)   printf 'Usage: backup [-o ARCHIVE] [--force]\n'; return 0 ;;
            *) log_error "unknown backup option: $1"; return "$EX_USAGE" ;;
        esac
    done
    [[ -n "$archive" ]] || archive="$(desk_default_backup_path)"
    if [[ -e "$archive" ]] && (( ! force )); then
        log_error "archive already exists: $archive (use --force to replace)"
        return "$EX_ERROR"
    fi
    private_dir "${archive%/*}"
    stage="$(mktemp -d "${TMPDIR:-/tmp}/desk-backup.XXXXXXXX")"
    DESK_BACKUP_STAGE="$stage"
    desk_register_cleanup "_desk_cleanup_backup_stage"
    mkdir -p "$stage/config" "$stage/state"
    if [[ -d "$DESK_CONFIG_DIR" ]]; then
        cp -a "$DESK_CONFIG_DIR/." "$stage/config/" 2>/dev/null || true
    fi
    # An explicit --config file may live outside the XDG config directory.
    if [[ -f "$DESK_CONFIG_FILE" && "$DESK_CONFIG_FILE" != "$DESK_CONFIG_DIR/"* ]]; then
        cp -a "$DESK_CONFIG_FILE" "$stage/config/desk.conf"
    fi
    if [[ -d "$DESK_STATE_DIR" ]]; then
        while IFS= read -r -d '' f; do
            cp -a "$f" "$stage/state/"
        done < <(find "$DESK_STATE_DIR" -maxdepth 1 -type f ! -name '*.log' -print0 2>/dev/null)
    fi
    tmp="$(mktemp "${archive}.XXXXXX")"
    if ! tar -czf "$tmp" -C "$stage" config state; then
        rm -f "$tmp"; rm -rf -- "$stage"
        log_error "could not create backup archive"
        return "$EX_ERROR"
    fi
    chmod 600 "$tmp"
    mv -f "$tmp" "$archive"
    rm -rf -- "$stage"
    log_success "backup saved to $archive"
    printf 'Archive: %s (%s bytes)\n' "$archive" "$(stat -c %s "$archive")"
    printf 'Contents: config/ and state/ (session logs excluded)\n'
    return "$EX_OK"
}

# Reject archives with traversal, absolute paths, devices or symlinks.
desk_archive_safe() {
    local archive="$1" entry
    while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue
        if [[ "$entry" == /* || "$entry" == .. || "$entry" == ../* \
              || "$entry" == */../* || "$entry" == */.. ]]; then
            log_error "unsafe archive entry: $entry"
            return 1
        fi
        case "$entry" in
            config/*|state/*|config|state) ;;
            *) log_error "unexpected archive entry: $entry"; return 1 ;;
        esac
    done < <(tar -tzf "$archive" 2>/dev/null)
    local meta
    while IFS= read -r meta; do
        [[ "${meta:0:1}" == l ]] && {
            log_error "symlink entry in archive is not allowed: $meta"
            return 1
        }
    done < <(tar -tvzf "$archive" 2>/dev/null)
    return 0
}

cmd_restore() {
    local archive="" force=0 yes=0 stage="" key backup_ts
    while (( $# )); do
        case "$1" in
            --force) force=1; shift ;;
            -y|--yes) yes=1; shift ;;
            -h|--help) printf 'Usage: restore ARCHIVE [--force] [--yes]\n'; return 0 ;;
            -*) log_error "unknown restore option: $1"; return "$EX_USAGE" ;;
            *) [[ -z "$archive" ]] || { log_error "only one archive may be given"; return "$EX_USAGE"; }
               archive="$1"; shift ;;
        esac
    done
    [[ -n "$archive" && -f "$archive" ]] || {
        log_error "archive not found: ${archive:-<none>}"; return "$EX_USAGE"; }
    desk_archive_safe "$archive" || return "$EX_CONFIG"

    stage="$(mktemp -d "${TMPDIR:-/tmp}/desk-restore.XXXXXXXX")"
    if ! tar -xzf "$archive" -C "$stage" >/dev/null 2>&1; then
        rm -rf -- "$stage"; log_error "could not extract archive"; return "$EX_CONFIG"
    fi
    # Validate the archived config before touching the live one.
    if [[ -f "$stage/config/desk.conf" ]]; then
        local -A parsed=()
        config_init_keys
        if ! cfg_parse_file "$stage/config/desk.conf" parsed; then
            rm -rf -- "$stage"; log_error "archived configuration is invalid; nothing restored"
            return "$EX_CONFIG"
        fi
    fi

    if (( ! force && ! yes )); then
        if [[ -t 0 ]]; then
            printf 'Restore config and state from %s? Existing files will be backed up. [y/N] ' "$archive"
            local answer=""; IFS= read -r answer || true
            [[ "${answer,,}" == y || "${answer,,}" == yes ]] || {
                rm -rf -- "$stage"; printf 'Restore cancelled.\n'; return "$EX_OK"; }
        else
            rm -rf -- "$stage"
            log_error "noninteractive restore requires --yes or --force"
            return "$EX_USAGE"
        fi
    fi

    backup_ts="$(date -u '+%Y%m%dT%H%M%SZ')"
    if [[ -f "$stage/config/desk.conf" ]]; then
        private_dir "$DESK_CONFIG_DIR"
        if [[ -f "$DESK_CONFIG_FILE" ]]; then
            cp -p "$DESK_CONFIG_FILE" "${DESK_CONFIG_FILE}.pre-restore.${backup_ts}"
        fi
        cp -a "$stage/config/." "$DESK_CONFIG_DIR/"
        if [[ "$DESK_CONFIG_FILE" != "$DESK_CONFIG_DIR/"* && -f "$stage/config/desk.conf" ]]; then
            cp -a "$stage/config/desk.conf" "$DESK_CONFIG_FILE"
        fi
        chmod 600 "$DESK_CONFIG_FILE"
    fi
    if [[ -d "$stage/state" ]]; then
        private_dir "$DESK_STATE_DIR"
        cp -a "$stage/state/." "$DESK_STATE_DIR/"
    fi
    rm -rf -- "$stage"
    log_success "restored from $archive"
    printf 'Previous config kept as %s.pre-restore.%s\n' "$DESK_CONFIG_FILE" "$backup_ts"
    printf 'Restart the session for restored settings to take effect.\n'
    return "$EX_OK"
}

# ---------------------------------------------------------------------------
# config validate
# ---------------------------------------------------------------------------

cmd_config_validate() {
    local file="${1:-$DESK_CONFIG_FILE}" rc=0
    (( $# > 1 )) && { log_error "usage: config validate [FILE]"; return "$EX_USAGE"; }
    [[ -f "$file" ]] || { log_error "config file not found: $file"; return "$EX_CONFIG"; }
    config_init_keys
    local -A defaults=() parsed=() effective=()
    cfg_parse_file "$DESK_ROOT/config/defaults.conf" defaults || return "$EX_CONFIG"
    if ! cfg_parse_file "$file" parsed; then
        log_error "configuration is invalid: $file"
        return "$EX_CONFIG"
    fi
    # Validate the effective set: defaults filled in for keys the file omits.
    local key
    for key in "${DESK_KNOWN_KEYS[@]}"; do
        effective["$key"]="${parsed[$key]:-${defaults[$key]:-}}"
        if ! validate_config_value "$key" "${effective[$key]}"; then
            log_error "invalid effective value for $key=${effective[$key]}"
            rc=1
        fi
    done
    if (( rc )); then return "$EX_CONFIG"; fi
    log_success "configuration is valid: $file"
    printf 'Keys: %s\n' "${#DESK_KNOWN_KEYS[@]}"
    return "$EX_OK"
}

# ---------------------------------------------------------------------------
# switching helpers
# ---------------------------------------------------------------------------

# Stop whichever session is currently running. Used by `desktop select` and
# `remote select` so a config change cannot leave a stale/conflicting session.
desk_stop_active_session() {
    local file pattern
    for file in "$SELKIES_PGID_FILE" "$VNC_PGID_FILE"; do
        [[ -s "$file" ]] || continue
        pattern=selkies
        [[ "$file" == "$VNC_PGID_FILE" ]] && pattern=vnc
        if pgroup_matches "$(cat "$file")" "$pattern"; then
            log_info "stopping active $pattern session before switching"
            service_stop "$file" "$pattern" >/dev/null 2>&1 || \
                log_warn "could not stop the active $pattern session"
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# provider tests (non-destructive)
# ---------------------------------------------------------------------------

desktop_test_one() {
    local name="${1:-$(cfg_get DESKTOP)}" binary rc=0
    (( ${#DESK_DESKTOP_IDS[@]} )) || desktops_init || return "$EX_ERROR"
    desktop_require "$name" || return "$EX_USAGE"
    if declare -F "desktop_${name}_test" >/dev/null; then
        "desktop_${name}_test"; return $?
    fi
    if desktop_check "$name"; then
        binary="$(desktop_session_binary "$name")"
        printf 'desktop %s: installed (session: %s)\n' "$name" "$(command -v "$binary" || printf missing)"
    else
        binary="$(desktop_session_binary "$name" 2>/dev/null || printf unknown)"
        log_error "desktop $name: session binary '$binary' is not installed"
        rc=1
    fi
    if [[ "$name" == openbox ]]; then
        log_info "OPENBOX_PANEL=$(cfg_get OPENBOX_PANEL); extra packages: $(cfg_get OPENBOX_EXTRA_PACKAGES)"
        if [[ -f "$DESK_USER_HOME/.config/openbox/autostart" ]]; then
            log_info "autostart present"
        else
            log_warn "autostart not generated yet"
        fi
    fi
    return "$rc"
}

remote_test_one() {
    local name="${1:-$(cfg_get REMOTE)}"
    (( ${#DESK_REMOTE_IDS[@]} )) || remotes_init || return "$EX_ERROR"
    remote_require "$name" || return "$EX_USAGE"
    local rc=0
    printf 'remote backend: %s\n' "$name"
    if declare -F "remote_${name}_test" >/dev/null; then
        "remote_${name}_test" || rc=$?
    else
        remote_validate "$name" || rc=$?
    fi
    (( rc == 0 )) && printf 'remote test: PASS (%s)\n' "$name" || printf 'remote test: FAIL (%s)\n' "$name"
    return "$rc"
}

# ---------------------------------------------------------------------------
# password rotation
# ---------------------------------------------------------------------------

cmd_password_rotate() {
    local target="${1:-}" restart=0 backend warn_mismatch=1
    [[ "$target" == "--restart" ]] && { restart=1; target="${2:-}"; }
    backend="$(cfg_get REMOTE)"
    case "$target" in
        ""|selkies|vnc|novnc) ;;
        *) log_error "unknown password target: $target (use selkies, vnc or novnc)"; return "$EX_USAGE" ;;
    esac
    # novnc shares the VNC password and process group.
    [[ "$target" == novnc ]] && target=vnc
    if [[ -z "$target" ]]; then target="$backend"; fi
    [[ "$target" == novnc ]] && target=vnc
    if [[ "$target" == vnc && "$backend" == novnc ]]; then warn_mismatch=0; fi
    if (( warn_mismatch )) && [[ "$target" != "$backend" ]]; then
        log_warn "rotating $target password while the selected backend is $backend"
    fi
    case "$target" in
        selkies)
            [[ "$(cfg_get SELKIES_AUTH)" == basic ]] || {
                log_error "SELKIES_AUTH is not basic; no password is in use"; return "$EX_CONFIG"; }
            rm -f "$SELKIES_PASSWORD_FILE"
            selkies_ensure_password || return "$EX_ERROR"
            chmod 600 "$SELKIES_PASSWORD_FILE"
            printf 'New Selkies password: %s\n' "$(cat "$SELKIES_PASSWORD_FILE")"
            ;;
        vnc)
            [[ "$(cfg_get VNC_AUTH)" == password ]] || {
                log_error "VNC_AUTH is not password; no password is in use"; return "$EX_CONFIG"; }
            require_commands x11vnc || return "$EX_PLATFORM"
            rm -f "$VNC_PASSWORD_FILE" "$VNC_PLAIN_PASSWORD_FILE"
            vnc_ensure_password || return "$EX_ERROR"
            printf 'New VNC password: %s\n' "$(cat "$VNC_PLAIN_PASSWORD_FILE")"
            ;;
    esac
    log_warn "running sessions read their password at startup; restart is required"
    if (( restart )); then
        local pgid_file
        [[ "$target" == selkies ]] && pgid_file="$SELKIES_PGID_FILE" || pgid_file="$VNC_PGID_FILE"
        if [[ -s "$pgid_file" ]]; then
            session_stop >/dev/null 2>&1 || true
            session_start || return $?
            log_success "session restarted with the new password"
        else
            log_info "no active session to restart"
        fi
    fi
    return "$EX_OK"
}

# ---------------------------------------------------------------------------
# session info and observed resource reporting
# ---------------------------------------------------------------------------

# Sum CPU/memory/RSS for a session leader and all of its descendants. Some
# backends (notably `selkies session`) fork a child process group that actually
# runs the server, X server and desktop, so counting only the recorded PGID
# would badly under-report usage.
session_info_processes() {
    local root="$1"
    [[ "$root" =~ ^[0-9]+$ ]] || { printf '0 0.0 0.0 0\n'; return 0; }
    ps -eo pid=,ppid=,pgid=,pcpu=,pmem=,rss= 2>/dev/null | awk -v root="$root" '
        {
            pid = $1; par[pid] = $2; cpu[pid] = $4; mem[pid] = $5; rss[pid] = $6
            ids[NR] = pid
        }
        END {
            keep[root] = 1
            for (round = 0; round < 12; round++)
                for (j = 1; j <= NR; j++)
                    if (keep[par[ids[j]]]) keep[ids[j]] = 1
            for (j = 1; j <= NR; j++) {
                if (keep[ids[j]]) {
                    n++; c += cpu[ids[j]]; m += mem[ids[j]]; r += rss[ids[j]]
                }
            }
            printf "%d %.1f %.1f %d\n", n, c, m, r
        }'
}

cmd_session_info() {
    local backend pgid_file pgid="" port proc_state n cpu mem rss pattern
    backend="$(cfg_get REMOTE)"
    if [[ "$backend" == selkies ]]; then
        pgid_file="$SELKIES_PGID_FILE"; pattern=selkies; port="$(cfg_get PORT)"
    else
        pgid_file="$VNC_PGID_FILE"; pattern=vnc
        # In noVNC mode the preview port is PORT; VNC_PORT stays raw VNC.
        if [[ "$backend" == novnc ]]; then
            port="$(cfg_get PORT)"
        else
            port="$(cfg_get VNC_PORT)"
        fi
    fi
    printf 'Backend:        %s\n' "$backend"
    printf 'Remote mode:    %s\n' "$backend"
    printf 'Desktop:        %s\n' "$(cfg_get DESKTOP)"
    printf 'Port:           %s\n' "$port"
    if [[ "$backend" == vnc || "$backend" == novnc ]]; then
        printf 'VNC port:       %s\n' "$(cfg_get VNC_PORT)"
    fi
    if [[ "$backend" == novnc ]]; then
        printf 'Web port:       %s\n' "$(cfg_get PORT)"
    fi
    printf 'FPS / bitrate:  %s / %s Kbps\n' "$(cfg_get FPS)" "$(cfg_get BITRATE)"
    printf 'Resolution:     %s (VNC depth %s)\n' "$(cfg_get RESOLUTION)" "$(cfg_get COLOR_DEPTH)"
    printf 'Encoding:       %s (fixed resolution: %s)\n' "$(cfg_get ENCODING)" "$(cfg_get SELKIES_FIXED_RESOLUTION)"
    local auth_value
    if [[ "$backend" == selkies ]]; then auth_value="$(cfg_get SELKIES_AUTH)"
    else auth_value="$(cfg_get VNC_AUTH)"; fi
    printf 'Auth:           %s\n' "$auth_value"
    if [[ -s "$pgid_file" ]]; then pgid="$(cat "$pgid_file")"; fi
    if [[ -n "$pgid" ]] && service_status "$pgid_file" "$pattern" >/dev/null 2>&1; then
        proc_state="running"
        read -r n cpu mem rss < <(session_info_processes "$pgid")
        printf 'PGID:           %s (%s)\n' "$pgid" "$proc_state"
        printf 'Processes:      %s\n' "$n"
        printf 'Observed CPU:   %s%% (sum across group)\n' "$cpu"
        printf 'Observed MEM:   %s%% (~%s KB RSS)\n' "$mem" "$rss"
        printf 'Leader uptime:  %s\n' "$(ps -o etime= -p "$pgid" 2>/dev/null | tr -d ' ')"
    else
        printf 'PGID:           none (no active session)\n'
    fi
    printf 'Log:            %s\n' "$([[ "$backend" == selkies ]] && printf '%s' "$SELKIES_LOG_FILE" || printf '%s' "$VNC_LOG_FILE")"
    printf 'HTTP status:    %s\n' "$(http_status "$port")"
    return 0
}

cmd_perf() {
    local seconds="${1:-5}" pgid_file pgid pattern i n cpu mem rss
    if ! [[ "$seconds" =~ ^[0-9]+$ ]] || ! (( seconds >= 1 && seconds <= 60 )); then
        log_error "duration must be an integer 1-60 seconds"
        return "$EX_USAGE"
    fi
    local backend; backend="$(cfg_get REMOTE)"
    if [[ "$backend" == selkies ]]; then pgid_file="$SELKIES_PGID_FILE"; pattern=selkies
    else pgid_file="$VNC_PGID_FILE"; pattern=vnc; fi
    cat <<EOF
Performance configuration (not a synthetic benchmark):
  FPS:          $(cfg_get FPS)
  Bitrate:      $(cfg_get BITRATE) Kbps (enforced range 100-1000000)
  Resolution:   $(cfg_get RESOLUTION) (Selkies fixed: $(cfg_get SELKIES_FIXED_RESOLUTION))
  Encoding:     $(cfg_get ENCODING) (hardware auto-probed, never assumed)
  Preset:       $(cfg_get PRESET)

Observed resource usage (sampled from ps; not invented):
EOF
    if [[ ! -s "$pgid_file" ]] || ! pgroup_matches "$(cat "$pgid_file")" "$pattern"; then
        printf '  No live %s session; no runtime measurements available.\n' "$backend"
        return 0
    fi
    pgid="$(cat "$pgid_file")"
    for (( i = 0; i < seconds; i++ )); do
        read -r n cpu mem rss < <(session_info_processes "$pgid")
        printf '  t=%ss  processes=%s  cpu=%s%%  mem=%s%%  rss=%sKB\n' "$i" "$n" "$cpu" "$mem" "$rss"
        (( i + 1 < seconds )) && sleep 1
    done
    return 0
}

# ---------------------------------------------------------------------------
# security audit
# ---------------------------------------------------------------------------

desk_audit_result() {
    local level="$1"; shift
    case "$level" in
        PASS) printf '  [PASS] %s\n' "$*" ;;
        WARN) printf '  [WARN] %s\n' "$*"; DESK_AUDIT_WARN=$(( DESK_AUDIT_WARN + 1 )) ;;
        FAIL) printf '  [FAIL] %s\n' "$*"; DESK_AUDIT_FAIL=$(( DESK_AUDIT_FAIL + 1 )) ;;
    esac
}

desk_audit_mode() {
    local file="$1" expected="$2" label="$3" mode
    mode="$(stat -c '%a' "$file")"
    if [[ "$mode" == "$expected" ]]; then
        desk_audit_result PASS "$label mode $mode"
    else
        desk_audit_result FAIL "$label mode $mode (expected $expected)"
    fi
}

cmd_security_audit() {
    DESK_AUDIT_WARN=0 DESK_AUDIT_FAIL=0
    printf '================ Security audit ================\n'
    printf 'Configuration and file permissions\n'
    if [[ -f "$DESK_CONFIG_FILE" ]]; then
        mode="$(stat -c '%a' "$DESK_CONFIG_FILE")"
        if [[ "$mode" == 600 || "$mode" == 400 ]]; then
            desk_audit_result PASS "config file mode $mode"
        else
            desk_audit_result FAIL "config file mode $mode (expected 600)"
        fi
    else
        desk_audit_result WARN "no config file yet (defaults in use)"
    fi
    local d mode
    for d in "$DESK_CONFIG_DIR" "$DESK_STATE_DIR" "$DESK_PACKAGES_DIR"; do
        if [[ -d "$d" ]]; then
            mode="$(stat -c '%a' "$d")"
            if [[ "$mode" == 700 ]]; then
                desk_audit_result PASS "directory $(basename "$d") mode 700"
            else
                desk_audit_result WARN "directory $d mode $mode (expected 700)"
            fi
        fi
    done
    printf '\nRemote exposure\n'
    if [[ "$(cfg_get SELKIES_AUTH)" == basic ]]; then
        desk_audit_result PASS "Selkies basic authentication enabled"
        if [[ -f "$SELKIES_PASSWORD_FILE" ]]; then
            mode="$(stat -c '%a' "$SELKIES_PASSWORD_FILE")"
            if [[ "$mode" == 600 ]]; then
                desk_audit_result PASS "Selkies password file mode 600"
            else
                desk_audit_result FAIL "Selkies password file mode $mode (expected 600)"
            fi
        else
            desk_audit_result WARN "Selkies password file not generated yet"
        fi
    else
        if is_true "$(cfg_get SELKIES_PUBLIC)"; then
            desk_audit_result FAIL "Selkies auth disabled AND public bind enabled"
        else
            desk_audit_result WARN "Selkies authentication disabled (explicit opt-in)"
        fi
    fi
    if [[ "$(cfg_get VNC_AUTH)" == password ]]; then
        desk_audit_result PASS "VNC password authentication enabled"
        if [[ -f "$VNC_PASSWORD_FILE" ]]; then
            mode="$(stat -c '%a' "$VNC_PASSWORD_FILE")"
            if [[ "$mode" == 600 ]]; then
                desk_audit_result PASS "VNC password file mode 600"
            else
                desk_audit_result FAIL "VNC password file mode $mode (expected 600)"
            fi
        fi
        if [[ "$(cfg_get VNC_BIND)" == 0.0.0.0 ]]; then
            desk_audit_result WARN "VNC binds 0.0.0.0; restrict network access"
        else
            desk_audit_result PASS "VNC binds loopback ($(cfg_get VNC_BIND))"
        fi
    else
        if [[ "$(cfg_get VNC_BIND)" == 0.0.0.0 ]]; then
            desk_audit_result FAIL "unauthenticated VNC on 0.0.0.0"
        else
            desk_audit_result WARN "VNC authentication disabled (explicit opt-in)"
        fi
    fi
    printf '\nOrigin and download policy\n'
    if [[ -n "$(cfg_get ORIGIN)" ]]; then
        if validate_url "$(cfg_get ORIGIN)"; then
            desk_audit_result PASS "explicit ORIGIN is a valid URL"
        else
            desk_audit_result FAIL "ORIGIN is not a valid URL"
        fi
    else
        desk_audit_result WARN "no explicit ORIGIN; relying on Cloud Shell WEB_HOST / same-origin"
    fi
    if [[ "$(cfg_get CHECKSUM_POLICY)" == require ]]; then
        desk_audit_result PASS "CHECKSUM_POLICY=require"
    else
        desk_audit_result WARN "CHECKSUM_POLICY=auto accepts unverified downloads with a warning"
    fi
    if is_true "$(cfg_get ALLOW_POST_INSTALL_HOOKS)"; then
        desk_audit_result WARN "post-install hooks enabled (local files, user privileges only)"
    else
        desk_audit_result PASS "post-install hooks disabled"
    fi
    printf '\nWrappers and manifests\n'
    local wrapper sandbox
    for wrapper in "$DESK_USER_HOME/.local/bin/chrome" "$DESK_USER_HOME/.local/bin/opencode"; do
        if [[ -f "$wrapper" ]]; then
            mode="$(stat -c '%a' "$wrapper")"
            if [[ "$mode" == 755 || "$mode" == 700 ]]; then
                desk_audit_result PASS "$(basename "$wrapper") wrapper mode $mode"
            else
                desk_audit_result WARN "$(basename "$wrapper") wrapper mode $mode"
            fi
            if grep -q -- '--no-sandbox' "$wrapper"; then
                desk_audit_result WARN "$(basename "$wrapper") wrapper uses --no-sandbox (container workaround)"
            else
                desk_audit_result PASS "$(basename "$wrapper") wrapper does not use --no-sandbox"
            fi
        fi
    done
    local manifest
    shopt -s nullglob
    for manifest in "$DESK_PACKAGES_DIR"/*.conf; do
        mode="$(stat -c '%a' "$manifest")"
        if [[ "$mode" == 600 ]]; then
            desk_audit_result PASS "manifest $(basename "$manifest") mode 600"
        else
            desk_audit_result WARN "manifest $(basename "$manifest") mode $mode"
        fi
    done
    shopt -u nullglob

    printf '\nUninstaller safety\n'
    if [[ -f "$DESK_ROOT/uninstall.sh" ]]; then
        if grep -Fq '*/desk|*/desk/*' "$DESK_ROOT/uninstall.sh"; then
            desk_audit_result PASS "uninstaller refuses non-desk prefixes"
        else
            desk_audit_result WARN "uninstaller prefix guard not found"
        fi
        if grep -q 'Left unrelated link untouched' "$DESK_ROOT/uninstall.sh"; then
            desk_audit_result PASS "uninstaller preserves unrelated symlinks"
        else
            desk_audit_result WARN "uninstaller symlink guard not found"
        fi
    fi
    printf '\nSummary: %s warning(s), %s failure(s)\n' "$DESK_AUDIT_WARN" "$DESK_AUDIT_FAIL"
    printf '================================================\n'
    (( DESK_AUDIT_FAIL == 0 )) || return "$EX_ERROR"
    return "$EX_OK"
}

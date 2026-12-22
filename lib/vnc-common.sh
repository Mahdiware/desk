#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# vnc-common.sh - shared lifecycle for the VNC and VNC+noVNC backends.
#
# Both backends own one Xvfb + desktop + x11vnc session. noVNC (websockify) is
# an optional frontend on a *separate* port. Keeping the lifecycle here avoids
# duplicated process logic and guarantees that "VNC only" never starts a web
# listener and that status is based on verified listeners, not a PID file.

# shellcheck shell=bash

if [[ -n "${DESK_VNC_COMMON_LOADED:-}" ]]; then return 0; fi
DESK_VNC_COMMON_LOADED=1

# Both modes share one session (and therefore one PGID/log/password/session
# script). Only one VNC-backed desktop can run at a time.
readonly VNC_PGID_FILE="$DESK_STATE_DIR/vnc.pgid"
readonly VNC_LOG_FILE="$DESK_STATE_DIR/vnc.log"
readonly VNC_PASSWORD_FILE="$DESK_STATE_DIR/vnc-password"
readonly VNC_PLAIN_PASSWORD_FILE="$DESK_STATE_DIR/vnc-password.txt"
readonly VNC_SESSION_SCRIPT="$DESK_STATE_DIR/vnc-session.sh"
readonly VNC_CLIPBOARD_PID_FILE="$DESK_STATE_DIR/vnc-clipboard.pid"
readonly VNC_CLIPBOARD_LOG_FILE="$DESK_STATE_DIR/vnc-clipboard.log"
readonly VNC_CLIPBOARD_HELPER="$DESK_ROOT/lib/vnc-clipboard.py"

# Print the human-readable remote mode for a boolean web flag.
vnc_common_mode_label() {
    if is_true "${1:-false}"; then
        printf 'VNC + noVNC'
    else
        printf 'VNC'
    fi
}

# True when native VNC clipboard synchronization is enabled.
vnc_common_clipboard_enabled() {
    is_true "$(cfg_get VNC_CLIPBOARD)"
}

# Verify that the installed x11vnc and Python bindings support the native
# CLIPBOARD-only selection exchange used by Desk.
vnc_common_clipboard_supported() {
    command -v python3 >/dev/null 2>&1 || return 1
    python3 -c 'import Xlib' >/dev/null 2>&1 || return 1
    [[ -f "$VNC_CLIPBOARD_HELPER" ]] || return 1
    command -v x11vnc >/dev/null 2>&1 || return 1
    local help
    help="$(x11vnc -help 2>&1 || true)"
    [[ "$help" == *"-noprimary"* && "$help" == *"-nosetprimary"* \
        && "$help" == *"X11VNC_AVOID_WINDOWS"* ]]
}

# Print conflicting clipboard managers and duplicate selection owners, one per
# line. Desk itself never starts a clipboard manager; x11vnc owns CLIPBOARD on
# behalf of connected VNC viewers.
vnc_common_clipboard_conflicts() {
    local display args cmd token i count=0
    local -a managers=(xfce4-clipman clipit parcellite copyq klipper diodon gpaste-daemon)
    display="$(cfg_get VNC_DISPLAY)"
    while IFS= read -r args; do
        [[ -n "$args" ]] || continue
        # shellcheck disable=SC2086  # word splitting is intentional for argv
        set -- $args
        cmd="${1##*/}"
        # Also inspect argv[1] so wrapper scripts (e.g. `bash <manager>`) match.
        for token in "$cmd" "${2:-}"; do
            token="${token##*/}"
            for i in "${managers[@]}"; do
                [[ "$token" == "$i" ]] && printf 'clipboard manager: %s\n' "$i"
            done
        done
        if [[ "$cmd" == "xclip" || "$cmd" == "xsel" ]] \
            && [[ "$args" == *"-selection clipboard"* || "$args" == *"-clipboard"* \
                  || "$args" == *" -b "* || "$args" == *" -b" ]]; then
            printf 'external CLIPBOARD owner: %s\n' "$cmd"
        fi
        if [[ "$cmd" == "x11vnc" ]] \
            && [[ "$args" == *"-display $display "* || "$args" == *"-display $display" ]]; then
            count=$(( count + 1 ))
        fi
    done < <(ps -eo args= 2>/dev/null)
    if (( count > 1 )); then
        printf 'duplicate x11vnc on %s (%d processes)\n' "$display" "$count"
    fi
    return 0
}

# True when the x11vnc selection window (selwin) exists and, if enabled, the
# clipboard announcement helper is alive in the VNC process group.
vnc_common_clipboard_ready() {
    local pgid="" pid
    grep -q 'created selwin:' "$VNC_LOG_FILE" 2>/dev/null || return 1
    if vnc_common_clipboard_enabled; then
        pgid="$(read_pgid "$VNC_PGID_FILE")" || return 1
        pid="$(tr -d '[:space:]' <"$VNC_CLIPBOARD_PID_FILE" 2>/dev/null || true)"
        [[ "$pid" =~ ^[0-9]+$ ]] || return 1
        [[ "$(pgid_of_pid "$pid")" == "$pgid" ]] || return 1
        ps -p "$pid" -o args= 2>/dev/null | grep -q 'vnc-clipboard.py' || return 1
    fi
    return 0
}

vnc_common_wait_clipboard_ready() {
    local i
    for (( i = 0; i < 40; i++ )); do
        vnc_common_clipboard_ready && return 0
        sleep 0.25
    done
    return 1
}

# Validate the shared configuration. WEB=1 requires distinct raw VNC and web
# ports; WEB=0 ignores PORT because no web listener exists in that mode.
vnc_common_validate_config() {
    local web="${1:-false}" display port web_port depth bind auth res
    display="$(cfg_get VNC_DISPLAY)"
    port="$(cfg_get VNC_PORT)"
    web_port="$(cfg_get PORT)"
    depth="$(cfg_get COLOR_DEPTH)"
    bind="$(cfg_get VNC_BIND)"
    auth="$(cfg_get VNC_AUTH)"
    res="$(cfg_get RESOLUTION)"

    validate_display "$display" || { log_error "invalid VNC_DISPLAY: $display"; return "$EX_CONFIG"; }
    validate_port "$port" || { log_error "invalid VNC_PORT: $port"; return "$EX_CONFIG"; }
    validate_port "$web_port" || { log_error "invalid PORT: $web_port"; return "$EX_CONFIG"; }
    validate_resolution "$res" || { log_error "invalid RESOLUTION: $res"; return "$EX_CONFIG"; }
    validate_color_depth "$depth" || { log_error "invalid COLOR_DEPTH: $depth"; return "$EX_CONFIG"; }

    if is_true "$web" && [[ "$port" == "$web_port" ]]; then
        log_error "VNC_PORT and PORT must differ in VNC + noVNC mode (both are $port)"
        log_error "set them explicitly, e.g. --vnc-port 5901 --web-port 6077"
        return "$EX_CONFIG"
    fi

    case "$bind" in
        127.0.0.1|::1) ;;
        0.0.0.0) log_warn "VNC_BIND=0.0.0.0 exposes VNC on all interfaces; use password auth" ;;
        *) log_error "invalid VNC_BIND: $bind"; return "$EX_CONFIG" ;;
    esac
    case "$auth" in
        password) ;;
        none)
            log_warn "VNC_AUTH=none disables VNC authentication; bind must remain loopback"
            [[ "$bind" != "0.0.0.0" ]] || {
                log_error "refusing unauthenticated VNC on 0.0.0.0"
                return "$EX_CONFIG"
            }
            ;;
        *) log_error "invalid VNC_AUTH: $auth"; return "$EX_CONFIG" ;;
    esac
    return 0
}

# Generate the obfuscated password file once. The plaintext copy exists only
# so the generated value can be shown once; both are mode 0600.
vnc_common_ensure_password() {
    [[ "$(cfg_get VNC_AUTH)" == "password" ]] || return 0
    if [[ ! -s "$VNC_PASSWORD_FILE" || ! -s "$VNC_PLAIN_PASSWORD_FILE" ]]; then
        private_dir "$DESK_STATE_DIR"
        local password
        # RFB truncates passwords to 8 bytes; generate exactly 8 so the value
        # printed to the user is the value x11vnc actually accepts.
        password="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 8)"
        [[ ${#password} -eq 8 ]] || {
            log_error "could not generate a VNC password"
            return 1
        }
        x11vnc -storepasswd "$password" "$VNC_PASSWORD_FILE" >/dev/null 2>&1 || {
            log_error "could not create VNC password file"
            return 1
        }
        ( umask 077; printf '%s\n' "$password" >"$VNC_PLAIN_PASSWORD_FILE" )
        chmod 600 "$VNC_PASSWORD_FILE" "$VNC_PLAIN_PASSWORD_FILE"
    fi
    return 0
}

# Write the session script. WEB=false omits websockify entirely: VNC-only mode
# must not install, start, or expose a web frontend.
vnc_common_write_session_script() {
    local display="$1" res="$2" depth="$3" vnc_port="$4" bind="$5"
    local web_port="$6" web="$7" session_bin="$8" auth="$9"
    local clipboard="${10:-}"
    local display_number="${display#:}"
    local scroll_interval normalizer
    display_number="${display_number%%.*}"
    scroll_interval="$(cfg_get SCROLL_INTERVAL_MS)"
    normalizer="$DESK_ROOT/lib/wheel-normalizer.py"
    [[ -n "$clipboard" ]] || clipboard="$(cfg_get VNC_CLIPBOARD)"

    python3 - "$VNC_SESSION_SCRIPT" "$display" "$display_number" "$res" "$depth" \
        "$vnc_port" "$bind" "$web_port" "$web" "$session_bin" "$auth" \
        "$VNC_PASSWORD_FILE" "$scroll_interval" "$normalizer" "$clipboard" \
        "$VNC_LOG_FILE" "$VNC_CLIPBOARD_HELPER" "$VNC_CLIPBOARD_LOG_FILE" \
        "$VNC_CLIPBOARD_PID_FILE" <<'PY'
import shlex
import sys
(path, display, number, res, depth, vnc_port, bind, web_port, web,
 session_bin, auth, password_file, scroll_interval, normalizer, clipboard,
 vnc_log, clip_helper, clip_log, clip_pid_file) = sys.argv[1:]

lines = [
    "#!/usr/bin/env bash",
    "# Generated by Desk. Do not edit; re-run `remote select vnc`.",
    "set -u",
    'export DISPLAY="%s"' % display,
    # Detach from a host session bus/runtime dir so the desktop starts its own
    # session instead of attaching to another running session manager.
    "unset DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR XAUTHORITY",
    "unset WAYLAND_DISPLAY PULSE_SERVER PULSE_RUNTIME_PATH",
    'eval "$(dbus-launch --sh-syntax 2>/dev/null || true)"',
    "dbus_pid=${DBUS_SESSION_BUS_PID:-}",
    "Xvfb %s -screen 0 %sx%s -nolisten tcp &" % (display, res, depth),
    "xvfb_pid=$!",
    "for _ in $(seq 1 40); do",
    '    [[ -S /tmp/.X11-unix/X%s ]] && break' % number,
    "    sleep 0.25",
    "done",
]
# Fallback: collapse viewer wheel bursts before they reach the desktop. The
# helper forwards the first event immediately (no delay), discovers the XTEST
# pointer at runtime, and never touches pointer motion or acceleration.
if int(scroll_interval) > 0:
    lines += [
        "if [ -f %s ]; then" % shlex.quote(normalizer),
        "    python3 %s %s &" % (shlex.quote(normalizer), scroll_interval),
        "    wheel_pid=$!",
        "fi",
    ]
lines += [
    '%s &' % shlex.quote(session_bin),
    "desktop_pid=$!",
]
vnc = [
    "x11vnc", "-display", shlex.quote(display), "-rfbport", vnc_port,
    "-forever", "-shared",
]
# x11vnc 0.9.x uses -listen/-listen6, not -bind.
if bind == "::1":
    vnc += ["-6", "-listen6", "::1"]
else:
    vnc += ["-listen", bind]
if auth == "password":
    # -rfbauth reads the obfuscated file written by `x11vnc -storepasswd`.
    vnc += ["-rfbauth", shlex.quote(password_file)]
if clipboard == "true":
    # CLIPBOARD-only native RFB cut text. PRIMARY is never polled or set so
    # selecting text in XFCE cannot overwrite the VNC clipboard with stale
    # values, and ClientCutText never leaves PRIMARY owned by x11vnc.
    vnc += ["-noprimary", "-nosetprimary"]
vnc_cmd = " ".join(vnc)
if clipboard == "true":
    # Without this, x11vnc delays creating selwin (its X11 selection window)
    # for 8-45 seconds after a client connects; during that window it cannot
    # own CLIPBOARD or answer XConvertSelection, so pasted text stays stale.
    # Xvfb has no display manager killing init clients, so skipping the delay
    # is safe here and makes clipboard integration ready before VNC opens.
    vnc_cmd = "X11VNC_AVOID_WINDOWS=never " + vnc_cmd
lines.append(vnc_cmd + " &")
lines.append("vnc_pid=$!")
if clipboard == "true":
    # Event-driven (inotify) announcement of the current X11 CLIPBOARD via
    # CUT_BUFFER0 whenever a viewer connects. x11vnc forwards CUT_BUFFER0 as
    # ServerCutText immediately, avoiding its 15s initial-send delay and
    # refreshing unchanged values on reconnect. Its log is separate from the
    # x11vnc log it watches so it can never trigger a feedback loop.
    lines += [
        "python3 %s %s %s >%s 2>&1 &" % (
            shlex.quote(clip_helper), shlex.quote(vnc_log),
            shlex.quote(display), shlex.quote(clip_log)),
        "clip_pid=$!",
        "( umask 077; printf '%%s\\n' \"$clip_pid\" >%s )" % shlex.quote(clip_pid_file),
    ]
if web == "true":
    # websockify forwards to the VNC port on loopback. It never rebinds VNC
    # itself and is only generated for the VNC + noVNC backend.
    lines.append(
        "websockify --web=/usr/share/novnc %s 127.0.0.1:%s &" % (web_port, vnc_port)
    )
    lines.append("web_pid=$!")
lines += [
    "trap 'kill $xvfb_pid $desktop_pid $vnc_pid ${web_pid:-} ${wheel_pid:-} ${clip_pid:-} ${dbus_pid:-} 2>/dev/null || true' EXIT",
    "wait",
]
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
PY
    chmod 700 "$VNC_SESSION_SCRIPT"
}

# True when the recorded session group exists and still looks like a VNC one.
vnc_common_session_active() {
    local pgid=""
    if ! pgid="$(read_pgid "$VNC_PGID_FILE")"; then
        return 1
    fi
    pgroup_matches "$pgid" vnc
}

# True when PORT is listening and at least one of its owning PIDs belongs to
# PGID. This is the only basis on which a service is reported as running.
vnc_common_listener_owned() {
    local port="$1" pgid="$2" pid
    [[ "$pgid" =~ ^[0-9]+$ ]] || return 1
    port_in_use "$port" || return 1
    while IFS= read -r pid; do
        [[ -n "$pid" ]] || continue
        [[ "$(pgid_of_pid "$pid")" == "$pgid" ]] && return 0
    done < <(port_pids "$port")
    return 1
}

# Read the geometry of the *running* Xvfb, not merely the configured value.
# xrandr reports RANDR geometry; older installations are handled by reading the
# Xvfb command line. Empty output means it could not be verified.
vnc_common_active_resolution() {
    local display="${1:-$(cfg_get VNC_DISPLAY)}" out=""
    if command -v xrandr >/dev/null 2>&1; then
        out="$(DISPLAY="$display" xrandr 2>/dev/null \
            | sed -n 's/.*current \([0-9][0-9]*\) x \([0-9][0-9]*\).*/\1x\2/p' | head -1)"
    fi
    if [[ -z "$out" ]]; then
        out="$(ps -eo args= 2>/dev/null | awk -v d="$display" '
            $1 == "Xvfb" && $2 == d {
                for (i = 3; i <= NF; i++)
                    if ($i ~ /^[0-9]+x[0-9]+x[0-9]+$/) {
                        split($i, a, "x"); print a[1] "x" a[2]; exit
                    }
            }')"
    fi
    printf '%s\n' "$out"
}

# Fail startup if the installed X server did not create the requested screen.
vnc_common_verify_resolution() {
    local display="$1" expected="$2" actual
    actual="$(vnc_common_active_resolution "$display")"
    if [[ -z "$actual" ]]; then
        log_warn "could not verify the active X screen geometry; using configured $expected"
        return 0
    fi
    if [[ "$actual" != "$expected" ]]; then
        log_error "Xvfb reports $actual but RESOLUTION is $expected"
        log_error "the installed X server cannot provide the requested display size"
        return 1
    fi
    log_info "verified active display resolution: $actual"
    return 0
}

vnc_common_start() {
    local web="${1:-false}" label="$2"
    local display port web_port res depth bind auth session session_bin pgid

    vnc_common_validate_config "$web" || return $?
    require_commands Xvfb x11vnc ss || return "$EX_PLATFORM"
    local clipboard
    clipboard="$(cfg_get VNC_CLIPBOARD)"
    if is_true "$clipboard"; then
        if ! vnc_common_clipboard_supported; then
            log_error "VNC clipboard integration requires x11vnc >= 0.9 with -noprimary/-nosetprimary and python3-xlib"
            log_error "install python3-xlib or set VNC_CLIPBOARD=false for legacy selection behavior"
            return "$EX_PLATFORM"
        fi
        local conflict
        conflict="$(vnc_common_clipboard_conflicts | head -1 || true)"
        if [[ -n "$conflict" ]]; then
            log_warn "conflicting clipboard owner detected: $conflict"
            log_warn "disable other clipboard managers to prevent stale clipboard contents"
        fi
    fi
    local scroll_interval
    scroll_interval="$(cfg_get SCROLL_INTERVAL_MS)"
    if (( 10#$scroll_interval > 0 )); then
        log_warn "experimental wheel coalescing is enabled (SCROLL_INTERVAL_MS=$scroll_interval)"
        log_warn "it can swallow wheel events; prefer the viewer-side fix and set 0 if scrolling misbehaves"
        if ! python3 -c 'import Xlib' >/dev/null 2>&1; then
            log_error "python3-xlib is required for wheel normalization (SCROLL_INTERVAL_MS=$scroll_interval)"
            log_error "install python3-xlib or set SCROLL_INTERVAL_MS=0 to disable normalization"
            return "$EX_PLATFORM"
        fi
    fi
    if is_true "$web"; then
        require_commands websockify || return "$EX_PLATFORM"
        [[ -d /usr/share/novnc ]] || {
            log_error "noVNC web files not found at /usr/share/novnc"
            return "$EX_PLATFORM"
        }
    fi
    auth="$(cfg_get VNC_AUTH)"
    if [[ "$auth" == "password" ]]; then
        vnc_common_ensure_password || return "$EX_SERVICE"
    fi

    display="$(cfg_get VNC_DISPLAY)"
    port="$(cfg_get VNC_PORT)"
    web_port="$(cfg_get PORT)"
    res="$(cfg_get RESOLUTION)"
    depth="$(cfg_get COLOR_DEPTH)"
    bind="$(cfg_get VNC_BIND)"
    session="$(cfg_get DESKTOP)"
    session_bin="$(desktop_session_binary "$session")" || return "$EX_USAGE"

    # Never kill an unrelated listener on either port.
    if ! port_available_for_session "$port" "$VNC_PGID_FILE" "vnc" "--vnc-port"; then
        printf '%s\n' "$DESK_PORT_CONFLICT_DETAIL" >&2
        return "$EX_SERVICE"
    fi
    if is_true "$web" && ! port_available_for_session "$web_port" "$VNC_PGID_FILE" "vnc" "--web-port"; then
        printf '%s\n' "$DESK_PORT_CONFLICT_DETAIL" >&2
        return "$EX_SERVICE"
    fi

    vnc_common_write_session_script "$display" "$res" "$depth" "$port" "$bind" \
        "$web_port" "$web" "$session_bin" "$auth" "$clipboard" || return "$EX_SERVICE"
    # Start each session with clean clipboard readiness state. Readiness is
    # derived from this session's log, never from a previous one.
    private_dir "$DESK_STATE_DIR"
    : >"$VNC_LOG_FILE"
    : >"$VNC_CLIPBOARD_LOG_FILE"
    rm -f "$VNC_CLIPBOARD_PID_FILE"

    log_info "starting $label session: $session on $display, VNC port $port"
    if ! service_launch "$VNC_PGID_FILE" "$VNC_LOG_FILE" "vnc" \
        bash "$VNC_SESSION_SCRIPT"; then
        return "$EX_SERVICE"
    fi
    if ! wait_port_ready "$port" 40; then
        log_error "VNC did not open port $port"
        service_tail_log "$VNC_LOG_FILE" 100
        vnc_common_stop || true
        return "$EX_SERVICE"
    fi
    pgid="$(cat "$VNC_PGID_FILE")"
    if ! pgroup_matches "$pgid" "vnc"; then
        log_error "VNC process group disappeared during startup"
        service_tail_log "$VNC_LOG_FILE" 100
        return "$EX_SERVICE"
    fi
    if ! vnc_common_listener_owned "$port" "$pgid"; then
        log_error "port $port is listening but not owned by the VNC session (PGID $pgid)"
        service_tail_log "$VNC_LOG_FILE" 100
        vnc_common_stop || true
        return "$EX_SERVICE"
    fi
    if is_true "$web"; then
        if ! wait_port_ready "$web_port" 40; then
            log_error "noVNC did not open web port $web_port"
            service_tail_log "$VNC_LOG_FILE" 100
            vnc_common_stop || true
            return "$EX_SERVICE"
        fi
        if ! vnc_common_listener_owned "$web_port" "$pgid"; then
            log_error "web port $web_port is listening but not owned by the VNC session"
            vnc_common_stop || true
            return "$EX_SERVICE"
        fi
    fi
    if ! vnc_common_verify_resolution "$display" "$res"; then
        vnc_common_stop || true
        return "$EX_SERVICE"
    fi
    if is_true "$clipboard" && ! vnc_common_wait_clipboard_ready; then
        log_error "VNC clipboard integration did not become ready"
        log_error "expected 'created selwin:' in $VNC_LOG_FILE and an active vnc-clipboard.py helper"
        service_tail_log "$VNC_CLIPBOARD_LOG_FILE" 20
        vnc_common_stop || true
        return "$EX_SERVICE"
    fi

    printf '\n============================================================\n'
    printf ' %s is running\n' "$label"
    printf '============================================================\n'
    printf 'Desktop:        %s\n' "$session"
    printf 'Remote mode:    %s\n' "$(vnc_common_mode_label "$web")"
    printf 'VNC status:     Running (verified on port %s)\n' "$port"
    printf 'VNC port:       %s (bind %s)\n' "$port" "$bind"
    if is_true "$web"; then
        printf 'Web status:     Running (verified on port %s)\n' "$web_port"
        printf 'Web port:       %s\n' "$web_port"
    fi
    printf 'Display:        %s\n' "$display"
    printf 'Resolution:     %s\n' "$res"
    printf 'Authentication: %s\n' "$auth"
    printf 'Clipboard:      %s\n' \
        "$(if is_true "$clipboard"; then printf 'Enabled (native VNC CLIPBOARD exchange)'; else printf 'Disabled (legacy x11vnc selections)'; fi)"
    if [[ "$auth" == "password" ]]; then
        printf 'Password:       %s\n' "$(cat "$VNC_PLAIN_PASSWORD_FILE")"
    fi
    if is_true "$web"; then
        printf 'Browser URL:    %s\n' "$(preview_url "$web_port")"
    else
        printf 'Connect with a VNC client to %s:%s\n' "$bind" "$port"
    fi
    printf '============================================================\n'
    return 0
}

vnc_common_stop() {
    if service_stop "$VNC_PGID_FILE" "vnc"; then
        rm -f "$VNC_CLIPBOARD_PID_FILE"
        log_success "VNC session stopped"
    else
        return "$EX_SERVICE"
    fi
}

# Report status only after verifying the real listening ports. A stale PID
# file, a dead group or a listener owned by someone else is reported stopped.
vnc_common_status() {
    local web="${1:-false}" pgid="" port web_port res active auth session
    if ! pgid="$(read_pgid "$VNC_PGID_FILE")"; then
        printf 'VNC status:     Stopped (no active session)\n'
        is_true "$web" && printf 'Web status:     Stopped\n'
        return 1
    fi
    if ! pgroup_matches "$pgid" "vnc"; then
        printf 'VNC status:     Stopped (stale session file)\n'
        is_true "$web" && printf 'Web status:     Stopped\n'
        clear_pgid "$VNC_PGID_FILE"
        return 1
    fi

    port="$(cfg_get VNC_PORT)"
    web_port="$(cfg_get PORT)"
    res="$(cfg_get RESOLUTION)"
    auth="$(cfg_get VNC_AUTH)"
    session="$(cfg_get DESKTOP)"
    if ! vnc_common_listener_owned "$port" "$pgid"; then
        printf 'VNC status:     Stopped (port %s is not held by the session)\n' "$port"
        is_true "$web" && printf 'Web status:     Stopped\n'
        return 1
    fi
    if is_true "$web" && ! vnc_common_listener_owned "$web_port" "$pgid"; then
        printf 'VNC status:     Running (verified on port %s)\n' "$port"
        printf 'Web status:     Stopped (port %s is not held by the session)\n' "$web_port"
        return 1
    fi

    active="$(vnc_common_active_resolution)"
    printf 'Desktop:        %s\n' "$session"
    printf 'Remote mode:    %s\n' "$(vnc_common_mode_label "$web")"
    printf 'VNC status:     Running (verified on port %s)\n' "$port"
    printf 'VNC port:       %s\n' "$port"
    if is_true "$web"; then
        printf 'Web status:     Running (verified on port %s)\n' "$web_port"
        printf 'Web port:       %s\n' "$web_port"
    fi
    printf 'Display:        %s\n' "$(cfg_get VNC_DISPLAY)"
    if [[ -n "$active" ]]; then
        printf 'Resolution:     %s (active)\n' "$active"
    else
        printf 'Resolution:     %s (configured; active could not be verified)\n' "$res"
    fi
    printf 'Authentication: %s\n' "$auth"
    if is_true "$(cfg_get VNC_CLIPBOARD)"; then
        printf 'Clipboard:      %s\n' \
            "$(vnc_common_clipboard_ready && printf 'Ready (CLIPBOARD exchange + connect announcement)' \
                || printf 'Not ready (check %s and %s)' "$VNC_LOG_FILE" "$VNC_CLIPBOARD_LOG_FILE")"
    else
        printf 'Clipboard:      Disabled (VNC_CLIPBOARD=false)\n'
    fi
    printf 'OpenCode:       %s\n' "$(app_installed_label opencode)"
    return 0
}

vnc_common_url() {
    if is_true "${1:-false}"; then
        preview_url "$(cfg_get PORT)"
    else
        printf 'vnc://localhost:%s\n' "$(cfg_get VNC_PORT)"
    fi
}

# Non-destructive readiness checks. Web checks are only made in web mode.
vnc_common_test() {
    local web="${1:-false}" rc=0 vnc_port web_port p
    local -a needed=(Xvfb x11vnc ss)
    vnc_common_validate_config "$web" || rc=1
    if is_true "$web"; then
        needed+=(websockify)
        [[ -d /usr/share/novnc ]] || {
            log_error "noVNC web root missing: /usr/share/novnc"; rc=1; }
    fi
    require_commands "${needed[@]}" || rc=1
    vnc_port="$(cfg_get VNC_PORT)"
    web_port="$(cfg_get PORT)"
    local -a ports=("$vnc_port")
    is_true "$web" && ports+=("$web_port")
    for p in "${ports[@]}"; do
        if port_in_use "$p"; then
            if [[ -s "$VNC_PGID_FILE" ]] \
                && pgroup_matches "$(cat "$VNC_PGID_FILE")" vnc \
                && vnc_common_listener_owned "$p" "$(cat "$VNC_PGID_FILE")"; then
                log_info "port $p is held by the existing VNC session"
            else
                log_error "port $p is occupied by an unrelated process"
                rc=1
            fi
        else
            log_info "port $p is free"
        fi
    done
    if [[ "$(cfg_get VNC_AUTH)" == "none" && "$(cfg_get VNC_BIND)" == "0.0.0.0" ]]; then
        log_error "unauthenticated VNC on 0.0.0.0 is not allowed"
        rc=1
    fi
    if is_true "$(cfg_get VNC_CLIPBOARD)"; then
        if vnc_common_clipboard_supported; then
            log_info "VNC clipboard integration is supported (CLIPBOARD-only x11vnc + connect announcement)"
        else
            log_error "VNC clipboard integration is unavailable (requires x11vnc 0.9.x and python3-xlib)"
            rc=1
        fi
        local conflicts conflict
        conflicts="$(vnc_common_clipboard_conflicts)"
        if [[ -n "$conflicts" ]]; then
            while IFS= read -r conflict; do
                [[ -n "$conflict" ]] && log_warn "clipboard conflict: $conflict"
            done <<<"$conflicts"
        fi
    else
        log_info "VNC clipboard integration is disabled (VNC_CLIPBOARD=false)"
    fi
    return "$rc"
}

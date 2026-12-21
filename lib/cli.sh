#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# cli.sh - global option parsing, help and command dispatch.

# shellcheck shell=bash
# shellcheck disable=SC2034

if [[ -n "${DESK_CLI_LOADED:-}" ]]; then return 0; fi
DESK_CLI_LOADED=1

# `config validate` must be able to inspect an invalid file, so config loading
# is skipped for that one command.
: "${DESK_CONFIG_VALIDATE_MODE:=0}"

usage() {
    cat <<EOF
${DESK_APP_NAME} ${DESK_VERSION}
Copyright (c) 2026 ${DESK_AUTHOR} - MIT License

Usage:
  desk [GLOBAL OPTIONS] COMMAND [ARGS]

Commands:
  install                  Install desktops, remote backend and applications
  update                   Update this installation (delegates to install.sh --update)
  uninstall                Remove this installation (delegates to uninstall.sh)
  start                    Start the configured remote desktop session
  stop                     Stop the session gracefully
  restart                  Stop then start the session
  status                   Show session status
  logs                     Show setup and session logs
  doctor                   Diagnose platform, configuration and services
  resolution [WxH]         Show or change the VNC desktop resolution
  version                  Show version and attribution
  help                     Show this help
  backup [-o ARCHIVE]      Back up configuration and state (logs excluded)
  restore ARCHIVE          Restore configuration and state (keeps a backup)
  security audit           Audit permissions, exposure and download policy
  session info             Show session config and observed resource usage
  perf [SECONDS]           Sample live session CPU/memory for 1-60 seconds

  desktop list             List desktop providers and installation state
  desktop test [NAME]      Non-destructive desktop readiness check
  desktop install NAME[,NAME...]  Install one or more desktop environments
  desktop select NAME      Set the default desktop

  apps list                List application providers and installation state
  apps status [ID...]      Show healthy/broken/missing/failed/in-progress state
  apps install ID          Install and configure an application
  apps reinstall ID        Remove stale launchers, repair and install again
  apps repair ID           Repair launchers/config without reinstalling
  apps launch ID [--force] Launch the real app in the active desktop session
  apps logs ID             Show captured startup output for an application
  theme list               List available themes

  remote list              List remote backends
  remote install NAME      Install a remote backend
  remote select NAME       Set the default remote backend
  remote configure         Interactively configure the selected backend
  remote url               Print the preview/connection URL for the backend
  remote validate          Validate backend configuration
  remote test [BACKEND]    Non-destructive backend readiness check

  package add OPTIONS      Define a custom DEB package (see --help-package)
  package install ID       Install a defined custom package
  package update ID        Check for a newer release (--install to apply)
  package list             List defined packages
  package show ID          Show a package definition
  package remove ID        Remove a package definition (not the system package)

  config show              Show effective configuration
  config set KEY=VALUE     Set a configuration value
  config edit              Edit configuration with \$EDITOR
  config reset             Restore defaults (keeps a timestamped backup)
  config validate [FILE]   Validate a config file without modifying it
  password rotate [TARGET] Regenerate a password (selkies|vnc|novnc)

Global options:
  --config FILE            Use an alternative config file
  -v, --verbose            Verbose output
  -q, --quiet              Suppress non-error output
  -y, --yes                Noninteractive; never prompt
      --no-color           Disable ANSI colours
  -V, --version            Print version
  -h, --help               Print this help

Install/start options:
  --desktop NAME[,NAME...] Select desktop provider(s)
  --remote NAME            Select remote backend (selkies|vnc|novnc)
  --port PORT              Primary port for the selected backend:
                           VNC port for --remote vnc, web/preview port for
                           selkies and novnc (1024-65535)
  --vnc-port PORT          Explicit raw VNC port (1024-65535)
  --web-port PORT          Explicit noVNC web port (1024-65535)
  --fps FPS                Initial frame rate (8-60)
  --bitrate KBPS           Initial video bitrate (100-1000000)
  --resolution WxH         Desktop resolution (e.g. 1280x720)
  --scroll-interval MS     Wheel-burst window in ms (0-250, 0 disables)
  --preset NAME            low-bandwidth | balanced | high-quality
  --with-app NAME          Add an application from the provider registry
  --no-chrome              Do not install Google Chrome
  --no-opencode            Do not install OpenCode Desktop
  --no-theme               Disable theme configuration
  --no-start               Configure but do not start the session

Package add options:
  --name ID --url URL | --repo OWNER/REPO
  [--description TEXT] [--version TAG|latest] [--asset FILE.deb]
  [--arch amd64,arm64] [--sha256 HEX] [--depends pkg,pkg]
  [--options '--no-install-recommends' ] [--post-install LOCAL_FILE] [--force]

Examples:
  desk install --desktop xfce --remote selkies --port 6077
  desk install --desktop xfce --remote vnc --port 6077
  desk install --desktop xfce --remote novnc \\
      --vnc-port 5901 --web-port 6077 --resolution 1920x1080
  desk resolution 1920x1080
  desk install --desktop openbox --remote vnc --preset low-bandwidth
  desk desktop install xfce,openbox
  desk remote select vnc
  desk package add --name example --url https://example.com/example_amd64.deb --sha256 <64-hex>
  desk package install example
  desk start --yes
  desk doctor

Exit codes:
  0 success  1 error  2 usage  3 config  4 platform  5 privilege
  6 download 7 package 8 service  130 interrupted
EOF
}

cli_need_value() {
    local opt="$1" count="$2"
    (( count >= 2 )) || {
        log_error "$opt requires a value"
        exit "$EX_USAGE"
    }
}

cli_load() {
    if (( DESK_CONFIG_VALIDATE_MODE )); then
        config_init_keys || exit "$EX_CONFIG"
    else
        cfg_load || {
            log_error "configuration could not be loaded: $DESK_CONFIG_FILE"
            exit "$EX_CONFIG"
        }
    fi
    desktops_init || exit "$EX_ERROR"
    remotes_init || exit "$EX_ERROR"
    applications_init || exit "$EX_ERROR"
    themes_init || exit "$EX_ERROR"
}

cli_dispatch() {
    local cmd="$1"
    shift
    case "$cmd" in
        install)   cmd_install "$@" ;;
        update)    cmd_update ;;
        uninstall) cmd_uninstall ;;
        start)     session_start "$@" ;;
        stop)      session_stop "$@" ;;
        restart)   session_stop "$@" || true; session_start "$@" ;;
        status)    session_status "$@" ;;
        logs)      cmd_logs ;;
        doctor)    cmd_doctor ;;
        resolution) cmd_resolution "$@" ;;
        backup)    cmd_backup "$@" ;;
        restore)   cmd_restore "$@" ;;
        security)
            local sub="${1:-audit}"; (( $# )) && shift
            [[ "$sub" == audit ]] || { log_error "unknown security subcommand: $sub"; return "$EX_USAGE"; }
            cmd_security_audit
            ;;
        session)
            local sub="${1:-info}"; (( $# )) && shift
            [[ "$sub" == info ]] || { log_error "unknown session subcommand: $sub"; return "$EX_USAGE"; }
            cmd_session_info
            ;;
        perf)      cmd_perf "${1:-5}" ;;
        password)
            local sub="${1:-rotate}"; (( $# )) && shift
            [[ "$sub" == rotate ]] || { log_error "unknown password subcommand: $sub"; return "$EX_USAGE"; }
            cmd_password_rotate "$@"
            ;;
        version)   cmd_version ;;
        help)      usage ;;
        desktop)   cmd_desktop "$@" ;;
        apps)      cmd_apps "$@" ;;
        theme)     local sub="${1:-list}"; (( $# )) && shift
                   [[ "$sub" == "list" ]] || { log_error "unknown theme subcommand: $sub"; return "$EX_USAGE"; }
                   theme_list ;;
        remote)    cmd_remote "$@" ;;
        package)   cmd_package "$@" ;;
        config)
            local sub="${1:-show}"
            (( $# )) && shift
            case "$sub" in
                show)  cfg_show ;;
                set)   cfg_cli_set "$@" ;;
                edit)  cfg_edit ;;
                reset) cfg_reset ;;
                validate) cmd_config_validate "$@" ;;
                *) log_error "unknown config subcommand: $sub (use show|set|edit|reset|validate)"; return "$EX_USAGE" ;;
            esac
            ;;
        *)
            log_error "unknown command: $cmd"
            printf "Run 'desk help' for usage.\n" >&2
            return "$EX_USAGE"
            ;;
    esac
}

# Parse all arguments, collecting overrides, then load config and dispatch.
cli_main() {
    local cmd="" opt
    declare -A overrides=()
    local -a rest=()
    local preset="" primary_port=""
    local remove_chrome=0 remove_opencode=0 no_theme=0
    : "${DESK_CONFIG_FILE:=$DESK_CONFIG_DIR/desk.conf}"

    # Detect `config validate` before strict loading (it inspects bad files).
    local -a raw_args=("$@") ri
    for (( ri = 0; ri < ${#raw_args[@]} - 1; ri++ )); do
        if [[ "${raw_args[ri]}" == config && "${raw_args[ri+1]}" == validate ]]; then
            DESK_CONFIG_VALIDATE_MODE=1
            break
        fi
    done

    while (( $# )); do
        opt="$1"
        case "$opt" in
            --config)       cli_need_value "$opt" "$#"; DESK_CONFIG_FILE="$2"; shift 2 ;;
            -v|--verbose)   DESK_VERBOSE=1; shift ;;
            -q|--quiet)     DESK_QUIET=1; shift ;;
            -y|--yes)       DESK_NONINTERACTIVE=1; shift ;;
            --no-color)     DESK_NO_COLOR=1; shift ;;
            -V|--version)
                # `package add --version TAG` must reach the subcommand.
                if [[ -n "$cmd" ]]; then rest+=("$opt"); else cmd="version"; fi
                shift
                ;;
            -h|--help)
                if [[ -n "$cmd" ]]; then rest+=("$opt"); else cmd="help"; fi
                shift
                ;;
            --desktop)      cli_need_value "$opt" "$#"; overrides[DESKTOP]="$2"; shift 2 ;;
            --remote)       cli_need_value "$opt" "$#"; overrides[REMOTE]="$2"; shift 2 ;;
            --port)         cli_need_value "$opt" "$#"; primary_port="$2"; shift 2 ;;
            --vnc-port)     cli_need_value "$opt" "$#"; overrides[VNC_PORT]="$2"; shift 2 ;;
            --web-port)     cli_need_value "$opt" "$#"; overrides[PORT]="$2"; shift 2 ;;
            --fps)          cli_need_value "$opt" "$#"; overrides[FPS]="$2"; shift 2 ;;
            --bitrate)      cli_need_value "$opt" "$#"; overrides[BITRATE]="$2"; shift 2 ;;
            --resolution)   cli_need_value "$opt" "$#"; overrides[RESOLUTION]="$2"; shift 2 ;;
            --scroll-interval) cli_need_value "$opt" "$#"; overrides[SCROLL_INTERVAL_MS]="$2"; shift 2 ;;
            --preset)       cli_need_value "$opt" "$#"; preset="$2"; shift 2 ;;
            --with-app)     cli_need_value "$opt" "$#"; rest+=("__app__$2"); shift 2 ;;
            --no-chrome)    remove_chrome=1; shift ;;
            --no-opencode)  remove_opencode=1; shift ;;
            --no-theme)     no_theme=1; shift ;;
            --no-start)     DESK_DO_START=0; shift ;;
            --help-package) usage | sed -n '/Package add options:/,/Examples:/p'; return 0 ;;
            --)
                shift
                while (( $# )); do rest+=("$1"); shift; done
                ;;
            -*)
                if [[ -z "$cmd" ]]; then
                    log_error "unknown option: $opt"
                    usage >&2
                    return "$EX_USAGE"
                fi
                rest+=("$opt"); shift
                ;;
            *)
                if [[ -z "$cmd" ]]; then
                    cmd="${opt,,}"
                else
                    rest+=("$opt")
                fi
                shift
                ;;
        esac
    done

    logging_init_colors
    desk_migrate_legacy_install
    cli_load

    # Validation mode dispatches directly; an invalid file must not be
    # overwritten by override handling or preset application.
    if (( DESK_CONFIG_VALIDATE_MODE )); then
        cli_dispatch "$cmd" "${rest[@]}"
        return $?
    fi

    # --port means the primary port of the selected backend: the raw VNC port
    # for `vnc`, the web/preview port for `selkies` and `novnc`. It is never
    # silently reinterpreted as a noVNC port. Explicit flags win over --port.
    local remote_choice="${overrides[REMOTE]:-$(cfg_get REMOTE)}"
    if [[ -n "$primary_port" ]]; then
        if [[ -z "${overrides[VNC_PORT]:-}" && "$remote_choice" == "vnc" ]]; then
            overrides[VNC_PORT]="$primary_port"
        elif [[ -z "${overrides[PORT]:-}" ]]; then
            overrides[PORT]="$primary_port"
        fi
    fi
    # The backend selection also fixes web behaviour, so a stale VNC_WEB=true
    # from an older config cannot start a web listener in VNC-only mode.
    case "$remote_choice" in
        vnc)   overrides[VNC_WEB]=false ;;
        novnc) overrides[VNC_WEB]=true ;;
    esac

    if [[ -n "$preset" ]]; then
        preset_apply "$preset" || return "$EX_CONFIG"
        cfg_set PRESET "$preset"
    fi
    local key
    for key in "${!overrides[@]}"; do
        cfg_set "$key" "${overrides[$key]}" || return "$EX_CONFIG"
    done
    if (( remove_chrome || remove_opencode )); then
        local apps
        apps="$(cfg_get APPLICATIONS)"
        (( remove_chrome )) && apps="$(csv_remove "$apps" chrome)"
        (( remove_opencode )) && apps="$(csv_remove "$apps" opencode)"
        cfg_set APPLICATIONS "$apps"
    fi
    local item
    if (( ${#rest[@]} )); then
        for item in "${rest[@]}"; do
            [[ "$item" == __app__* ]] || continue
            item="${item#__app__}"
            app_is_supported "$item" || {
                log_error "unknown application: $item"
                return "$EX_USAGE"
            }
            cfg_set APPLICATIONS "$(csv_append_unique "$(cfg_get APPLICATIONS)" "$item")"
        done
        # Remove the synthetic --with-app entries before command dispatch.
        local -a clean=()
        for item in "${rest[@]}"; do
            [[ "$item" == __app__* ]] && continue
            clean+=("$item")
        done
        rest=("${clean[@]}")
    fi
    (( no_theme )) && cfg_set THEME ""

    [[ -n "$cmd" ]] || cmd="install"
    # Port/mode flags given to start or restart must survive later restarts.
    if (( ${#overrides[@]} )) && { [[ "$cmd" == start ]] || [[ "$cmd" == restart ]]; }; then
        cfg_save || return "$EX_CONFIG"
    fi
    cli_dispatch "$cmd" "${rest[@]}"
}

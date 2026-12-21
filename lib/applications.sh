#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# applications.sh - application installer registry.
#
# A provider is modules/applications/<id>.sh defining:
#   app_<id>_description, app_<id>_check, app_<id>_install, app_<id>_configure

# shellcheck shell=bash

if [[ -n "${DESK_APPLICATIONS_LOADED:-}" ]]; then return 0; fi
DESK_APPLICATIONS_LOADED=1

declare -ga DESK_APP_IDS=()

applications_init() {
    local file id fn
    DESK_APP_IDS=()
    shopt -s nullglob
    for file in "$DESK_ROOT"/modules/applications/*.sh; do
        id="$(basename "$file" .sh)"
        validate_identifier "$id" || {
            log_error "invalid application provider filename: $(basename "$file")"
            return 1
        }
        # shellcheck disable=SC1090
        source "$file"
        for fn in description check install configure; do
            if ! declare -F "app_${id}_${fn}" >/dev/null; then
                log_error "application provider $id is missing app_${id}_${fn}()"
                return 1
            fi
        done
        DESK_APP_IDS+=("$id")
    done
    shopt -u nullglob
}

app_is_supported() {
    local want="$1" id
    for id in "${DESK_APP_IDS[@]}"; do
        [[ "$id" == "$want" ]] && return 0
    done
    return 1
}

app_install() {
    local name="$1"
    app_is_supported "$name" || {
        log_error "unknown application: $name"
        return "$EX_USAGE"
    }
    "app_${name}_install"
}

app_configure() {
    local name="$1"
    app_is_supported "$name" || {
        log_error "unknown application: $name"
        return "$EX_USAGE"
    }
    "app_${name}_configure"
}

apps_list() {
    local id state
    printf '%-12s %-14s %s\n' "APPLICATION" "STATE" "DESCRIPTION"
    for id in "${DESK_APP_IDS[@]}"; do
        if "app_${id}_check" >/dev/null 2>&1; then
            state="installed"
        else
            state="not installed"
        fi
        printf '%-12s %-14s %s\n' "$id" "$state" "$("app_${id}_description")"
    done
}

# Ensure a private temp directory exists for metadata downloads (JSON, sums).
app_tmp_file() {
    local name="$1"
    if [[ -z "${DESK_TMP_DIR:-}" || ! -d "${DESK_TMP_DIR}" ]]; then
        make_temp_dir >/dev/null
    fi
    printf '%s/%s\n' "$DESK_TMP_DIR" "$name"
}

# ---------------------------------------------------------------------------
# Dedicated temporary storage for downloaded DEB files.
#
# Every DEB is downloaded into a unique, mode-0700 directory under /tmp,
# validated, installed, and then removed. Cleanup is registered on EXIT (and
# therefore also on INT/TERM, which core.sh converts into a normal exit), so a
# failed, interrupted or terminated installation never leaves a DEB behind.
# ---------------------------------------------------------------------------

declare -ga DESK_DEB_TMP_DIRS=()
DESK_DEB_TMP_DIR=""

# Create (once per process) a dedicated DEB staging directory.
app_deb_tmp_dir() {
    local dir
    dir="$(mktemp -d "${TMPDIR:-/tmp}/desk-debs.XXXXXXXX")"
    chmod 700 "$dir"
    if (( ${#DESK_DEB_TMP_DIRS[@]} == 0 )); then
        desk_register_cleanup "_desk_remove_deb_tmp_dirs"
    fi
    DESK_DEB_TMP_DIRS+=("$dir")
    DESK_DEB_TMP_DIR="$dir"
    log_debug "DEB staging directory created: $dir"
    printf '%s\n' "$dir"
}

# Return a path inside the dedicated DEB staging directory.
# IMPORTANT: call `app_deb_tmp_dir >/dev/null` directly first. Creating the
# directory from inside this function would run in a command-substitution
# subshell when callers do `deb="$(app_deb_tmp_file ...)"`, where the cleanup
# registration would be lost and the directory would leak.
app_deb_tmp_file() {
    local name="$1"
    if [[ -z "${DESK_DEB_TMP_DIR:-}" || ! -d "$DESK_DEB_TMP_DIR" ]]; then
        log_error "DEB staging directory is not initialized (internal error)"
        return 1
    fi
    printf '%s/%s\n' "$DESK_DEB_TMP_DIR" "$name"
}

# Remove every DEB staging directory created by this process. Guard the path
# so a shared directory or a directory we did not create is never removed.
_desk_remove_deb_tmp_dirs() {
    local dir
    for dir in "${DESK_DEB_TMP_DIRS[@]:-}"; do
        if [[ -n "$dir" && -d "$dir" && "$dir" == */desk-debs.* \
              && "$dir" != "${TMPDIR:-/tmp}" ]]; then
            rm -rf -- "$dir" || true
            log_debug "DEB staging directory removed: $dir"
        fi
    done
    DESK_DEB_TMP_DIRS=()
    DESK_DEB_TMP_DIR=""
    return 0
}

# Remove the current DEB staging directory immediately after a successful
# install; the EXIT hook remains as a backstop for failures/interrupts.
app_deb_cleanup() {
    _desk_remove_deb_tmp_dirs
}

# Determine whether the Chromium/Electron sandbox can work here. The setuid
# sandbox fallback needs unprivileged user namespaces; containers often block
# them. This probe is non-destructive and never changes a system setting.
app_sandbox_available() {
    if command -v unshare >/dev/null 2>&1; then
        unshare --user --map-root-user true >/dev/null 2>&1 && return 0
        unshare --user true >/dev/null 2>&1 && return 0
        return 1
    fi
    local value
    value="$(cat /proc/sys/kernel/unprivileged_userns_clone 2>/dev/null || true)"
    [[ "$value" == "1" ]] && return 0
    return 1
}

# Return the sandbox flag for a generated wrapper according to APP_SANDBOX.
app_sandbox_flags() {
    local mode
    mode="${DESK_CFG[APP_SANDBOX]:-auto}"
    case "$mode" in
        always) printf -- '--no-sandbox' ;;
        never)  printf '' ;;
        auto)
            if app_sandbox_available; then
                printf ''
            else
                log_warn "unprivileged user namespaces are unavailable; generated launchers need --no-sandbox"
                printf -- '--no-sandbox'
            fi
            ;;
        *)
            log_warn "invalid APP_SANDBOX '$mode'; using auto"
            app_sandbox_flags_auto
            ;;
    esac
}

app_sandbox_flags_auto() {
    if app_sandbox_available; then printf ''; else printf -- '--no-sandbox'; fi
}

# Render the shared wrapper template with a safely quoted target binary,
# session-env preamble and the resolved sandbox flags.
app_write_wrapper() {
    local name="$1" binary="$2" extra_flags="$3"
    local sandbox_flags
    sandbox_flags="$(app_sandbox_flags)"
    local template="$DESK_ROOT/templates/wrappers/browser-wrapper.in"
    local env_template="$DESK_ROOT/templates/wrappers/session-env.in"
    local dest="$DESK_USER_HOME/.local/bin/$name"
    mkdir -p "${dest%/*}"
    python3 - "$template" "$env_template" "$dest" "$binary" "$extra_flags" "$sandbox_flags" <<'PY'
import shlex
import sys
template, env_template, dest, binary, flags, sandbox = sys.argv[1:]
with open(template, encoding="utf-8") as fh:
    text = fh.read()
with open(env_template, encoding="utf-8") as fh:
    env_block = fh.read().rstrip("\n")
text = text.replace("__DESK_SESSION_ENV__", env_block)
text = text.replace("__DESK_BIN__", shlex.quote(binary))
text = text.replace("__DESK_SANDBOX_FLAGS__", sandbox)
text = text.replace("__DESK_EXTRA_FLAGS__", flags)
with open(dest, "w", encoding="utf-8") as fh:
    fh.write(text)
PY
    chmod 0755 "$dest"
    log_info "wrote launcher: $dest"
}

# Rewrite Exec= lines of .desktop files matching a glob into our wrapper.
# Every Exec line (including desktop actions such as "New Incognito Window")
# is rewritten, and arguments from the original command are preserved so those
# actions keep working. Args: PATTERN WRAPPER DEST_DIR ONLY_FIRST (legacy).
app_rewrite_desktop_entries() {
    local pattern="$1" wrapper="$2" dest_dir="$3" only_first="${4:-0}" file
    local src_dir="${DESK_APP_DESKTAPPS_DIR:-/usr/share/applications}"
    mkdir -p "$dest_dir"
    local -a files=()
    shopt -s nullglob
    # Intentional glob: match desktop files by provider-supplied pattern.
    # shellcheck disable=SC2206
    files=("$src_dir"/$pattern)
    shopt -u nullglob
    (( ${#files[@]} )) || return 0
    python3 - "${files[@]}" -- "$dest_dir" "$wrapper" "$only_first" <<'PY'
import os
import shlex
import sys

sep = sys.argv.index("--")
files, dest_dir, wrapper, only_first = sys.argv[1:sep], sys.argv[sep+1], sys.argv[sep+2], sys.argv[sep+3] == "1"
for src in files:
    with open(src, encoding="utf-8", errors="replace") as fh:
        lines = fh.readlines()
    out, changed = [], False
    for line in lines:
        # Rewrite Exec in every group: the main entry and Desktop Actions
        # (e.g. "New Incognito Window") must all go through our wrapper.
        if line.startswith("Exec=") and not (only_first and changed):
            try:
                words = shlex.split(line.split("=", 1)[1].strip(), comments=False)
            except ValueError:
                words = []
            rest = words[1:] if words else []
            command = " ".join([shlex.quote(wrapper)] + rest)
            out.append("Exec=%s\n" % command)
            changed = True
        else:
            out.append(line)
    if changed:
        with open(os.path.join(dest_dir, os.path.basename(src)), "w", encoding="utf-8") as fh:
            fh.writelines(out)
PY
    update-desktop-database "$dest_dir" >/dev/null 2>&1 || true
}

# Remove user-level desktop entries whose Exec line points at our wrapper for
# the given application. Used by reinstall/repair to avoid stale launchers.
app_remove_launchers() {
    local name="$1"
    local wrapper="$DESK_USER_HOME/.local/bin/$name"
    local dir="$DESK_USER_HOME/.local/share/applications"
    rm -f -- "$wrapper"
    [[ -d "$dir" ]] || return 0
    python3 - "$dir" "$wrapper" <<'PY'
import glob
import os
import sys
directory, wrapper = sys.argv[1:]
for path in glob.glob(os.path.join(directory, "*.desktop")):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError:
        continue
    if wrapper in text:
        try:
            os.unlink(path)
        except OSError:
            pass
PY
    update-desktop-database "$dir" >/dev/null 2>&1 || true
}

# Managed PATH/alias block in ~/.bashrc, idempotent and safely bounded.
app_write_bashrc_block() {
    local rc="$DESK_USER_HOME/.bashrc"
    local begin="# >>> desk managed block >>>"
    local end="# <<< desk managed block <<<"
    # Blocks written by the previous release are replaced, not duplicated.
    local old_begin="# >>> cloudshell-desktop managed block >>>"
    local old_end="# <<< cloudshell-desktop managed block <<<"
    local bin_dir="$DESK_USER_HOME/.local/bin"
    python3 - "$rc" "$begin" "$end" "$old_begin" "$old_end" "$bin_dir" <<'PY'
import os
import sys
path, begin, end, old_begin, old_end, bin_dir = sys.argv[1:]
try:
    with open(path, encoding="utf-8") as fh:
        lines = fh.readlines()
except FileNotFoundError:
    lines = []
out, skipping = [], False
for line in lines:
    stripped = line.rstrip("\n")
    if stripped in (begin, old_begin):
        skipping = True
        continue
    if skipping:
        if stripped in (end, old_end):
            skipping = False
        continue
    out.append(line)
if skipping:
    raise SystemExit("unclosed desk block in .bashrc; refusing to rewrite")
while out and not out[-1].strip():
    out.pop()
if out:
    out.append("\n")
out.extend([
    begin + "\n",
    'case ":$PATH:" in *":%s:"*) ;; *) export PATH="%s:$PATH" ;; esac\n' % (bin_dir, bin_dir),
    end + "\n",
])
with open(path, "w", encoding="utf-8") as fh:
    fh.writelines(out)
PY
}

# ---------------------------------------------------------------------------
# Application lifecycle: state tracking, reinstall/repair and graphical launch
# ---------------------------------------------------------------------------

app_state_dir()      { printf '%s/apps\n' "$DESK_STATE_DIR"; }
app_state_file()     { printf '%s/%s.state\n'     "$(app_state_dir)" "$1"; }
app_log_file()       { printf '%s/%s.log\n'       "$(app_state_dir)" "$1"; }
app_progress_file()  { printf '%s/%s.inprogress\n' "$(app_state_dir)" "$1"; }

app_mark_inprogress() {
    private_dir "$(app_state_dir)"
    printf 'started=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" >"$(app_progress_file "$1")"
}
app_clear_inprogress() { rm -f -- "$(app_progress_file "$1")"; }

app_write_state() {
    local id="$1" state="$2" version="${3:-}" source="${4:-}"
    private_dir "$(app_state_dir)"
    printf 'STATE=%s\nVERSION=%s\nSOURCE=%s\nUPDATED=%s\n' \
        "$state" "$version" "$source" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
        >"$(app_state_file "$id")"
    chmod 600 "$(app_state_file "$id")"
}

app_read_state_field() {
    local id="$1" key="$2" file
    file="$(app_state_file "$id")"
    [[ -f "$file" ]] || return 1
    awk -F= -v k="$key" '$1==k {print substr($0, index($0,"=")+1); exit}' "$file"
}

# Optional per-provider hooks: app_<id>_binary and app_<id>_package.
app_binary() {
    local id="$1"
    local fn="app_${id}_binary"
    if declare -F "$fn" >/dev/null; then "$fn"; else command -v "$id" 2>/dev/null || true; fi
}
app_package_name() {
    local id="$1"
    local fn="app_${id}_package"
    if declare -F "$fn" >/dev/null; then "$fn"; else printf '%s\n' "$id"; fi
}
# Pattern that identifies a running instance of the app (may be provided by
# the module when the launcher is a symlink/script rather than the real binary).
app_process_pattern() {
    local id="$1"
    local fn="app_${id}_process_pattern" bin
    if declare -F "$fn" >/dev/null; then
        "$fn"
    else
        bin="$(app_binary "$id" 2>/dev/null || true)"
        basename "$(readlink -f "$bin" 2>/dev/null || printf '%s\n' "$bin")"
    fi
}

# Optional per-provider post-install verification. Downloading a DEB and
# writing a launcher is not proof that the real application is installed:
# providers such as opencode define app_<id>_verify_installed to check the
# installed package, the executable and the desktop entry. The generic
# fallback checks the executable and generated wrapper.
app_verify_installed() {
    local id="$1" bin
    local fn="app_${id}_verify_installed"
    if declare -F "$fn" >/dev/null 2>&1; then
        "$fn" >/dev/null 2>&1
        return $?
    fi
    bin="$(app_binary "$id" 2>/dev/null || true)"
    [[ -n "$bin" && -x "$bin" ]] || return 1
    [[ -x "$DESK_USER_HOME/.local/bin/$id" ]]
}

# Short label for `status` and `doctor`.
app_installed_label() {
    case "$(app_health "$1" 2>/dev/null || true)" in
        healthy|installed) printf 'Installed' ;;
        in-progress)       printf 'In progress' ;;
        broken)            printf 'Broken (launcher or executable missing)' ;;
        failed)            printf 'Failed (see apps status)' ;;
        *)                 printf 'Not installed' ;;
    esac
}

# Classify an application: healthy | broken | not installed | in-progress |
# failed | installed (present but untracked). A dpkg record alone is not enough.
app_health() {
    local id="$1" state bin wrapper
    [[ -f "$(app_progress_file "$id")" ]] && { printf 'in-progress\n'; return 0; }
    state="$(app_read_state_field "$id" STATE 2>/dev/null || true)"
    bin="$(app_binary "$id" 2>/dev/null || true)"
    wrapper="$DESK_USER_HOME/.local/bin/$id"
    if [[ -z "$bin" || ! -x "$bin" ]]; then
        case "$state" in
            installed|healthy) printf 'broken\n' ;;
            failed)            printf 'failed\n' ;;
            *)                 printf 'not installed\n' ;;
        esac
        return 0
    fi
    if [[ ! -x "$wrapper" ]]; then
        printf 'broken\n'; return 0
    fi
    if ! app_verify_installed "$id"; then
        case "$state" in
            failed) printf 'failed\n' ;;
            *)      printf 'broken\n' ;;
        esac
        return 0
    fi
    case "$state" in
        installed|healthy) printf 'healthy\n' ;;
        failed)            printf 'failed\n' ;;
        *)                 printf 'installed\n' ;;
    esac
}

# Install + configure with an explicit state marker and progress guard.
apps_install_one() {
    local id="$1" rc=0 version
    app_is_supported "$id" || { log_error "unknown application: $id"; return "$EX_USAGE"; }
    app_mark_inprogress "$id"
    if app_install "$id"; then
        app_configure "$id" || rc=$?
    else
        rc=$?
    fi
    app_clear_inprogress "$id"
    if (( rc == 0 )) && ! app_verify_installed "$id"; then
        log_error "$id post-install verification failed; refusing to report success"
        rc="$EX_PACKAGE"
    fi
    if (( rc == 0 )); then
        version="$(pkg_installed_version "$(app_package_name "$id")" 2>/dev/null || true)"
        app_write_state "$id" installed "$version" install
        log_success "$id installed and configured ($version)"
    else
        app_write_state "$id" failed "" "install (rc=$rc)"
        log_error "$id installation failed (exit $rc)"
    fi
    return "$rc"
}

# Reinstall from scratch: prune stale launchers/desktop entries first, repair a
# broken dpkg state where safe, then install and configure again.
apps_reinstall_one() {
    local id="$1" pkg failed=0
    app_is_supported "$id" || { log_error "unknown application: $id"; return "$EX_USAGE"; }
    pkg="$(app_package_name "$id")"
    if pkg_is_broken "$pkg"; then
        log_warn "$pkg has a broken package state; attempting dpkg repair"
        pkg_repair_dpkg || failed=1
    fi
    app_remove_launchers "$id"
    (( failed == 0 )) || {
        app_write_state "$id" failed "" "reinstall (dpkg repair failed)"
        return "$EX_PACKAGE"
    }
    apps_install_one "$id"
}

# Repair launchers/configuration without reinstalling when the binary is fine.
# Preserves user configuration and only rewrites generated launchers.
apps_repair_one() {
    local id="$1" health bin pkg
    app_is_supported "$id" || { log_error "unknown application: $id"; return "$EX_USAGE"; }
    health="$(app_health "$id")"
    case "$health" in
        "not installed"|failed) apps_install_one "$id"; return $? ;;
    esac
    bin="$(app_binary "$id" 2>/dev/null || true)"
    if [[ -z "$bin" || ! -x "$bin" ]]; then
        pkg="$(app_package_name "$id")"
        log_warn "$id executable is missing; attempting dpkg repair for $pkg"
        pkg_repair_dpkg || {
            log_error "automatic repair is unsafe or unavailable; reinstall with: desk apps reinstall $id"
            app_write_state "$id" failed "" repair
            return "$EX_PACKAGE"
        }
        bin="$(app_binary "$id" 2>/dev/null || true)"
        [[ -n "$bin" && -x "$bin" ]] || {
            log_error "executable still missing after dpkg repair; reinstall with: desk apps reinstall $id"
            app_write_state "$id" failed "" repair
            return "$EX_PACKAGE"
        }
    fi
    app_remove_launchers "$id"
    app_configure "$id" || return $?
    app_write_state "$id" installed "$(pkg_installed_version "$(app_package_name "$id")" 2>/dev/null || true)" repair
    log_success "$id repaired"
}

app_session_environment_ready() {
    [[ -n "${DISPLAY:-}" && -n "${XAUTHORITY:-}" ]] || return 1
    [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]] || return 1
    return 0
}

# Launch the real application in the current user's desktop session. Output is
# captured to a per-application log. An already-running instance is detected so
# a launcher bug cannot spawn duplicates; pass --force to override.
# True when a process matching PATTERN exists that is not this shell or one
# of its ancestors (whose command lines may legitimately contain the pattern).
app_process_running() {
    local pattern="$1" pid ancestor ppid
    command -v pgrep >/dev/null 2>&1 || return 1
    while IFS= read -r pid; do
        [[ -n "$pid" ]] || continue
        ancestor=$$
        while [[ "$ancestor" =~ ^[0-9]+$ && "$ancestor" != 1 ]]; do
            [[ "$ancestor" == "$pid" ]] && break
            ppid="$(awk '/^PPid:/ {print $2}' "/proc/$ancestor/status" 2>/dev/null || true)"
            [[ -n "$ppid" && "$ppid" != "$ancestor" ]] || break
            ancestor="$ppid"
        done
        [[ "$ancestor" == "$pid" ]] && continue
        return 0
    done < <(pgrep -f -- "$pattern" 2>/dev/null || true)
    return 1
}

apps_launch_one() {
    local id="$1" bin target log pid pattern force=0
    shift || true
    [[ "${1:-}" == "--force" ]] && { force=1; shift; }
    app_is_supported "$id" || { log_error "unknown application: $id"; return "$EX_USAGE"; }
    bin="$(app_binary "$id" 2>/dev/null || true)"
    if [[ -z "$bin" || ! -x "$bin" ]]; then
        log_error "$id executable not found; run: desk apps reinstall $id"
        return "$EX_PACKAGE"
    fi
    if ! app_session_environment_ready; then
        log_warn "DISPLAY/XAUTHORITY/DBUS are not set here; the wrapper will discover the active session"
    fi
    # Use a provider-specific process pattern when available: a launcher may be
    # a symlink/script while the real process runs a sibling binary.
    pattern="$(app_process_pattern "$id")"
    if (( ! force )) && app_process_running "$pattern"; then
        printf '%s is already running; not starting a duplicate (use --force to override)\n' "$id"
        return 0
    fi
    target="$DESK_USER_HOME/.local/bin/$id"
    [[ -x "$target" ]] || target="$bin"
    private_dir "$(app_state_dir)"
    log="$(app_log_file "$id")"
    : >>"$log"
    ( exec >>"$log" 2>&1; exec "$target" "$@" ) &
    pid=$!
    printf 'launched %s: pid %s\n' "$id" "$pid"
    printf 'log: %s\n' "$log"
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then
        log_success "$id is running (pid $pid, user $(id -un))"
        return 0
    fi
    if app_process_running "$pattern"; then
        log_info "$id forwarded this launch to its existing instance; no duplicate started"
        return 0
    fi
    log_error "$id exited immediately; inspect $log"
    return "$EX_SERVICE"
}

apps_logs_one() {
    local id="$1" log
    app_is_supported "$id" || { log_error "unknown application: $id"; return "$EX_USAGE"; }
    log="$(app_log_file "$id")"
    printf '%s\n' "--- $id launch log: $log ---"
    if [[ -f "$log" ]]; then
        service_tail_log "$log" 80
    else
        printf '(no launch log yet)\n'
    fi
}

apps_status_one() {
    local id="$1" state version detail
    app_is_supported "$id" || { log_error "unknown application: $id"; return "$EX_USAGE"; }
    state="$(app_health "$id")"
    version="$(pkg_installed_version "$(app_package_name "$id")" 2>/dev/null || true)"
    case "$state" in
        healthy)    detail="package $version, launcher and executable present" ;;
        installed)  detail="present but not tracked by desk" ;;
        broken)     detail="executable or launcher is missing/corrupt" ;;
        "not installed") detail="no executable found" ;;
        failed)     detail="last operation failed; see apps logs or reinstall" ;;
        in-progress) detail="an installation is active or was interrupted" ;;
    esac
    printf '%-12s %-14s %s\n' "$id" "$state" "$detail"
}

cmd_apps() {
    local sub="${1:-list}" id rc=0
    (( $# )) && shift
    case "$sub" in
        list) apps_list ;;
        status)
            if (( $# )); then
                for id in "$@"; do apps_status_one "$id" || rc=$?; done
            else
                for id in "${DESK_APP_IDS[@]}"; do apps_status_one "$id" || rc=$?; done
            fi
            ;;
        install|reinstall|repair|logs)
            (( $# == 1 )) || { log_error "usage: apps $sub ID"; return "$EX_USAGE"; }
            id="$1"
            case "$sub" in
                install)   apps_install_one "$id" ;;
                reinstall) apps_reinstall_one "$id" ;;
                repair)    apps_repair_one "$id" ;;
                logs)      apps_logs_one "$id" ;;
            esac
            return $?
            ;;
        launch)
            (( $# >= 1 )) || { log_error "usage: apps launch ID [--force] [ARGS...]"; return "$EX_USAGE"; }
            apps_launch_one "$@"
            return $?
            ;;
        *)
            log_error "unknown apps subcommand: $sub (use list|status|install|reinstall|repair|launch|logs)"
            return "$EX_USAGE"
            ;;
    esac
    return "$rc"
}

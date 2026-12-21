#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Custom DEB package manager.
#
# Manifests are strict KEY=VALUE files (never sourced). Packages come from a
# pinned GitHub release or a direct URL. Architecture and checksum checks are
# mandatory before installation; remote scripts are never executed as root.

# shellcheck shell=bash

readonly PKG_MANIFEST_KEYS="ID DESCRIPTION SOURCE URL REPO VERSION ASSET ARCHITECTURES SHA256 DEPENDS INSTALL_OPTIONS POST_INSTALL"

pkg_manifest_path() {
    printf '%s/%s.conf\n' "$DESK_PACKAGES_DIR" "$1"
}

pkg_manifest_parse() {
    local file="$1"
    local -n dest="$2"
    local line key value lineno=0
    dest=()
    [[ -f "$file" ]] || {
        log_error "package not found: $file"
        return 1
    }
    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$(( lineno + 1 ))
        line="${line%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        [[ "$line" == *=* ]] || {
            log_error "manifest parse error at $file:$lineno"
            return 1
        }
        key="${line%%=*}"
        value="${line#*=}"
        if [[ " $PKG_MANIFEST_KEYS " != *" $key "* ]]; then
            log_error "unknown manifest key at $file:$lineno: $key"
            return 1
        fi
        [[ -z "${dest[$key]+x}" ]] || {
            log_error "duplicate manifest key at $file:$lineno: $key"
            return 1
        }
        dest["$key"]="$value"
    done <"$file"
    # Pass the caller's array name, not our nameref, to avoid a nameref chain.
    pkg_manifest_validate "$2" || return 1
}

pkg_manifest_validate() {
    local -n _pmv="$1"
    local value
    value="${_pmv[ID]:-}"
    validate_identifier "$value" || { log_error "invalid package ID: $value"; return 1; }
    case "${_pmv[SOURCE]:-}" in
        github)
            validate_repo "${_pmv[REPO]:-}" || { log_error "invalid REPO: ${_pmv[REPO]:-}"; return 1; }
            [[ "${_pmv[VERSION]:-}" =~ ^[A-Za-z0-9._-]+$ ]] || {
                log_error "invalid VERSION tag: ${_pmv[VERSION]:-}"
                return 1
            }
            [[ "${_pmv[URL]:-}" != *'://'* ]] || {
                log_error "github manifests must not set URL"
                return 1
            }
            ;;
        url)
            validate_url "${_pmv[URL]:-}" || { log_error "invalid URL: ${_pmv[URL]:-}"; return 1; }
            [[ -z "${_pmv[REPO]:-}" ]] || {
                log_error "direct URL manifests must not set REPO"
                return 1
            }
            ;;
        *)
            log_error "manifest SOURCE must be github or url"
            return 1
            ;;
    esac
    if [[ -n "${_pmv[SHA256]:-}" ]] && ! validate_sha256 "${_pmv[SHA256]}"; then
        log_error "invalid SHA256 in manifest"
        return 1
    fi
    if [[ -n "${_pmv[ASSET]:-}" && ! "${_pmv[ASSET]}" =~ ^[A-Za-z0-9._+-]+\.deb$ ]]; then
        log_error "invalid ASSET filename: ${_pmv[ASSET]}"
        return 1
    fi
    if [[ -n "${_pmv[ARCHITECTURES]:-}" ]] && ! validate_csv_identifiers "${_pmv[ARCHITECTURES]}"; then
        log_error "invalid ARCHITECTURES list: ${_pmv[ARCHITECTURES]}"
        return 1
    fi
    return 0
}

pkg_manifest_write() {
    local -n _pmw="$1"
    local file key tmp
    private_dir "$DESK_PACKAGES_DIR"
    file="$(pkg_manifest_path "${_pmw[ID]}")"
    tmp="$(mktemp "${DESK_PACKAGES_DIR}/.manifest.XXXXXX")"
    {
        printf '# Desk custom package manifest\n'
        for key in $PKG_MANIFEST_KEYS; do
            [[ -n "${_pmw[$key]:-}" ]] && printf '%s=%s\n' "$key" "${_pmw[$key]}"
        done
    } >"$tmp"
    chmod 600 "$tmp"
    mv -f "$tmp" "$file"
}

package_add() {
    local -A m=()
    local name="" description="" url="" repo="" version="latest" asset="" arch=""
    local sha="" depends="" options="" hook="" force=0
    while (( $# )); do
        case "$1" in
            --name|--description|--url|--repo|--version|--asset|--arch|\
            --sha256|--depends|--options|--post-install)
                [[ $# -ge 2 ]] || { log_error "$1 requires a value"; return "$EX_USAGE"; }
                ;;
        esac
        case "$1" in
            --name)        name="${2-}"; shift 2 ;;
            --description) description="${2-}"; shift 2 ;;
            --url)         url="${2-}"; shift 2 ;;
            --repo)        repo="${2-}"; shift 2 ;;
            --version)     version="${2-}"; shift 2 ;;
            --asset)       asset="${2-}"; shift 2 ;;
            --arch)        arch="${2-}"; shift 2 ;;
            --sha256)      sha="${2-}"; shift 2 ;;
            --depends)     depends="${2-}"; shift 2 ;;
            --options)     options="${2-}"; shift 2 ;;
            --post-install) hook="${2-}"; shift 2 ;;
            --force)       force=1; shift ;;
            *) log_error "unknown package add option: $1"; return "$EX_USAGE" ;;
        esac
    done
    validate_identifier "$name" || {
        log_error "--name must match [A-Za-z][A-Za-z0-9_-]*"
        return "$EX_USAGE"
    }
    local path
    path="$(pkg_manifest_path "$name")"
    if [[ -f "$path" ]] && (( ! force )); then
        log_error "package '$name' already exists (use --force to replace)"
        return "$EX_PACKAGE"
    fi
    if [[ -n "$url" && -n "$repo" ]] || [[ -z "$url" && -z "$repo" ]]; then
        log_error "provide exactly one of --url or --repo"
        return "$EX_USAGE"
    fi
    if [[ -n "$url" ]]; then
        m[SOURCE]="url"; m[URL]="$url"
    else
        m[SOURCE]="github"; m[REPO]="$repo"; m[VERSION]="$version"
    fi
    m[ID]="$name"
    [[ -n "$description" ]] && m[DESCRIPTION]="$description"
    [[ -n "$asset" ]] && m[ASSET]="$asset"
    [[ -n "$arch" ]] && m[ARCHITECTURES]="$arch"
    [[ -n "$sha" ]] && m[SHA256]="$sha"
    [[ -n "$depends" ]] && m[DEPENDS]="$depends"
    [[ -n "$options" ]] && m[INSTALL_OPTIONS]="$options"
    [[ -n "$hook" ]] && m[POST_INSTALL]="$hook"

    pkg_manifest_validate m || return "$EX_CONFIG"
    pkg_manifest_write m
    log_success "added package '$name' (${m[SOURCE]})"
}

package_install_named() {
    local id="$1"
    local -A m=()
    local -a deps=() options=()
    local manifest json meta deb url sums="" digest="" asset tag name expected arch
    manifest="$(pkg_manifest_path "$id")"
    pkg_manifest_parse "$manifest" m || return "$EX_CONFIG"
    platform_detect
    arch="$P_ARCH"

    if [[ -n "${m[ARCHITECTURES]:-}" ]]; then
        if ! csv_contains "${m[ARCHITECTURES]}" "$arch" \
           && ! csv_contains "${m[ARCHITECTURES]}" "all"; then
            log_error "package '$id' does not support architecture $arch"
            return "$EX_PLATFORM"
        fi
    fi

    case "${m[SOURCE]}" in
        github)
            json="$(app_tmp_file "${id}-release.json")"
            meta="$(app_tmp_file "${id}-asset.txt")"
            if [[ "${m[VERSION]}" == "latest" ]]; then
                github_api_get "/repos/${m[REPO]}/releases/latest" "$json" || return "$EX_DOWNLOAD"
                github_select_asset "$json" "$arch" "${m[ASSET]:-}" 0 "$meta" || return "$EX_DOWNLOAD"
            else
                github_api_get "/repos/${m[REPO]}/releases/tags/${m[VERSION]}" "$json" || return "$EX_DOWNLOAD"
                github_select_asset "$json" "$arch" "${m[ASSET]:-}" 1 "$meta" || return "$EX_DOWNLOAD"
            fi
            read_release_meta "$meta" || return "$EX_DOWNLOAD"
            tag="$DESK_RELEASE_TAG" asset="$DESK_RELEASE_ASSET" url="$DESK_RELEASE_URL"
            digest="$DESK_RELEASE_DIGEST"
            if [[ -n "$DESK_RELEASE_SUMS_URL" ]]; then
                sums="$(app_tmp_file "${id}-SHA256SUMS")"
                http_get "$DESK_RELEASE_SUMS_URL" "$sums" || return "$EX_DOWNLOAD"
            fi
            ;;
        url)
            url="${m[URL]}"
            asset="$(basename "${url%%\?*}")"
            tag="direct"
            [[ "$asset" =~ \.deb$ ]] || {
                log_error "direct URL does not point to a .deb file: $url"
                return "$EX_USAGE"
            }
            ;;
    esac

    app_deb_tmp_dir >/dev/null || return "$EX_DOWNLOAD"
    deb="$(app_deb_tmp_file "${id}-${asset}")"
    http_get "$url" "$deb" || return "$EX_DOWNLOAD"
    expected="${m[SHA256]:-$digest}"
    if ! verify_download "$deb" "$expected" "$sums" "$asset" "package '$id'"; then
        return "$EX_DOWNLOAD"
    fi

    local allowed="${m[ARCHITECTURES]:-$arch}"
    deb_validate_arch "$deb" "$allowed" || return "$EX_PACKAGE"

    # Dependency list is explicit in the manifest; APT also resolves DEB deps.
    if [[ -n "${m[DEPENDS]:-}" ]]; then
        csv_to_array "${m[DEPENDS]}" deps
        if (( ${#deps[@]} )); then
            pkg_install "${deps[@]}" || return "$EX_PACKAGE"
        fi
    fi

    # Only an explicit allowlist of APT options is accepted.
    if [[ -n "${m[INSTALL_OPTIONS]:-}" ]]; then
        local -a words=()
        read -r -a words <<<"${m[INSTALL_OPTIONS]}"
        local opt
        for opt in "${words[@]}"; do
            case "$opt" in
                --allow-downgrades|--no-install-recommends) options+=("$opt") ;;
                *) log_error "unsupported INSTALL_OPTIONS token: $opt"; return "$EX_CONFIG" ;;
            esac
        done
    fi

    pkg_install_deb "$deb" "${options[@]}" || return "$EX_PACKAGE"
    name="$(deb_package_name "$deb")"
    local version
    version="$(deb_version "$deb")"
    pkg_record_install "$id" "$version" "$url"
    app_deb_cleanup
    log_success "installed package '$id' ($name $version, source $tag)"

    if [[ -n "${m[POST_INSTALL]:-}" ]]; then
        if ! is_true "$(cfg_get ALLOW_POST_INSTALL_HOOKS)"; then
            log_warn "post-install hook present but ALLOW_POST_INSTALL_HOOKS=false; skipped"
        else
            local hook="${m[POST_INSTALL]}"
            if [[ "$hook" == *"://"* || "$hook" != "$DESK_PACKAGES_DIR/"* || ! -f "$hook" ]]; then
                log_error "post-install hook must be a local file under $DESK_PACKAGES_DIR"
                return "$EX_CONFIG"
            fi
            log_warn "running local post-install hook as $(id -un): $hook"
            bash "$hook" || {
                log_error "post-install hook failed for '$id'"
                return "$EX_PACKAGE"
            }
        fi
    fi
}

package_list() {
    local file id source version arch sha
    private_dir "$DESK_PACKAGES_DIR"
    printf '%-18s %-8s %-12s %-12s %s\n' "ID" "SOURCE" "VERSION" "ARCH" "CHECK"
    shopt -s nullglob
    for file in "$DESK_PACKAGES_DIR"/*.conf; do
        id="$(basename "$file" .conf)"
        source="$(awk -F= '$1=="SOURCE" {print $2}' "$file")"
        version="$(awk -F= '$1=="VERSION" {print $2}' "$file")"
        [[ -n "$version" ]] || version="direct"
        arch="$(awk -F= '$1=="ARCHITECTURES" {print $2}' "$file")"
        sha="$(awk -F= '$1=="SHA256" {print $2}' "$file")"
        printf '%-18s %-8s %-12s %-12s %s\n' "$id" "$source" "$version" \
            "${arch:-any}" "${sha:+sha256-pinned}"
    done
    shopt -u nullglob
}

package_show() {
    local id="$1" file key value
    file="$(pkg_manifest_path "$id")"
    [[ -f "$file" ]] || { log_error "package not found: $id"; return "$EX_PACKAGE"; }
    printf 'Package: %s\n' "$id"
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        value="${line#*=}"
        printf '  %-16s %s\n' "$key:" "$value"
    done <"$file"
}

package_remove() {
    local id="$1"
    local file
    file="$(pkg_manifest_path "$id")"
    [[ -f "$file" ]] || { log_error "package not found: $id"; return "$EX_PACKAGE"; }
    rm -f "$file"
    log_success "removed package definition '$id' (installed system package was not removed)"
}

# Check a pinned GitHub package for a newer release; optionally update the
# manifest and install it. Direct-URL packages cannot be resolved automatically.
package_update_named() {
    local id="$1" install=0
    shift || true
    while (( $# )); do
        case "$1" in
            --install) install=1; shift ;;
            -h|--help) printf 'Usage: package update ID [--install]\n'; return 0 ;;
            *) log_error "unknown package update option: $1"; return "$EX_USAGE" ;;
        esac
    done
    local -A m=()
    local manifest json meta new_tag new_asset current
    manifest="$(pkg_manifest_path "$id")"
    pkg_manifest_parse "$manifest" m || return "$EX_CONFIG"
    if [[ "${m[SOURCE]}" != github ]]; then
        log_error "package '$id' uses a direct URL; update its manifest manually"
        return "$EX_USAGE"
    fi
    platform_detect
    local arch="$P_ARCH" allow_pre=0
    [[ "${m[VERSION]}" == latest ]] || allow_pre=1
    json="$(app_tmp_file "${id}-update-release.json")"
    meta="$(app_tmp_file "${id}-update-asset.txt")"
    if [[ "${m[VERSION]}" == latest ]]; then
        github_api_get "/repos/${m[REPO]}/releases/latest" "$json" || return "$EX_DOWNLOAD"
    else
        github_api_get "/repos/${m[REPO]}/releases/tags/${m[VERSION]}" "$json" || return "$EX_DOWNLOAD"
    fi
    github_select_asset "$json" "$arch" "${m[ASSET]:-}" "$allow_pre" "$meta" || return "$EX_DOWNLOAD"
    read_release_meta "$meta" || return "$EX_DOWNLOAD"
    new_tag="$DESK_RELEASE_TAG" new_asset="$DESK_RELEASE_ASSET"
    current="${m[VERSION]:-latest}"

    if [[ "$current" == latest ]]; then
        log_info "package '$id' tracks latest (current release: $new_tag / $new_asset)"
        if (( install )); then package_install_named "$id"; fi
        return $?
    fi
    if [[ "$current" == "$new_tag" ]]; then
        log_success "package '$id' is up to date ($new_tag / $new_asset)"
        return "$EX_OK"
    fi
    printf 'Update available for %s: %s -> %s (%s)\n' "$id" "$current" "$new_tag" "$new_asset"
    (( install )) || {
        printf 'Re-run with --install to update the manifest and install it.\n'
        return "$EX_OK"
    }
    m[VERSION]="$new_tag"
    [[ -n "${m[ASSET]:-}" ]] && m[ASSET]="$new_asset"
    if [[ -n "${m[SHA256]:-}" ]]; then
        log_warn "clearing pinned SHA256 (it belongs to the previous asset)"
        unset 'm[SHA256]'
    fi
    pkg_manifest_write m
    log_info "manifest updated to $new_tag / $new_asset"
    package_install_named "$id"
}

cmd_package() {
    local sub="${1:-list}"
    (( $# )) && shift
    case "$sub" in
        add)     package_add "$@" ;;
        update)
            (( $# >= 1 )) || { log_error "usage: package update ID [--install]"; return "$EX_USAGE"; }
            package_update_named "$@"
            ;;
        install)
            (( $# == 1 )) || { log_error "usage: package install <id>"; return "$EX_USAGE"; }
            package_install_named "$1"
            ;;
        list)    package_list ;;
        show)
            (( $# == 1 )) || { log_error "usage: package show <id>"; return "$EX_USAGE"; }
            package_show "$1"
            ;;
        remove)
            (( $# == 1 )) || { log_error "usage: package remove <id>"; return "$EX_USAGE"; }
            package_remove "$1"
            ;;
        *)
            log_error "unknown package subcommand: $sub (use add|install|update|list|show|remove)"
            return "$EX_USAGE"
            ;;
    esac
}

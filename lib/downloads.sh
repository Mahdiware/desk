#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# downloads.sh - HTTPS downloads, GitHub release resolution and checksums.
#
# GitHub JSON is parsed with Python 3's json module because the GitHub API is
# structured data; shell string parsing would be fragile here.

# shellcheck shell=bash
# shellcheck disable=SC2034

if [[ -n "${CSD_DOWNLOADS_LOADED:-}" ]]; then return 0; fi
CSD_DOWNLOADS_LOADED=1

: "${CSD_GITHUB_API:=https://api.github.com}"
# Allow this library to be tested without loading the full config stack.
declare -p CSD_CFG >/dev/null 2>&1 || declare -gA CSD_CFG=()
# Tests may set CSD_CURL_ARGS_SET=1 and clear this array for file:// fixtures.
declare -ga CSD_CURL_ARGS=()
if [[ -z "${CSD_CURL_ARGS_SET:-}" ]]; then
    CSD_CURL_ARGS=(--proto '=https' --proto-redir '=https')
fi

# http_get URL DEST [curl options...]
http_get() {
    local url="$1" dest="$2"
    shift 2
    log_debug "downloading $url"
    if ! curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 900 \
        "${CSD_CURL_ARGS[@]}" "$@" "$url" -o "$dest"; then
        log_error "download failed: $url"
        return 1
    fi
    [[ -s "$dest" ]] || {
        log_error "downloaded file is empty: $url"
        return 1
    }
}

# API path for releases of THIS project (never a placeholder / foreign repo).
# Usage: csd_release_api_path [latest|tags/TAG]
csd_release_api_path() {
    local which="${1:-latest}"
    printf '/repos/%s/releases/%s\n' "${CSD_REPOSITORY_SLUG:-${CSD_REPOSITORY:-Mahdiware/cloudshell-desktop}}" "$which"
}

# Fetch a GitHub API resource with explicit handling for missing releases,
# rate limits, server errors, network failures and invalid JSON.
github_api_get() {
    local path="$1" dest="$2" url tmp http_code="" rc=0
    local -a headers=(
        -H 'Accept: application/vnd.github+json'
        -H 'X-GitHub-Api-Version: 2022-11-28'
    )
    [[ -n "${GITHUB_TOKEN:-}" ]] && headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
    url="${CSD_GITHUB_API%/}$path"
    tmp="$(mktemp "${TMPDIR:-/tmp}/csd-gh-code.XXXXXX")" || return "$EX_DOWNLOAD"
    if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 120 \
        "${CSD_CURL_ARGS[@]}" "${headers[@]}" \
        -o "$dest" -w '%{http_code}' "$url" >"$tmp"; then
        rc=0
    else
        rc=$?
    fi
    http_code="$(cat "$tmp" 2>/dev/null || printf '000')"
    rm -f -- "$tmp"
    if (( rc != 0 )) || [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        case "$http_code" in
            404) log_error "GitHub release not found: $path (verify tag and repository ${CSD_REPOSITORY_SLUG:-Mahdiware/cloudshell-desktop})" ;;
            403|429) log_error "GitHub API rate limit or access denied (HTTP $http_code); retry later or set GITHUB_TOKEN" ;;
            5*) log_error "GitHub API server error (HTTP $http_code); retry later" ;;
            000) log_error "network failure contacting GitHub API: $url" ;;
            *) log_error "GitHub API request failed (HTTP ${http_code:-unknown}): $url" ;;
        esac
        return "$EX_DOWNLOAD"
    fi
    [[ -s "$dest" ]] || {
        log_error "GitHub API returned an empty response: $url"
        return "$EX_DOWNLOAD"
    }
    if ! python3 -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$dest" 2>/dev/null; then
        log_error "GitHub API returned invalid JSON: $url"
        return "$EX_DOWNLOAD"
    fi
    return 0
}

# Resolve a release and select one .deb asset.
# Args: JSON_FILE ARCH REQUESTED_ASSET ALLOW_PRERELEASE OUT_META
# Metadata lines: TAG, ASSET_NAME, DOWNLOAD_URL, DIGEST, SUMS_URL
github_select_asset() {
    local json="$1" arch="$2" requested="$3" allow_pre="$4" meta="$5"
    python3 - "$json" "$arch" "$requested" "$allow_pre" "$meta" <<'PY'
import json
import re
import sys

json_path, arch, requested, allow_pre, out_path = sys.argv[1:]
try:
    with open(json_path, encoding="utf-8") as fh:
        release = json.load(fh)
except (OSError, ValueError) as exc:
    raise SystemExit(f"cannot read GitHub release JSON: {exc}")
if not isinstance(release, dict):
    raise SystemExit("GitHub release JSON is not an object")

if allow_pre != "1" and (release.get("draft") or release.get("prerelease")):
    raise SystemExit("release is a draft or prerelease; pin a stable tag explicitly")

assets = [a for a in release.get("assets", []) if a.get("name", "").lower().endswith(".deb")]
if not assets:
    raise SystemExit("release contains no .deb assets")

tag = release.get("tag_name", "")
chosen = None
if requested:
    chosen = next((a for a in assets if a.get("name") == requested), None)
    if chosen is None:
        names = ", ".join(sorted(a["name"] for a in assets))
        raise SystemExit(f"asset {requested!r} not found in release {tag!r}. Available: {names}")
else:
    tokens = {
        "amd64": ("amd64", "x86_64", "x64"),
        "arm64": ("arm64", "aarch64"),
        "armhf": ("armhf", "armv7"),
    }.get(arch, (arch,))
    def matches(a):
        name = a["name"].lower()
        arch_hit = any(re.search(r"(^|[-_.])" + re.escape(t) + r"([-_.]|$)", name) for t in tokens)
        universal = re.search(r"(^|[-_.])all([-_.]|$)", name) is not None
        return arch_hit or universal
    candidates = [a for a in assets if matches(a)]
    if not candidates:
        names = ", ".join(sorted(a["name"] for a in assets))
        raise SystemExit(f"no .deb asset matches architecture {arch!r} in {tag!r}. Available: {names}")
    if len(candidates) > 1:
        names = ", ".join(sorted(a["name"] for a in candidates))
        raise SystemExit(f"ambiguous .deb assets for {arch!r}: {names}. Use --asset to choose one.")
    chosen = candidates[0]

sums = None
for a in release.get("assets", []):
    n = a.get("name", "").lower()
    if re.search(r"(sha256sums|checksums|\.sha256$)", n):
        sums = a.get("browser_download_url", "")
        break

with open(out_path, "w", encoding="utf-8") as fh:
    fh.write(tag + "\n")
    fh.write(chosen.get("name", "") + "\n")
    fh.write(chosen.get("browser_download_url", "") + "\n")
    fh.write((chosen.get("digest") or "") + "\n")
    fh.write((sums or "") + "\n")
PY
}

read_release_meta() {
    local file="$1"
    CSD_RELEASE_TAG="$(sed -n '1p' "$file")"
    CSD_RELEASE_ASSET="$(sed -n '2p' "$file")"
    CSD_RELEASE_URL="$(sed -n '3p' "$file")"
    CSD_RELEASE_DIGEST="$(sed -n '4p' "$file")"
    CSD_RELEASE_SUMS_URL="$(sed -n '5p' "$file")"
    [[ -n "$CSD_RELEASE_TAG" && -n "$CSD_RELEASE_ASSET" && -n "$CSD_RELEASE_URL" ]]
}

verify_sha256() {
    local file="$1" expected="$2"
    validate_sha256 "$expected" || {
        log_error "invalid SHA-256 value: $expected"
        return 1
    }
    printf '%s  %s\n' "$expected" "$file" | sha256sum --check --status
}

# Look up an asset name inside a SHA256SUMS file and verify it.
verify_sums_file() {
    local file="$1" sums="$2" name="$3" expected
    expected="$(awk -v name="$name" '
        { h = $1; n = $2; sub(/^\*/, "", n); sub(/^.*\//, "", n);
          if (n == name) { print h; exit } }
    ' "$sums")"
    [[ -n "$expected" ]] || {
        log_error "no SHA-256 entry for $name in $sums"
        return 1
    }
    verify_sha256 "$file" "$expected"
}

# Central verification policy.
# Args: FILE EXPECTED_SHA256 SUMS_FILE ASSET_NAME LABEL
verify_download() {
    local file="$1" expected="${2:-}" sums="${3:-}" name label
    name="${4:-$(basename "$file")}"
    label="${5:-$name}"
    local policy="${CSD_CFG[CHECKSUM_POLICY]:-auto}"
    if [[ "$expected" == sha256:* ]]; then
        expected="${expected#sha256:}"
    fi
    if [[ -n "$expected" ]]; then
        verify_sha256 "$file" "$expected" || {
            log_error "checksum mismatch for $label"
            return 1
        }
        log_info "verified SHA-256 for $label"
        return 0
    fi
    if [[ -n "$sums" && -f "$sums" ]]; then
        if verify_sums_file "$file" "$sums" "$name"; then
            log_info "verified SHA-256 (SHA256SUMS) for $label"
            return 0
        fi
        log_error "SHA256SUMS verification failed for $label"
        return 1
    fi
    if [[ "$policy" == "require" ]]; then
        log_error "no SHA-256 checksum available for $label and CHECKSUM_POLICY=require"
        return 1
    fi
    # Never silently accept an unverified download: warn prominently.
    log_warn "no SHA-256 published for $label; relying on HTTPS and DEB validation only"
    log_file WARN "UNVERIFIED download accepted by policy=auto: $label"
    return 0
}

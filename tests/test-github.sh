#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_authoritative_repository() {
    assert_eq "Mahdiware/cloudshell-desktop" "$CSD_REPOSITORY_SLUG"
    assert_eq "https://github.com/Mahdiware/cloudshell-desktop" "$CSD_REPOSITORY_URL"
    assert_eq "Mahdiware/cloudshell-desktop" "$CSD_REPOSITORY"
    assert_eq "/repos/Mahdiware/cloudshell-desktop/releases/latest" "$(csd_release_api_path)"
    assert_eq "/repos/Mahdiware/cloudshell-desktop/releases/tags/v1.2.0" \
        "$(csd_release_api_path tags/v1.2.0)"
    assert_contains "$(bash "$CSD_ROOT/bin/cloudshell-desktop" version)" \
        "https://github.com/Mahdiware/cloudshell-desktop"
}

test_no_placeholder_references_remain() {
    local hits p1 p2 p3 p4
    # Built by concatenation so this test file does not itself contain the
    # placeholder strings it searches for.
    p1="OWNER/""REPOSITORY"
    p2="github.com/""OWNER"
    p3="raw.githubusercontent.com/""OWNER"
    p4="cd ""REPOSITORY"
    # The changelog and the production-readiness report legitimately quote
    # these strings when describing the fix; exclude those two meta documents.
    hits="$(grep -RIn --exclude-dir=.git \
        --exclude='CHANGELOG.md' --exclude='PRODUCTION-READINESS-REPORT.md' \
        -E "$p1|$p2|$p3|$p4" "$CSD_ROOT" 2>/dev/null || true)"
    assert_eq "" "$hits"
    # External examples such as OWNER/REPO in custom-package docs are valid and
    # must not be rewritten; verify one still exists.
    assert_contains "$(cat "$CSD_ROOT/docs/CUSTOM-PACKAGES.md")" "OWNER/REPO"
}

make_fake_curl() {
    local dir="$TEST_TMP/fakecurl"
    mkdir -p "$dir"
    cat >"$dir/curl" <<'EOF'
#!/usr/bin/env bash
code="${FAKE_HTTP_CODE:-200}"
dest=""
prev=""
for a in "$@"; do
    [[ "$prev" == "-o" ]] && dest="$a"
    prev="$a"
done
if [[ -n "$dest" ]]; then
    if [[ "${FAKE_BAD_JSON:-0}" == 1 ]]; then
        printf 'not json at all' >"$dest"
    else
        printf '{"tag_name":"v1","assets":[]}' >"$dest"
    fi
fi
printf '%s' "$code"
[[ "${FAKE_CURL_FAIL:-0}" == 1 ]] && exit 22
exit 0
EOF
    chmod 0755 "$dir/curl"
    printf '%s\n' "$dir"
}

test_api_success_and_json_validation() {
    local dir out
    dir="$(make_fake_curl)"
    PATH="$dir:$PATH"
    export FAKE_HTTP_CODE=200 FAKE_BAD_JSON=0 FAKE_CURL_FAIL=0
    assert_true github_api_get "/repos/Mahdiware/cloudshell-desktop/releases/latest" "$TEST_TMP/api.json"
    assert_contains "$(cat "$TEST_TMP/api.json")" "tag_name"
    export FAKE_BAD_JSON=1
    out="$(github_api_get /some/path "$TEST_TMP/bad.json" 2>&1)" || true
    assert_contains "$out" "invalid JSON"
    PATH="${PATH#"$dir":}"
}

test_api_missing_rate_limited_network_failure() {
    local dir out rc
    dir="$(make_fake_curl)"
    PATH="$dir:$PATH"
    export FAKE_BAD_JSON=0 FAKE_CURL_FAIL=0
    export FAKE_HTTP_CODE=404
    out="$(github_api_get /missing "$TEST_TMP/404.json" 2>&1)" || rc=$?
    assert_eq "$EX_DOWNLOAD" "${rc:-0}"
    assert_contains "$out" "not found"
    rc=0
    export FAKE_CURL_FAIL=0
    export FAKE_HTTP_CODE=403
    out="$(github_api_get /limited "$TEST_TMP/403.json" 2>&1)" || rc=$?
    assert_eq "$EX_DOWNLOAD" "${rc:-0}"
    assert_contains "$out" "rate limit"
    rc=0
    export FAKE_HTTP_CODE=000 FAKE_CURL_FAIL=1
    out="$(github_api_get /offline "$TEST_TMP/000.json" 2>&1)" || rc=$?
    assert_eq "$EX_DOWNLOAD" "${rc:-0}"
    assert_contains "$out" "network failure"
    PATH="${PATH#"$dir":}"
}

test_release_asset_selection_errors() {
    printf '' >"$TEST_TMP/empty.json"
    assert_false github_select_asset "$TEST_TMP/empty.json" amd64 "" 0 "$TEST_TMP/meta"
    printf '[]' >"$TEST_TMP/array.json"
    assert_false github_select_asset "$TEST_TMP/array.json" amd64 "" 0 "$TEST_TMP/meta"
    printf '{"tag_name":"v1","assets":[]}' >"$TEST_TMP/noassets.json"
    assert_false github_select_asset "$TEST_TMP/noassets.json" amd64 "" 0 "$TEST_TMP/meta"
}

run_tests "$0"

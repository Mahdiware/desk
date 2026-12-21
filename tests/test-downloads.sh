#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

write_fixture() {
    cat >"$TEST_TMP/release.json" <<'JSON'
{
  "tag_name": "v1.2.0",
  "draft": false,
  "prerelease": false,
  "assets": [
    {"name": "example_1.2.0_amd64.deb", "browser_download_url": "https://example.com/amd64.deb", "digest": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"},
    {"name": "example_1.2.0_arm64.deb", "browser_download_url": "https://example.com/arm64.deb"},
    {"name": "SHA256SUMS", "browser_download_url": "https://example.com/SHA256SUMS"},
    {"name": "source.tar.gz", "browser_download_url": "https://example.com/source.tar.gz"}
  ]
}
JSON
}

test_asset_selection_by_arch() {
    write_fixture
    assert_true github_select_asset "$TEST_TMP/release.json" amd64 "" 0 "$TEST_TMP/meta"
    assert_eq "v1.2.0" "$(sed -n '1p' "$TEST_TMP/meta")"
    assert_eq "example_1.2.0_amd64.deb" "$(sed -n '2p' "$TEST_TMP/meta")"
    assert_eq "https://example.com/amd64.deb" "$(sed -n '3p' "$TEST_TMP/meta")"
    assert_eq "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" "$(sed -n '4p' "$TEST_TMP/meta")"
    assert_eq "https://example.com/SHA256SUMS" "$(sed -n '5p' "$TEST_TMP/meta")"
}

test_asset_selection_exact_and_negative() {
    write_fixture
    assert_true github_select_asset "$TEST_TMP/release.json" amd64 "example_1.2.0_arm64.deb" 0 "$TEST_TMP/meta2"
    assert_eq "example_1.2.0_arm64.deb" "$(sed -n '2p' "$TEST_TMP/meta2")"
    assert_false github_select_asset "$TEST_TMP/release.json" amd64 "missing.deb" 0 "$TEST_TMP/meta3"
    cat >"$TEST_TMP/prerelease.json" <<'JSON'
{"tag_name":"v2","draft":false,"prerelease":true,"assets":[{"name":"a_amd64.deb","browser_download_url":"https://e/a.deb"}]}
JSON
    assert_false github_select_asset "$TEST_TMP/prerelease.json" amd64 "" 0 "$TEST_TMP/meta4"
    assert_true github_select_asset "$TEST_TMP/prerelease.json" amd64 "" 1 "$TEST_TMP/meta5"
}

test_checksum_verification() {
    local payload="$TEST_TMP/payload.deb" sum
    printf 'deb-like payload' >"$payload"
    sum="$(sha256sum "$payload" | awk '{print $1}')"
    assert_true verify_sha256 "$payload" "$sum"
    assert_false verify_sha256 "$payload" 0000000000000000000000000000000000000000000000000000000000000000

    printf '%s  example_amd64.deb\n' "$sum" >"$TEST_TMP/SHA256SUMS"
    assert_true verify_sums_file "$payload" "$TEST_TMP/SHA256SUMS" example_amd64.deb
    assert_false verify_sums_file "$payload" "$TEST_TMP/SHA256SUMS" other.deb
}

test_verification_policy() {
    local payload="$TEST_TMP/policy.deb" sum
    printf 'x' >"$payload"
    sum="$(sha256sum "$payload" | awk '{print $1}')"
    DESK_CFG[CHECKSUM_POLICY]=auto
    assert_true verify_download "$payload" "$sum" "" payload.deb payload
    DESK_CFG[CHECKSUM_POLICY]=require
    assert_false verify_download "$payload" "" "" payload.deb payload
    assert_true verify_download "$payload" "$sum" "" payload.deb payload
}

run_tests "$0"

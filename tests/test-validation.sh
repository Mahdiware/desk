#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_port_bounds() {
    assert_true validate_port 6077
    assert_true validate_port 1024
    assert_true validate_port 65535
    assert_false validate_port 80
    assert_false validate_port 65536
    assert_false validate_port abc
    assert_true validate_port 06077
}

test_fps_and_bitrate() {
    assert_true validate_fps 8
    assert_true validate_fps 60
    assert_false validate_fps 7
    assert_false validate_fps 61
    assert_true validate_bitrate 4000
    assert_false validate_bitrate 99
    assert_false validate_bitrate 1000001
}

test_resolution_display_depth() {
    assert_true validate_resolution 1280x720
    assert_false validate_resolution 1280-720
    assert_true validate_display :1
    assert_true validate_display :10.0
    assert_false validate_display 1
    assert_true validate_color_depth 24
    assert_false validate_color_depth 20
}

test_identifiers_hashes_repos() {
    assert_true validate_identifier example-app_1
    assert_false validate_identifier 1bad
    assert_false validate_identifier 'bad;name'
    assert_true validate_sha256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
    assert_false validate_sha256 abc
    assert_true validate_repo Mahdiware/cloudshell-desktop
    assert_false validate_repo no-slash
}

test_presets_and_urls() {
    assert_true validate_preset low-bandwidth
    assert_true validate_preset balanced
    assert_false validate_preset ultra
    assert_true validate_url https://example.com/a.deb
    assert_false validate_url "https://example.com/\$(touch /tmp/x)"
    assert_true validate_encoding auto
    assert_false validate_encoding mystery
}

run_tests "$0"

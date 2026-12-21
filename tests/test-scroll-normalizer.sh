#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Real X11 test: wheel bursts are coalesced at the leading edge without
# delaying distinct gestures or changing pointer acceleration. Wheel events
# are injected with XTEST (the same mechanism x11vnc uses) and counted by an
# Xlib listener window.

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_scroll_delivery_and_opt_in_coalescing() {
    local missing=0 tool
    for tool in Xvfb python3; do
        command -v "$tool" >/dev/null 2>&1 || missing=1
    done
    python3 -c 'import Xlib' >/dev/null 2>&1 || missing=1
    if (( missing )); then
        printf '  SKIP: scroll test needs Xvfb and python3-xlib\n'
        return 0
    fi

    local display=":97" tmp="$TEST_TMP/scroll"
    if [[ -S /tmp/.X11-unix/X97 ]]; then
        printf '  SKIP: X display :97 is already in use\n'
        return 0
    fi
    mkdir -p "$tmp"

    cat >"$tmp/xtest_wheel.py" <<'PY'
import os
import sys
import time

from Xlib import X, display

d = display.Display()
n, button, delay_ms = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
for _ in range(n):
    d.xtest_fake_input(X.ButtonPress, button, X.CurrentTime, X.NONE, 0, 0)
    d.xtest_fake_input(X.ButtonRelease, button, X.CurrentTime, X.NONE, 0, 0)
    d.sync()
    if delay_ms:
        time.sleep(delay_ms / 1000.0)
time.sleep(0.5)
PY

    cat >"$tmp/x11_count.py" <<'PY'
import select
import sys
import time

from Xlib import X, display

duration = float(sys.argv[1])
d = display.Display()
root = d.screen().root
win = root.create_window(100, 100, 600, 400, 0, d.screen().root_depth,
                         X.InputOutput, d.screen().root_visual,
                         event_mask=X.ButtonPressMask | X.ButtonReleaseMask)
win.map()
d.sync()
count = 0
start = time.monotonic()
while time.monotonic() - start < duration:
    ready, _, _ = select.select([d.fileno()], [], [], 0.05)
    if not ready:
        continue
    ev = d.next_event()
    if getattr(ev, "detail", None) in (4, 5) and ev.type == X.ButtonPress:
        count += 1
print(count)
d.close()
PY

    cat >"$tmp/accel.py" <<'PY'
from Xlib import X, display

d = display.Display()
dev = next(x for x in d.xinput_query_device(0).devices if x.name == "Xvfb mouse")
watched = ("Device Accel Constant Deceleration", "Device Accel Adaptive Deceleration",
           "Device Accel Velocity Scaling", "Device Accel Profile",
           "Coordinate Transformation Matrix")
values = []
for atom in d.xinput_list_device_properties(dev.deviceid)._data["atoms"]:
    name = d.get_atom_name(atom)
    if name in watched:
        prop = d.xinput_get_device_property(dev.deviceid, atom, X.AnyPropertyType, 0, 64)
        values.append("%s=%s" % (name, list(prop._data["value"][1])))
print(";".join(sorted(values)))
PY

    Xvfb "$display" -screen 0 800x600x24 -nolisten tcp >"$tmp/xvfb.log" 2>&1 &
    local xvfb_pid=$!
    export TEST_SCROLL_PIDS="$xvfb_pid"
    desk_register_cleanup "_test_scroll_cleanup"

    local i=0
    while [[ ! -S /tmp/.X11-unix/X97 ]] && (( i < 40 )); do
        sleep 0.25; i=$(( i + 1 ))
    done
    if [[ ! -S /tmp/.X11-unix/X97 ]]; then
        printf '  SKIP: Xvfb did not start display %s\n' "$display"
        return 0
    fi

    _count_wheel() {
        local button="$1" delay="$2"
        DISPLAY="$display" python3 "$tmp/x11_count.py" 3 >"$tmp/count.log" 2>&1 &
        local listener=$!
        sleep 0.4
        DISPLAY="$display" python3 "$tmp/xtest_wheel.py" 3 "$button" "$delay" \
            >/dev/null 2>&1 || true
        wait "$listener" || true
        cat "$tmp/count.log"
    }

    local accel_before accel_after raw_up raw_down burst_before burst_after spaced_after down_after
    accel_before="$(DISPLAY="$display" python3 "$tmp/accel.py")"
    # Regression guard: with the helper disabled, every wheel event must reach
    # an X11 application in both directions (this is the safe default state).
    raw_up="$(_count_wheel 4 3)"
    raw_down="$(_count_wheel 5 3)"
    assert_eq "3" "$raw_up" "raw wheel-up events all reach X11 with helper disabled"
    assert_eq "3" "$raw_down" "raw wheel-down events all reach X11 with helper disabled"

    burst_before="$(_count_wheel 4 3)"

    # The helper is opt-in and experimental; direct XTEST injection below
    # exercises its internal coalescing. Delivery through the real x11vnc
    # path is measured separately (see docs/REMOTE-ACCESS.md).
    DISPLAY="$display" python3 "$DESK_ROOT/lib/wheel-normalizer.py" 20 \
        >"$tmp/normalizer.log" 2>&1 &
    local normalizer_pid=$!
    export TEST_SCROLL_PIDS="$xvfb_pid $normalizer_pid"
    sleep 0.5
    assert_contains "$(cat "$tmp/normalizer.log")" "leading edge"

    burst_after="$(_count_wheel 4 3)"
    spaced_after="$(_count_wheel 4 60)"
    down_after="$(_count_wheel 5 3)"
    accel_after="$(DISPLAY="$display" python3 "$tmp/accel.py")"

    assert_eq "3" "$burst_before" "raw XTEST burst generates three wheel events"
    assert_eq "1" "$burst_after" "same-button burst is coalesced to one event"
    assert_eq "3" "$spaced_after" "deliberately spaced scrolls are all replayed (no delay)"
    assert_eq "1" "$down_after" "button 5 burst is coalesced too"
    assert_eq "$accel_before" "$accel_after" "pointer acceleration and matrix unchanged"
}

_test_scroll_cleanup() {
    local pid
    for pid in ${TEST_SCROLL_PIDS:-}; do
        kill "$pid" 2>/dev/null || true
    done
    rm -rf -- "$TEST_TMP/scroll" 2>/dev/null || true
    return 0
}

run_tests "$0"

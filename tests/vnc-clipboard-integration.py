#!/usr/bin/env python3
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Reproducible X11/RFB clipboard integration test for a live Desk VNC session.
# Uses a simulated RFB client (not TigerVNC Viewer) to exercise real
# ClientCutText/ServerCutText exchange against real x11vnc + Xvfb.
#
# Usage: vnc-clipboard-integration.py DISPLAY PORT PASSWORD [main|restart]

import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rfb_clipboard_client import RFBClient  # noqa: E402

RESULTS = []


def check(name, ok, detail=""):
    RESULTS.append((name, ok, detail))
    print("%s: %s%s" % ("PASS" if ok else "FAIL", name,
                        (" (%s)" % detail) if detail else ""), flush=True)


def set_clip(text, selection="clipboard"):
    # xclip forks a daemon that keeps serving the selection. Detach its stdio
    # so it can never hold the caller's capture pipe open.
    subprocess.run(
        ["xclip", "-selection", selection],
        input=text.encode("utf-8"), check=True,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )


def get_clip(selection="clipboard"):
    return subprocess.check_output(
        ["xclip", "-o", "-selection", selection], stderr=subprocess.DEVNULL
    ).decode("utf-8", "replace")


def wait_for_clip(expected, timeout=3.0):
    deadline = time.time() + timeout
    actual = ""
    while time.time() < deadline:
        actual = get_clip()
        if actual == expected:
            break
        time.sleep(0.2)
    return actual


def run_main(display, port, password):
    os.environ["DISPLAY"] = display

    # Direction B on connect, and no stale PRIMARY sent to the client.
    set_clip("REMOTE-INITIAL-1")
    set_clip("STALE-PRIMARY-1", "primary")
    with RFBClient("127.0.0.1", port, password) as client:
        events = client.pump(4.0)
        check("remote_to_local_on_connect",
              "REMOTE-INITIAL-1" in events and "STALE-PRIMARY-1" not in events,
              "events=%r" % events)

        # Direction A: local -> remote through RFB ClientCutText.
        client.send_cut_text("LOCAL-COPY-1")
        actual = wait_for_clip("LOCAL-COPY-1")
        check("local_to_remote", actual == "LOCAL-COPY-1", "clipboard=%r" % actual)
        check("primary_not_overwritten", get_clip("primary") == "STALE-PRIMARY-1",
              "primary=%r" % get_clip("primary"))

        # Multiple consecutive remote copies: the latest content wins.
        set_clip("REMOTE-COPY-1")
        e1 = client.pump(2.5)
        set_clip("REMOTE-COPY-2")
        e2 = client.pump(2.5)
        latest = [e for e in (e1 + e2) if e]
        check("multiple_updates_latest",
              bool(latest) and latest[-1] == "REMOTE-COPY-2"
              and "REMOTE-COPY-1" not in e2,
              "e1=%r e2=%r" % (e1, e2))

        # PRIMARY changes must never replace the CLIPBOARD-driven VNC clipboard.
        set_clip("STALE-PRIMARY-2", "primary")
        e3 = client.pump(2.0)
        check("stale_primary_ignored", e3 == [] and get_clip() == "REMOTE-COPY-2",
              "events=%r clipboard=%r" % (e3, get_clip()))

        # Empty clipboard: x11vnc ignores empty cut text; nothing stale returns.
        set_clip("")
        e4 = client.pump(2.0)
        check("empty_clipboard_no_stale", e4 == [] and get_clip() == "",
              "events=%r clipboard=%r" % (e4, get_clip()))
        client.send_cut_text("")
        time.sleep(0.5)
        check("empty_client_cut_text_safe", get_clip() == "",
              "clipboard=%r" % get_clip())

    # Reconnect to the same session: current CLIPBOARD is announced at once.
    set_clip("RECONNECT-VALUE")
    with RFBClient("127.0.0.1", port, password) as client:
        events = client.pump(4.0)
        check("reconnect_announces_current",
              "RECONNECT-VALUE" in events, "events=%r" % events)
        client.send_cut_text("LOCAL-AFTER-RECONNECT")
        actual = wait_for_clip("LOCAL-AFTER-RECONNECT")
        check("local_to_remote_after_reconnect",
              actual == "LOCAL-AFTER-RECONNECT", "clipboard=%r" % actual)


def run_restart(display, port, password):
    os.environ["DISPLAY"] = display
    # A fresh session must not restore values from the previous session.
    set_clip("AFTER-RESTART-REMOTE")
    with RFBClient("127.0.0.1", port, password) as client:
        events = client.pump(4.0)
        check("restart_no_stale_restore",
              "AFTER-RESTART-REMOTE" in events
              and "LOCAL-AFTER-RECONNECT" not in events,
              "events=%r" % events)
        client.send_cut_text("AFTER-RESTART-LOCAL")
        actual = wait_for_clip("AFTER-RESTART-LOCAL")
        check("restart_local_to_remote",
              actual == "AFTER-RESTART-LOCAL", "clipboard=%r" % actual)
        set_clip("AFTER-RESTART-REMOTE-2")
        events = client.pump(2.5)
        check("restart_remote_to_local",
              "AFTER-RESTART-REMOTE-2" in events, "events=%r" % events)


def main():
    if len(sys.argv) != 5 or sys.argv[4] not in ("main", "restart"):
        sys.stderr.write(
            "usage: vnc-clipboard-integration.py DISPLAY PORT PASSWORD [main|restart]\n"
        )
        return 2
    display, port, password, phase = sys.argv[1:]
    print("SIMULATED RFB CLIENT (real Xvfb/x11vnc; not TigerVNC Viewer)", flush=True)
    if phase == "main":
        run_main(display, port, password)
    else:
        run_restart(display, port, password)
    failed = [name for name, ok, _ in RESULTS if not ok]
    print("integration: %d passed, %d failed"
          % (len(RESULTS) - len(failed), len(failed)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

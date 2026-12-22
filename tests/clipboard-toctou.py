#!/usr/bin/env python3
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Regression test: the clipboard announcer must never write a stale value to
# CUT_BUFFER0 when a new copy lands while it is reading CLIPBOARD.
#
# A slow CLIPBOARD owner holds OLD and answers after 0.8s. While the announcer
# waits for that reply, a second owner takes CLIPBOARD with NEW (this is what
# x11vnc does when a viewer sends ClientCutText). The announcer must detect the
# owner change and announce NEW - never OLD.
#
# Usage: clipboard-toctou.py DISPLAY   (needs a running Xvfb)

import importlib.util
import os
import select
import sys
import threading
import time

from Xlib import X, Xatom, display
from Xlib.protocol import event

HELPER = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "lib", "vnc-clipboard.py",
)


def load_helper():
    spec = importlib.util.spec_from_file_location("vnc_clipboard", HELPER)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class SelectionOwner:
    """Owns CLIPBOARD and answers requests with VALUE after DELAY seconds."""

    def __init__(self, xdisplay, value, delay=0.0):
        self.dpy = display.Display(xdisplay)
        self.value = value
        self.delay = delay
        self.clipboard = self.dpy.intern_atom("CLIPBOARD")
        self.utf8 = self.dpy.intern_atom("UTF8_STRING")
        self.targets = self.dpy.intern_atom("TARGETS")
        self.win = self.dpy.screen().root.create_window(
            0, 0, 1, 1, 0, X.CopyFromParent, X.InputOutput)
        self.stop = False

    def take(self):
        self.win.set_selection_owner(self.clipboard, X.CurrentTime)
        self.dpy.sync()

    def serve_until_stopped(self):
        while not self.stop:
            ready, _, _ = select.select([self.dpy], [], [], 0.05)
            if not ready:
                continue
            ev = self.dpy.next_event()
            if ev.type != X.SelectionRequest:
                continue
            time.sleep(self.delay)
            prop = ev.property if ev.property != X.NONE else ev.target
            requestor = self.dpy.create_resource_object("window", ev.requestor.id)
            if ev.target == self.targets:
                requestor.change_property(prop, Xatom.ATOM, 32,
                                          [self.targets, self.utf8, Xatom.STRING])
            else:
                requestor.change_property(prop, ev.target, 8, self.value)
            self.dpy.flush()
            self.dpy.send_event(
                ev.requestor,
                event.SelectionNotify(
                    time=ev.time, requestor=ev.requestor, selection=ev.selection,
                    target=ev.target, property=prop),
            )
            self.dpy.flush()


def main():
    if len(sys.argv) != 2:
        sys.stderr.write("usage: clipboard-toctou.py DISPLAY\n")
        return 2
    xdisplay = sys.argv[1]

    helper = load_helper()
    old_owner = SelectionOwner(xdisplay, b"SLOW-OLD-VALUE", delay=0.8)
    new_owner = SelectionOwner(xdisplay, b"NEW-VALUE")
    observer = display.Display(xdisplay)
    root = observer.screen().root
    cutbuffer = Xatom.CUT_BUFFER0

    # Record every CUT_BUFFER0 value written while the probe runs.
    root.change_attributes(event_mask=X.PropertyChangeMask)
    observer.sync()

    old_owner.take()
    old_thread = threading.Thread(target=old_owner.serve_until_stopped, daemon=True)
    old_thread.start()

    announcer = helper.ClipboardAnnouncer(xdisplay)
    announce_thread = threading.Thread(target=announcer.announce, daemon=True)
    announce_thread.start()

    time.sleep(0.4)
    new_owner.take()  # like x11vnc taking CLIPBOARD on ClientCutText

    written = []
    deadline = time.time() + 5
    new_thread = threading.Thread(target=new_owner.serve_until_stopped, daemon=True)
    new_thread.start()
    while announce_thread.is_alive() and time.time() < deadline:
        ready, _, _ = select.select([observer], [], [], 0.05)
        if not ready:
            continue
        ev = observer.next_event()
        if ev.type == X.PropertyNotify and ev.atom == cutbuffer:
            prop = root.get_full_property(cutbuffer, X.AnyPropertyType)
            if prop is not None:
                written.append(bytes(prop.value))
    announce_thread.join(timeout=2)

    old_owner.stop = new_owner.stop = True
    final = root.get_full_property(cutbuffer, X.AnyPropertyType)
    final = bytes(final.value) if final is not None else b""
    announcer.close()

    print("CUT_BUFFER0 writes observed: %r" % written)
    print("final CUT_BUFFER0: %r" % final)
    ok = b"SLOW-OLD-VALUE" not in written and b"SLOW-OLD-VALUE" not in final
    print("stale value never written: %s" % ok)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# vnc-clipboard.py - event-driven CLIPBOARD announcement for Desk's x11vnc.
#
# x11vnc 0.9.x suppresses the first ServerCutText for 15 seconds after a client
# connects, and only forwards subsequent X11 CLIPBOARD changes (not unchanged
# values on reconnect). It does, however, immediately forward changes to the
# X11 root window's CUT_BUFFER0 property as RFB ServerCutText.
#
# This helper watches the x11vnc log via Linux inotify (no polling loop, no
# network listener). Whenever a viewer connects, it reads the current X11
# CLIPBOARD selection and writes it to CUT_BUFFER0 so x11vnc announces the
# latest value right away, including after a reconnect. It never takes
# CLIPBOARD ownership and never modifies PRIMARY; x11vnc remains the single
# clipboard integration owner for the session.

import ctypes
import ctypes.util
import os
import re
import select
import signal
import sys
import time

from Xlib import X, Xatom, display

# Linux inotify(7) flags.
IN_MODIFY = 0x00000002
IN_CLOSE_WRITE = 0x00000008
IN_DELETE_SELF = 0x00000400
IN_MOVE_SELF = 0x00000800
IN_NONBLOCK = 0x00000800
WATCH_MASK = IN_MODIFY | IN_CLOSE_WRITE | IN_DELETE_SELF | IN_MOVE_SELF

# x11vnc logs client_set_net once per client after the RFB handshake is
# complete (the "incr accepted_client" line is logged before it, while the
# client is still initializing and cannot receive cut text yet).
CONNECT_RE = re.compile(r"client_set_net: ")
# x11vnc 0.9.x uses PROP_MAX (256 KiB) for cut text, so larger selections are
# truncated on the RFB side regardless of how much is read here.
MAX_CLIPBOARD_BYTES = 1 << 18
MIN_ANNOUNCE_INTERVAL = 0.25

_running = True


def _stop(_signum, _frame):
    global _running
    _running = False


def log(message):
    sys.stderr.write("desk-clipboard: %s\n" % message)
    sys.stderr.flush()


class ClipboardAnnouncer:
    def __init__(self, xdisplay):
        self.dpy = display.Display(xdisplay)
        self.clipboard_atom = self.dpy.intern_atom("CLIPBOARD")
        self.prop = self.dpy.intern_atom("DESK_CLIPBOARD_PROBE", only_if_exists=False)
        self.cutbuffer = Xatom.CUT_BUFFER0
        self.root = self.dpy.screen().root
        self.requestor = self.root.create_window(
            0, 0, 1, 1, 0, X.CopyFromParent, X.InputOutput
        )
        self.requestor.map()
        self.dpy.sync()
        self.last_announce = 0.0

    def owner_id(self):
        """Current CLIPBOARD owner window id (X.NONE when nobody owns it)."""
        owner = self.dpy.get_selection_owner(self.clipboard_atom)
        owner_id = getattr(owner, "id", owner)
        return X.NONE if owner_id is None else owner_id

    def read_clipboard(self):
        """Read the CLIPBOARD selection.

        Returns UTF-8 bytes, b'' when the selection is empty or the owner
        refuses, and None when the owner never answered (so callers can tell
        "empty" from "failed to read").
        """
        if self.owner_id() == X.NONE:
            return b""
        utf8 = self.dpy.intern_atom("UTF8_STRING", only_if_exists=True)
        targets = [utf8, Xatom.STRING] if utf8 != X.NONE else [Xatom.STRING]
        for target in targets:
            self.requestor.convert_selection(
                self.clipboard_atom, target, self.prop, X.CurrentTime
            )
            self.dpy.sync()
            deadline = time.time() + 1.0
            while time.time() < deadline:
                if not self.dpy.pending_events():
                    ready, _, _ = select.select(
                        [self.dpy], [], [], max(0.0, deadline - time.time())
                    )
                    if not ready:
                        break
                ev = self.dpy.next_event()
                if not (
                    ev.type == X.SelectionNotify
                    and ev.selection == self.clipboard_atom
                    and ev.target == target
                ):
                    continue
                if ev.property == X.NONE:
                    break  # refused this target; try the next one
                try:
                    reply = self.requestor.get_property(
                        self.prop, X.AnyPropertyType, 0,
                        (MAX_CLIPBOARD_BYTES + 3) // 4, True
                    )
                except Exception as exc:
                    log("could not read CLIPBOARD property: %s" % exc)
                    return None
                if reply is None or not reply.value:
                    return b""
                data = bytes(reply.value)[:MAX_CLIPBOARD_BYTES]
                if target == Xatom.STRING:
                    try:
                        data.decode("utf-8")
                    except UnicodeDecodeError:
                        data = data.decode("latin-1", "replace").encode("utf-8")
                return data
            else:
                return None  # owner never answered
        return b""

    def announce(self):
        if time.time() - self.last_announce < MIN_ANNOUNCE_INTERVAL:
            return
        try:
            # A copy can land while we are reading (for example the viewer's
            # own ClientCutText, which makes x11vnc take CLIPBOARD ownership).
            # Writing such a value to CUT_BUFFER0 would clobber the newer
            # clipboard in the viewer, so verify the owner after reading and
            # retry once with the fresh value.
            for _attempt in range(2):
                owner = self.owner_id()
                data = self.read_clipboard()
                if self.owner_id() != owner:
                    log("CLIPBOARD changed while reading; retrying")
                    continue
                if data is None:
                    log("CLIPBOARD owner did not answer; skipping announcement")
                    return
                if not data:
                    # An empty remote CLIPBOARD must not erase the viewer's
                    # local clipboard; x11vnc ignores empty cut text anyway.
                    log("CLIPBOARD is empty; skipping announcement")
                    return
                self.root.change_property(
                    self.cutbuffer, Xatom.STRING, 8, data, mode=X.PropModeReplace
                )
                self.dpy.sync()
                if self.owner_id() == owner:
                    self.last_announce = time.time()
                    log("announced current CLIPBOARD (%d bytes) via CUT_BUFFER0"
                        % len(data))
                    return
                log("CLIPBOARD changed while announcing; retrying")
            log("CLIPBOARD kept changing; leaving the viewer clipboard untouched")
        except Exception as exc:
            log("announcement failed: %s" % exc)

    def close(self):
        try:
            self.dpy.close()
        except Exception:
            pass


class LogWatcher:
    """Inotify-backed tail that tolerates log rotation and truncation."""

    def __init__(self, path):
        libc = ctypes.CDLL(ctypes.util.find_library("c") or "libc.so.6")
        self.libc = libc
        self.path = path
        self.fd = libc.inotify_init1(IN_NONBLOCK)
        if self.fd < 0:
            raise OSError("inotify_init1 failed")
        self.file = open(self.path, "rb")
        self.file.seek(0, os.SEEK_END)
        self.wd = self._add_watch()
        if self.wd < 0:
            raise OSError("inotify_add_watch failed for %s" % self.path)
        self.buf = b""

    def _add_watch(self):
        return self.libc.inotify_add_watch(
            self.fd, os.fsencode(self.path), WATCH_MASK
        )

    def _drain_events(self, timeout=0.2):
        """Consume queued inotify events; the log file itself is the source."""
        ready, _, _ = select.select([self.fd], [], [], timeout)
        if not ready:
            return False
        buf = ctypes.create_string_buffer(4096)
        try:
            self.libc.read(self.fd, buf, len(buf))
        except OSError:
            pass
        return True

    def _reopen(self):
        """Follow a replaced log file, or rewind a truncated one."""
        # Open first so a failure leaves the current handle usable.
        new_file = open(self.path, "rb")
        opened = os.fstat(new_file.fileno())
        same_inode = False
        try:
            old = os.fstat(self.file.fileno())
            same_inode = (old.st_dev, old.st_ino) == (opened.st_dev, opened.st_ino)
        except OSError:
            pass
        self.file.close()
        self.file = new_file
        self.buf = b""
        if same_inode:
            # Truncated in place: replay it from the beginning.
            return
        # Replaced file: skip existing content and watch the new inode.
        self.file.seek(0, os.SEEK_END)
        if self.wd >= 0:
            self.libc.inotify_rm_watch(self.fd, self.wd)
        self.wd = self._add_watch()

    def lines(self):
        """Yield complete log lines as they are appended."""
        while _running:
            self._drain_events()
            try:
                chunk = self.file.read()
            except OSError:
                chunk = b""
            if not chunk:
                # Reopen if the log was removed, replaced or truncated.
                try:
                    opened = os.fstat(self.file.fileno())
                except OSError:
                    opened = None
                try:
                    current = os.stat(self.path)
                except OSError:
                    current = None
                if opened is None or current is None \
                        or opened.st_size < self.file.tell() \
                        or (current.st_dev, current.st_ino) != (opened.st_dev, opened.st_ino):
                    try:
                        self._reopen()
                    except OSError:
                        time.sleep(0.2)
                continue
            self.buf += chunk
            parts = self.buf.split(b"\n")
            self.buf = parts.pop()
            for part in parts:
                yield part.decode("utf-8", "replace")

    def close(self):
        if self.file is not None:
            self.file.close()
        if self.wd >= 0:
            self.libc.inotify_rm_watch(self.fd, self.wd)
        if self.fd >= 0:
            os.close(self.fd)


def main():
    if len(sys.argv) != 3:
        sys.stderr.write("usage: vnc-clipboard.py LOG_FILE DISPLAY\n")
        return 2
    log_path, xdisplay = sys.argv[1:]

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    # x11vnc creates the log shortly after the session script starts it.
    deadline = time.time() + 15
    while not os.path.exists(log_path):
        if time.time() > deadline or not _running:
            log("x11vnc log not found: %s" % log_path)
            return 1
        time.sleep(0.1)

    try:
        announcer = ClipboardAnnouncer(xdisplay)
        watcher = LogWatcher(log_path)
    except Exception as exc:
        log("initialization failed: %s" % exc)
        return 1

    log("ready (watching %s on %s)" % (log_path, xdisplay))
    try:
        for line in watcher.lines():
            if CONNECT_RE.search(line) and _running:
                announcer.announce()
    finally:
        watcher.close()
        announcer.close()
        log("stopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())

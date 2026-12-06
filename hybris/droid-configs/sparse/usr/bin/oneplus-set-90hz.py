#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
OnePlus 7 Pro (guacamole) 90Hz display active config selector.

Talks to vendor.display.config@2.0::IDisplayConfig/default on /dev/hwbinder
via libgbinder (ctypes), walks the display config list and activates the
1440x3120@90Hz mode (smallest positive vsync_period) if it is not already
active.

Never crashes the boot: every failure is caught, logged and the script
exits 0.
"""

import ctypes
import os
import struct
import sys
import time

LIBGBINDER = "/usr/lib64/libgbinder.so.1"
HWBINDER_DEVICE = "/dev/hwbinder"
SERVICE_NAME = "vendor.display.config@2.0::IDisplayConfig/default"
IFACE_NAME = "vendor.display.config@2.0::IDisplayConfig"

# DisplayType::kPrimary is 1 (NOT 0!)
PRIMARY = 1

# vendor.display.config@2.0 opcodes
OP_DESTROY = 0xFFFF
OP_SET_ACTIVE_CONFIG = 5
OP_GET_ACTIVE_CONFIG = 4
OP_GET_DISPLAY_ATTRIBUTES = 6
OP_GET_CONFIG_COUNT = 3

# HIDL transaction codes (1-based method index)
TX_REGISTER_CLIENT = 1
TX_PERFORM = 2

TARGET_WIDTH = 1440
TARGET_HEIGHT = 3120
# 90Hz -> vsync_period ~ 11111111 ns; accept anything faster than ~87Hz
MAX_VSYNC_PERIOD_NS = 11500000

RETRY_TOTAL_S = 20
RETRY_SLEEP_S = 0.5

# GBinderWriter / GBinderReader structs easily fit in 128 bytes
SCRATCH_SIZE = 128


def log(msg):
    print("[90hz] %s" % msg)


def warn(msg):
    print("[90hz] WARNING: %s" % msg, file=sys.stderr)


class Gbinder(object):
    """Minimal ctypes wrapper around libgbinder (HIDL on /dev/hwbinder).

    Uses the request/reply C API (gbinder_client_new_request +
    gbinder_client_transact_sync_reply) verified against libgbinder 1.1.38.
    """

    def __init__(self, path=LIBGBINDER):
        self.lib = ctypes.CDLL(path)
        self._setup()

    def _setup(self):
        gb = self.lib

        # --- servicemanager ---
        gb.gbinder_servicemanager_new.restype = ctypes.c_void_p
        gb.gbinder_servicemanager_new.argtypes = [ctypes.c_char_p]

        gb.gbinder_servicemanager_get_service_sync.restype = ctypes.c_void_p
        gb.gbinder_servicemanager_get_service_sync.argtypes = [
            ctypes.c_void_p, ctypes.c_char_p, ctypes.POINTER(ctypes.c_int)
        ]

        # --- client ---
        gb.gbinder_client_new.restype = ctypes.c_void_p
        gb.gbinder_client_new.argtypes = [ctypes.c_void_p, ctypes.c_char_p]

        gb.gbinder_client_new_request.restype = ctypes.c_void_p
        gb.gbinder_client_new_request.argtypes = [ctypes.c_void_p]

        gb.gbinder_client_transact_sync_reply.restype = ctypes.c_void_p
        gb.gbinder_client_transact_sync_reply.argtypes = [
            ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_int)
        ]

        # --- local request ---
        gb.gbinder_local_request_append_hidl_string.argtypes = [
            ctypes.c_void_p, ctypes.c_char_p]
        gb.gbinder_local_request_append_local_object.argtypes = [
            ctypes.c_void_p, ctypes.c_void_p]
        gb.gbinder_local_request_init_writer.argtypes = [
            ctypes.c_void_p, ctypes.c_void_p]

        # --- writer ---
        gb.gbinder_writer_append_int64.argtypes = [
            ctypes.c_void_p, ctypes.c_int64]
        gb.gbinder_writer_append_int32.argtypes = [
            ctypes.c_void_p, ctypes.c_int32]
        gb.gbinder_writer_append_hidl_vec.argtypes = [
            ctypes.c_void_p, ctypes.c_void_p,
            ctypes.c_uint32, ctypes.c_uint32
        ]

        # --- remote reply / reader ---
        gb.gbinder_remote_reply_init_reader.argtypes = [
            ctypes.c_void_p, ctypes.c_void_p]
        gb.gbinder_reader_read_int32.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_int32)]
        gb.gbinder_reader_read_uint64.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint64)]
        gb.gbinder_reader_read_hidl_vec.restype = ctypes.c_void_p
        gb.gbinder_reader_read_hidl_vec.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_size_t),
            ctypes.POINTER(ctypes.c_size_t)
        ]

        # --- unref helpers (call sites guard with hasattr) ---
        for fn in ("gbinder_local_request_unref",
                   "gbinder_remote_reply_unref",
                   "gbinder_client_unref",
                   "gbinder_servicemanager_unref"):
            if hasattr(gb, fn):
                getattr(gb, fn).argtypes = [ctypes.c_void_p]

    def _transact_sync(self, client, code, req):
        """gbinder_client_transact_sync_reply() -> reply, or raise."""
        tx_status = ctypes.c_int(-1)
        rep = self.lib.gbinder_client_transact_sync_reply(
            client, code, req, ctypes.byref(tx_status))
        if not rep or tx_status.value != 0:
            raise RuntimeError(
                "gbinder transaction %d failed (status=%d)"
                % (code, tx_status.value))
        return rep

    def register_client(self, client):
        """IDisplayConfig.registerClient() -> (hidl_status, err, handle)."""
        gb = self.lib
        req = None
        rep = None
        try:
            req = gb.gbinder_client_new_request(client)
            if not req:
                raise RuntimeError("cannot allocate request")
            gb.gbinder_local_request_append_hidl_string(
                req, b"sfos-display-90hz")
            gb.gbinder_local_request_append_local_object(req, None)

            rep = self._transact_sync(client, TX_REGISTER_CLIENT, req)

            reader = ctypes.create_string_buffer(SCRATCH_SIZE)
            gb.gbinder_remote_reply_init_reader(rep, reader)
            hidl_status = ctypes.c_int32(-1)
            err = ctypes.c_int32(-1)
            handle = ctypes.c_uint64(0)
            gb.gbinder_reader_read_int32(reader, ctypes.byref(hidl_status))
            gb.gbinder_reader_read_int32(reader, ctypes.byref(err))
            gb.gbinder_reader_read_uint64(reader, ctypes.byref(handle))
            return hidl_status.value, err.value, handle.value
        finally:
            if rep and hasattr(gb, "gbinder_remote_reply_unref"):
                gb.gbinder_remote_reply_unref(rep)
            if req and hasattr(gb, "gbinder_local_request_unref"):
                gb.gbinder_local_request_unref(req)

    def perform(self, client, handle, opcode, payload=b""):
        """IDisplayConfig.perform() -> (err, reply_payload_bytes)."""
        gb = self.lib
        req = None
        rep = None
        try:
            req = gb.gbinder_client_new_request(client)
            if not req:
                raise RuntimeError("cannot allocate request")

            wr = ctypes.create_string_buffer(SCRATCH_SIZE)
            gb.gbinder_local_request_init_writer(req, wr)
            gb.gbinder_writer_append_int64(wr, handle)
            gb.gbinder_writer_append_int32(wr, opcode)
            buf = (ctypes.create_string_buffer(payload, len(payload))
                   if payload else None)
            gb.gbinder_writer_append_hidl_vec(wr, buf, len(payload), 1)
            # trailing empty handle vec (elemsize 16)
            gb.gbinder_writer_append_hidl_vec(wr, None, 0, 16)

            rep = self._transact_sync(client, TX_PERFORM, req)

            reader = ctypes.create_string_buffer(SCRATCH_SIZE)
            gb.gbinder_remote_reply_init_reader(rep, reader)
            hidl_status = ctypes.c_int32(-1)
            err = ctypes.c_int32(-1)
            gb.gbinder_reader_read_int32(reader, ctypes.byref(hidl_status))
            gb.gbinder_reader_read_int32(reader, ctypes.byref(err))
            if hidl_status.value != 0:
                raise RuntimeError(
                    "perform hidl status=%d" % hidl_status.value)
            cnt = ctypes.c_size_t(0)
            esz = ctypes.c_size_t(0)
            ptr = gb.gbinder_reader_read_hidl_vec(
                reader, ctypes.byref(cnt), ctypes.byref(esz))
            out = (ctypes.string_at(ptr, cnt.value)
                   if ptr and cnt.value else b"")
            return err.value, out
        finally:
            if rep and hasattr(gb, "gbinder_remote_reply_unref"):
                gb.gbinder_remote_reply_unref(rep)
            if req and hasattr(gb, "gbinder_local_request_unref"):
                gb.gbinder_local_request_unref(req)


def pick_target_config(attrs):
    """attrs: [(idx, vsync_period, width, height, xdpi, ydpi)] -> entry or None.

    Prefer 1440x3120 with vsync_period fast enough for ~90Hz; fall back to
    the smallest positive vsync_period at the maximum resolution.
    """
    candidates = [a for a in attrs
                  if a[2] == TARGET_WIDTH and a[3] == TARGET_HEIGHT
                  and 0 < a[1] <= MAX_VSYNC_PERIOD_NS]
    if candidates:
        return min(candidates, key=lambda a: a[1])
    usable = [a for a in attrs if a[1] > 0 and a[2] > 0 and a[3] > 0]
    if usable:
        best = max(usable, key=lambda a: (a[2] * a[3], a[1]))
        same_res = [a for a in usable
                    if a[2] == best[2] and a[3] == best[3]]
        if same_res:
            return min(same_res, key=lambda a: a[1])
    return None


def main():
    if not os.path.exists(HWBINDER_DEVICE):
        warn("%s not present - skipping" % HWBINDER_DEVICE)
        return 0

    gb = Gbinder()
    lib = gb.lib

    sm = None
    client = None
    try:
        sm = lib.gbinder_servicemanager_new(HWBINDER_DEVICE.encode())
        if not sm:
            warn("cannot create servicemanager for %s" % HWBINDER_DEVICE)
            return 0

        remote = None
        status = ctypes.c_int(-1)
        deadline = time.time() + RETRY_TOTAL_S
        while time.time() < deadline:
            status.value = -1
            remote = lib.gbinder_servicemanager_get_service_sync(
                sm, SERVICE_NAME.encode(), ctypes.byref(status))
            if remote:
                break
            time.sleep(RETRY_SLEEP_S)
        if not remote:
            warn("%s not available after %ds - skipping"
                 % (SERVICE_NAME, RETRY_TOTAL_S))
            return 0
        log("service %s acquired" % SERVICE_NAME)

        client = lib.gbinder_client_new(remote, IFACE_NAME.encode())
        if not client:
            warn("cannot create gbinder client")
            return 0

        handle = 0
        try:
            hidl_status, err, handle = gb.register_client(client)
            if err != 0:
                warn("registerClient failed: hidl_status=%d err=%d"
                     % (hidl_status, err))
                return 0
            log("registerClient ok (client_handle=%d)" % handle)

            err, out = gb.perform(
                client, handle, OP_GET_CONFIG_COUNT,
                struct.pack("<i", PRIMARY))
            if err != 0 or len(out) < 4:
                warn("kGetConfigCount failed (err=%d)" % err)
                return 0
            count = struct.unpack("<I", out[:4])[0]
            log("kGetConfigCount: %d configs" % count)

            attrs = []
            for idx in range(count):
                err, out = gb.perform(
                    client, handle, OP_GET_DISPLAY_ATTRIBUTES,
                    struct.pack("<Ii", idx, PRIMARY))
                if err != 0 or len(out) < 20:
                    warn("kGetDisplayAttributes(%d) failed (err=%d)"
                         % (idx, err))
                    continue
                vsync, width, height, xdpi, ydpi = struct.unpack(
                    "<IIIff", out[:20])
                attrs.append((idx, vsync, width, height, xdpi, ydpi))
                hz = (1.0e9 / vsync) if vsync else 0.0
                log("config[%d]: %ux%u@%.0fHz (vsync_period=%uns, xdpi=%.1f)"
                    % (idx, width, height, hz, vsync, xdpi))

            target = pick_target_config(attrs)
            if target is None:
                warn("no usable display config found - leaving active config as-is")
                return 0
            idx = target[0]
            log("target config[%d]: %ux%u vsync_period=%uns"
                % (idx, target[2], target[3], target[1]))

            err, out = gb.perform(
                client, handle, OP_GET_ACTIVE_CONFIG,
                struct.pack("<i", PRIMARY))
            if err != 0 or len(out) < 4:
                warn("kGetActiveConfig failed (err=%d)" % err)
                return 0
            active = struct.unpack("<i", out[:4])[0]

            if active == idx:
                log("config %d already active (1440x3120@90Hz)" % idx)
            else:
                err, _ = gb.perform(
                    client, handle, OP_SET_ACTIVE_CONFIG,
                    struct.pack("<iI", PRIMARY, idx))
                if err != 0:
                    warn("kSetActiveConfig(%d) failed (err=%d)" % (idx, err))
                err2, out2 = gb.perform(
                    client, handle, OP_GET_ACTIVE_CONFIG,
                    struct.pack("<i", PRIMARY))
                if err2 == 0 and len(out2) >= 4:
                    now = struct.unpack("<i", out2[:4])[0]
                else:
                    now = -1
                print("set 1440x3120@90Hz config %d -> active=%d" % (idx, now))
        except Exception as exc:
            warn("display config transaction failed: %s" % exc)
        finally:
            if handle:
                try:
                    gb.perform(client, handle, OP_DESTROY, b"")
                except Exception as exc:
                    warn("kDestroy failed: %s" % exc)
        return 0
    finally:
        if client and hasattr(lib, "gbinder_client_unref"):
            lib.gbinder_client_unref(client)
        if sm and hasattr(lib, "gbinder_servicemanager_unref"):
            lib.gbinder_servicemanager_unref(sm)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        warn("fatal: %s" % exc)
        sys.exit(0)

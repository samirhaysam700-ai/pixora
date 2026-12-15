#!/usr/bin/env python3
"""
Converts standard `bsdiff` output into WDP1 (Warda Delta Patch v1 — GZIP streams
compatible with Android's built-in GZIPInputStream with zero external dependencies)
AND performs a full bit-for-bit SHA-256 verification before returning success!
"""
import bz2
import gzip
import hashlib
import os
import struct
import subprocess
import sys
import tempfile


def read_offtin(buf: bytes, offset: int) -> int:
    y = buf[offset + 7] & 0x7F
    for i in range(6, -1, -1):
        y = (y << 8) | buf[offset + i]
    if buf[offset + 7] & 0x80:
        y = -y
    return y


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def verify_wdp1(old_path: str, patch_path: str, expected_sha256: str) -> None:
    with open(patch_path, "rb") as pf:
        header = pf.read(32)
        if len(header) != 32 or header[:4] != b"WDP1":
            raise ValueError("Invalid WDP1 magic/header")
        new_size, ctrl_gz_len, diff_gz_len, _ = struct.unpack(">QQQI", header[4:])
        ctrl_raw = gzip.decompress(pf.read(ctrl_gz_len))
        diff_raw = gzip.decompress(pf.read(diff_gz_len))
        extra_raw = gzip.decompress(pf.read())

    with open(old_path, "rb") as of:
        old_data = of.read()
    old_size = len(old_data)

    h = hashlib.sha256()
    old_pos = 0
    new_pos = 0
    c_pos = 0
    d_pos = 0
    e_pos = 0

    while new_pos < new_size:
        add_len = read_offtin(ctrl_raw, c_pos)
        extra_len = read_offtin(ctrl_raw, c_pos + 8)
        seek_off = read_offtin(ctrl_raw, c_pos + 16)
        c_pos += 24

        if add_len > 0:
            diff_slice = diff_raw[d_pos : d_pos + add_len]
            d_pos += add_len
            out_chunk = bytearray(diff_slice)
            for i in range(add_len):
                idx = old_pos + i
                if 0 <= idx < old_size:
                    out_chunk[i] = (old_data[idx] + out_chunk[i]) & 0xFF
            h.update(out_chunk)
            old_pos += add_len
            new_pos += add_len

        if extra_len > 0:
            extra_slice = extra_raw[e_pos : e_pos + extra_len]
            e_pos += extra_len
            h.update(extra_slice)
            new_pos += extra_len

        old_pos += seek_off

    actual = h.hexdigest()
    if actual != expected_sha256:
        raise RuntimeError(
            f"WDP1 self-verification FAILED! expected={expected_sha256}, actual={actual}"
        )


def make_wdp1(old_path: str, new_path: str, out_path: str) -> None:
    expected_sha = sha256_file(new_path)
    with tempfile.NamedTemporaryFile(suffix=".bsdiff", delete=False) as tf:
        tmp_bsdiff = tf.name
    try:
        subprocess.run(["bsdiff", old_path, new_path, tmp_bsdiff], check=True)
        with open(tmp_bsdiff, "rb") as bf:
            hdr = bf.read(32)
            if len(hdr) != 32 or hdr[:8] != b"BSDIFF40":
                raise ValueError("Invalid BSDIFF40 header from bsdiff")
            bz_ctrl_len = read_offtin(hdr, 8)
            bz_diff_len = read_offtin(hdr, 16)
            new_size = read_offtin(hdr, 24)
            ctrl_raw = bz2.decompress(bf.read(bz_ctrl_len))
            diff_raw = bz2.decompress(bf.read(bz_diff_len))
            extra_raw = bz2.decompress(bf.read())

        ctrl_gz = gzip.compress(ctrl_raw, compresslevel=9)
        diff_gz = gzip.compress(diff_raw, compresslevel=9)
        extra_gz = gzip.compress(extra_raw, compresslevel=9)

        with open(out_path, "wb") as out:
            out.write(b"WDP1")
            out.write(struct.pack(">QQQI", new_size, len(ctrl_gz), len(diff_gz), 0))
            out.write(ctrl_gz)
            out.write(diff_gz)
            out.write(extra_gz)

        verify_wdp1(old_path, out_path, expected_sha)
        old_mb = os.path.getsize(old_path) / (1024 * 1024)
        new_mb = os.path.getsize(new_path) / (1024 * 1024)
        patch_mb = os.path.getsize(out_path) / (1024 * 1024)
        print(
            f"WDP1 VERIFIED ✓: {old_mb:.1f}MB -> {new_mb:.1f}MB | patch={patch_mb:.2f}MB "
            f"({(1.0 - patch_mb / max(new_mb, 0.01)) * 100:.1f}% saved)"
        )
    finally:
        if os.path.exists(tmp_bsdiff):
            os.remove(tmp_bsdiff)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        print("Usage: make_wdp1_patch.py <old.apk> <new.apk> <out.wdp1>", file=sys.stderr)
        sys.exit(2)
    make_wdp1(sys.argv[1], sys.argv[2], sys.argv[3])

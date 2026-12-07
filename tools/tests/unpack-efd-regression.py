#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Offline regression tests for content/skills/v8unpack-cf/scripts/unpack_efd.py.

Synthetic .efd fixtures are built in memory according to the container format
(raw DEFLATE stream over a little-endian header, supply metadata, UTF-16LE file
catalog with Windows FILETIME, and sequential file payloads). No proprietary
1C distribution binaries are stored in the repository.

Run:
    python3 tools/tests/unpack-efd-regression.py
"""

from __future__ import annotations

import hashlib
import importlib.util
import io
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from datetime import datetime

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(REPO_ROOT, "content", "skills", "v8unpack-cf", "scripts", "unpack_efd.py")

FILE_TIME = 133000000000000000  # 2022-06-18 UTC


def pack_string(text: str) -> bytes:
    return struct.pack("<I", len(text)) + text.encode("utf-16-le")


def build_raw_container(
    files,
    header: int = 1,
    supply=(("ru", "Управление торговлей 11.5", "Фирма 1С", "doc\\readme.htm"),),
) -> bytes:
    container = struct.pack("<II", header, len(supply))
    for lang, name, provider, description in supply:
        container += b"\0" * 4
        container += pack_string(lang)
        container += pack_string(name)
        container += pack_string(provider)
        container += pack_string(description)
    container += struct.pack("<I", len(files))
    for name, data in files:
        container += b"\0" * 4
        container += pack_string(name)
        container += struct.pack("<Q", FILE_TIME)
        container += b"\0" * 4
        container += struct.pack("<I", len(data))
    for _, data in files:
        container += data
    return container


def deflate_raw(payload: bytes) -> bytes:
    comp = zlib.compressobj(9, zlib.DEFLATED, -15)
    return comp.compress(payload) + comp.flush()


def build_efd(files, header: int = 1, supply=(("ru", "Управление торговлей 11.5", "Фирма 1С", "doc\\readme.htm"),)) -> bytes:
    return deflate_raw(build_raw_container(files, header=header, supply=supply))


def load_module():
    spec = importlib.util.spec_from_file_location("unpack_efd", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class UnpackEfdRegressionTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="unpack-efd-test-")
        self.files = [
            ("1cv8.cf", b"CFHEADER" + b"\x01\x02\x03\x04" * 200),
            ("updates\\1cv8.cfu", b"CFUHEADER" + b"DATA" * 50),
            ("doc\\Описание.htm", "<html><body>Обновление 1С</body></html>".encode("utf-8")),
        ]
        self.efd = self.write("supply.efd", build_efd(self.files))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def write(self, name: str, data: bytes) -> str:
        path = os.path.join(self.tmp, name)
        with open(path, "wb") as handle:
            handle.write(data)
        return path

    def run_cli(self, *args: str):
        env = os.environ.copy()
        env["PYTHONUTF8"] = "1"
        return subprocess.run(
            [sys.executable, SCRIPT] + list(args),
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            env=env,
        )

    def test_list_prints_metadata_and_entries_without_extracting(self):
        res = self.run_cli("--list", self.efd)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Управление торговлей 11.5", res.stdout)
        self.assertIn("1cv8.cf", res.stdout)
        self.assertIn("updates\\1cv8.cfu", res.stdout)
        self.assertIn("doc\\Описание.htm", res.stdout)

    def test_extracts_cf_cfu_cyrillic_and_restores_mtime(self):
        out = os.path.join(self.tmp, "out")
        res = self.run_cli(self.efd, out)
        self.assertEqual(res.returncode, 0, res.stderr)
        with open(os.path.join(out, "1cv8.cf"), "rb") as f:
            self.assertEqual(f.read(), self.files[0][1])
        with open(os.path.join(out, "updates", "1cv8.cfu"), "rb") as f:
            self.assertEqual(f.read(), self.files[1][1])
        with open(os.path.join(out, "doc", "Описание.htm"), "rb") as f:
            self.assertEqual(f.read(), self.files[2][1])
        stamp = datetime.fromtimestamp(os.path.getmtime(os.path.join(out, "1cv8.cf")))
        self.assertEqual(stamp.year, 2022)

    def test_no_mtime_keeps_current_timestamp(self):
        out = os.path.join(self.tmp, "out_nomtime")
        res = self.run_cli("--no-mtime", self.efd, out)
        self.assertEqual(res.returncode, 0, res.stderr)
        stamp = datetime.fromtimestamp(os.path.getmtime(os.path.join(out, "1cv8.cf")))
        self.assertNotEqual(stamp.year, 2022)

    def test_custom_tmp_directory(self):
        custom_tmp = os.path.join(self.tmp, "scratch")
        os.makedirs(custom_tmp)
        out = os.path.join(self.tmp, "out_tmp")
        res = self.run_cli("--tmp", custom_tmp, self.efd, out)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertTrue(os.path.isfile(os.path.join(out, "1cv8.cf")))
        bad_res = self.run_cli("--tmp", os.path.join(self.tmp, "no_such_dir"), "--list", self.efd)
        self.assertEqual(bad_res.returncode, 1)

    def test_sha256_match_with_and_without_prefix_and_mismatch(self):
        with open(self.efd, "rb") as f:
            digest = hashlib.sha256(f.read()).hexdigest()
        self.assertEqual(self.run_cli("--sha256", digest, "--list", self.efd).returncode, 0)
        self.assertEqual(self.run_cli("--sha256", "sha256:" + digest.upper(), "--list", self.efd).returncode, 0)
        bad = self.run_cli("--sha256", "0" * 64, "--list", self.efd)
        self.assertEqual(bad.returncode, 2)

    def test_rejects_bad_header_garbage_and_missing_file(self):
        bad_hdr = self.write("h2.efd", build_efd(self.files, header=2))
        self.assertEqual(self.run_cli("--list", bad_hdr).returncode, 2)

        garbage = self.write("garbage.efd", b"\x00\x01\x02\x03not deflate")
        self.assertEqual(self.run_cli("--list", garbage).returncode, 2)

        missing = self.run_cli("--list", os.path.join(self.tmp, "missing.efd"))
        self.assertEqual(missing.returncode, 1)

    def test_rejects_zip_slip_and_unsafe_paths(self):
        unsafe_names = [
            "..\\..\\evil.txt",
            "sub/../../evil.txt",
            "C:\\Windows\\evil.txt",
            "/etc/passwd",
            "a\\b\\..\\c",
            "bad\x00name.cf",
            "",
        ]
        for idx, bad_name in enumerate(unsafe_names):
            path = self.write(f"unsafe_{idx}.efd", build_efd([(bad_name, b"x")]))
            res = self.run_cli("--list", path)
            self.assertEqual(res.returncode, 2, f"expected exit 2 for {bad_name!r}, got {res.returncode}")

    def test_rejects_truncated_catalog_without_traceback(self):
        # Truncate right inside FILETIME field (previously raised unhandled struct.error)
        raw = build_raw_container([("1cv8.cf", b"abc")], supply=())
        # header(4) + supply_count(4) + files_count(4) + reserved(4) + len(4) + 14 bytes name + 3 partial bytes of FILETIME
        truncated = raw[: 4 + 4 + 4 + 4 + 4 + 14 + 3]
        path = self.write("trunc_cat.efd", deflate_raw(truncated))
        res = self.run_cli("--list", path)
        self.assertEqual(res.returncode, 2, res.stderr)
        self.assertNotIn("Traceback", res.stderr)

    def test_rejects_truncated_body_and_truncated_deflate_stream(self):
        raw = build_raw_container([("1cv8.cf", b"A" * 200)], supply=())
        # Cut off the body bytes inside a valid deflate stream
        path_body = self.write("trunc_body.efd", deflate_raw(raw[:-50]))
        out = os.path.join(self.tmp, "out_trunc")
        res = self.run_cli(path_body, out)
        self.assertEqual(res.returncode, 2, res.stderr)

        # Cut off raw deflate stream before final block (no BFINAL EOF)
        comp = zlib.compressobj(9, zlib.DEFLATED, -15)
        partial_deflate = comp.compress(raw) + comp.flush(zlib.Z_SYNC_FLUSH)
        path_stream = self.write("trunc_stream.efd", partial_deflate)
        res_stream = self.run_cli("--list", path_stream)
        self.assertEqual(res_stream.returncode, 2, res_stream.stderr)

    def test_trailing_data_after_deflate_warns_but_succeeds(self):
        path = self.write("trailing.efd", build_efd(self.files) + b"EXTRA_TRAILER")
        res = self.run_cli("--list", path)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("лишние данные", res.stderr)

    def test_safety_limits_exit_3_and_deflate_bomb_cap(self):
        # Exceed MAX_SUPPLY_ENTRIES (64)
        over_supply = deflate_raw(struct.pack("<II", 1, 65))
        path = self.write("limit.efd", over_supply)
        res = self.run_cli("--list", path)
        self.assertEqual(res.returncode, 3, res.stderr)

        # Verify bounded decompression cap in decompress_to
        mod = load_module()
        bomb = self.write("bomb.efd", deflate_raw(b"\x00" * (256 * 1024)))
        with self.assertRaises(mod.LimitError):
            mod.decompress_to(bomb, io.BytesIO(), max_bytes=64 * 1024)

    def test_multi_chunk_deflate_loop_preserves_payload(self):
        mod = load_module()
        payload = build_raw_container([("1cv8.cf", b"A" * 25000 + b"B" * 25000)], supply=())
        path = self.write("multichunk.efd", deflate_raw(payload))
        orig_chunk = mod.CHUNK
        try:
            mod.CHUNK = 1024
            buf = io.BytesIO()
            trailing = mod.decompress_to(path, buf)
            self.assertFalse(trailing)
            self.assertEqual(buf.getvalue(), payload)
        finally:
            mod.CHUNK = orig_chunk


if __name__ == "__main__":
    unittest.main(verbosity=2)

#!/usr/bin/env python3
"""
verify-jetbrowser.py: Post-package verification gate for JetBrowser.tipa.
Validates:
  - JB_VERSION == Info.plist(CFBundleShortVersionString)
  - CFBundleIdentifier == com.lili.jetbrowser
  - MinimumOSVersion == 15.0 (in Info.plist and Mach-O LC_BUILD_VERSION/minos)
  - CFBundleURLTypes includes http, https, and jetbrowser default browser schemes
  - Mach-O ARM64 headers and LC_CODE_SIGNATURE SuperBlob for JetBrowser and jetbrowserctl
  - ldid -e embedded entitlements exact match with entitlements-app.plist and entitlements-helper.plist
"""

import argparse
import hashlib
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile


EXPECTED_MINOS_HEX = 0x000F0000  # 15.0.0


def parse_macho_arm64_and_verify(path: str, expected_minos: int = EXPECTED_MINOS_HEX) -> None:
    with open(path, "rb") as f:
        data = f.read()
    if len(data) < 32:
        raise RuntimeError(f"{path}: file too small ({len(data)} bytes)")
    magic, cputype, _, _, ncmds, _, _, _ = struct.unpack("<IIIIIIII", data[:32])
    if magic != 0xFEEDFACF or cputype != 0x0100000C:
        raise RuntimeError(f"{path}: expected 64-bit ARM64 Mach-O, got magic=0x{magic:x} cpu=0x{cputype:x}")

    off = 32
    has_sig = False
    found_minos = None

    for _ in range(ncmds):
        if off + 8 > len(data):
            break
        cmd, cmdsize = struct.unpack("<II", data[off : off + 8])
        if cmdsize < 8:
            break
        if cmd == 0x1D:  # LC_CODE_SIGNATURE
            _, _, cs_off, cs_sz = struct.unpack("<IIII", data[off : off + 16])
            if cs_off > 0 and cs_sz >= 12 and cs_off + cs_sz <= len(data):
                sb_magic = struct.unpack(">I", data[cs_off : cs_off + 4])[0]
                if sb_magic == 0xFADE0CC0:
                    has_sig = True
        elif cmd == 0x32:  # LC_BUILD_VERSION
            if off + 24 <= len(data):
                _, _, platform, minos, _ = struct.unpack("<IIIII", data[off : off + 20])
                if platform == 2:  # PLATFORM_IOS
                    found_minos = minos
        elif cmd == 0x24:  # LC_VERSION_MIN_IPHONEOS
            if off + 16 <= len(data):
                _, _, minos, _ = struct.unpack("<IIII", data[off : off + 16])
                found_minos = minos
        off += cmdsize

    if not has_sig:
        raise RuntimeError(f"{path}: missing valid LC_CODE_SIGNATURE SuperBlob")
    if found_minos is None:
        raise RuntimeError(f"{path}: missing LC_BUILD_VERSION / LC_VERSION_MIN_IPHONEOS load command")
    if found_minos != expected_minos:
        maj = (found_minos >> 16) & 0xFFFF
        minv = (found_minos >> 8) & 0xFF
        pat = found_minos & 0xFF
        raise RuntimeError(f"{path}: expected MinimumOSVersion 15.0.0, got {maj}.{minv}.{pat}")


def verify_entitlements(ldid_bin: str, bin_path: str, expected_plist_path: str) -> None:
    res = subprocess.run([ldid_bin, "-e", bin_path], capture_output=True, text=True, check=True)
    actual = plistlib.loads(res.stdout.encode("utf-8"))
    with open(expected_plist_path, "rb") as f:
        expected = plistlib.load(f)
    if actual != expected:
        raise RuntimeError(f"{bin_path}: embedded entitlements mismatch!\nactual={actual}\nexpected={expected}")
    if expected.get("application-identifier") == "com.lili.jetbrowser":
        if actual.get("com.apple.developer.web-browser") is not True:
            raise RuntimeError(f"{bin_path}: missing com.apple.developer.web-browser=true entitlement")
        iokit = set(actual.get("com.apple.security.iokit-user-client-class", []))
        required_iokit = {"AGXDeviceUserClient", "IOSurfaceRootUserClient"}
        missing = required_iokit - iokit
        if missing:
            raise RuntimeError(f"{bin_path}: missing required IOKit entitlements: {sorted(missing)}")


def extract_jb_version(app_src_dir: str) -> str:
    header_path = os.path.join(app_src_dir, "JetBrowserBridge.h")
    if os.path.isfile(header_path):
        with open(header_path, "r", encoding="utf-8") as f:
            src = f.read()
        m = re.search(r'#define\s+JB_VERSION\s+"([^"]+)"', src)
        if m:
            return m.group(1)
    return ""


def validate_info_plist(info: dict, expected_version: str) -> None:
    if info.get("CFBundleIdentifier") != "com.lili.jetbrowser":
        raise RuntimeError(f"Unexpected CFBundleIdentifier: {info.get('CFBundleIdentifier')}")
    if info.get("CFBundleExecutable") != "JetBrowser":
        raise RuntimeError(f"Unexpected CFBundleExecutable: {info.get('CFBundleExecutable')}")
    plist_ver = info.get("CFBundleShortVersionString", "")
    if not expected_version or plist_ver != expected_version:
        raise RuntimeError(f"Version mismatch: Info.plist ({plist_ver}) != JB_VERSION ({expected_version})")
    if info.get("MinimumOSVersion") != "15.0":
        raise RuntimeError(f"Expected MinimumOSVersion == 15.0, got {info.get('MinimumOSVersion')}")

    bg_modes = info.get("UIBackgroundModes", [])
    if isinstance(bg_modes, list) and "audio" in bg_modes:
        raise RuntimeError("UIBackgroundModes must NOT include 'audio' (zero-power standby requirement)")

    declared_schemes = set()
    for url_type in info.get("CFBundleURLTypes", []):
        if isinstance(url_type, dict):
            for s in url_type.get("CFBundleURLSchemes", []):
                if isinstance(s, str):
                    declared_schemes.add(s.lower())
    required_schemes = {"http", "https", "jetbrowser"}
    missing_schemes = required_schemes - declared_schemes
    if missing_schemes:
        raise RuntimeError(f"Info.plist CFBundleURLTypes missing required schemes: {sorted(missing_schemes)}")


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tipa", required=True)
    args = parser.parse_args()

    tipa_path = os.path.abspath(args.tipa)
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    src_dir = os.path.join(repo_root, "src")
    ldid_bin = shutil.which("ldid")
    if not ldid_bin:
        print("[FAIL] ldid not found in PATH", file=sys.stderr)
        return 2

    src_ver = extract_jb_version(os.path.join(src_dir, "app"))

    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(tipa_path, "r") as zf:
            zf.extractall(tmp)

        app_dir = os.path.join(tmp, "Payload", "JetBrowser.app")
        app_bin = os.path.join(app_dir, "JetBrowser")
        ctl_bin = os.path.join(app_dir, "jetbrowserctl")
        info_plist = os.path.join(app_dir, "Info.plist")

        for req in (app_bin, ctl_bin, info_plist):
            if not os.path.isfile(req):
                raise RuntimeError(f"Missing required file in tipa: {req}")

        with open(info_plist, "rb") as f:
            info = plistlib.load(f)
        validate_info_plist(info, src_ver)

        parse_macho_arm64_and_verify(app_bin)
        parse_macho_arm64_and_verify(ctl_bin)
        verify_entitlements(ldid_bin, app_bin, os.path.join(src_dir, "entitlements-app.plist"))
        verify_entitlements(ldid_bin, ctl_bin, os.path.join(src_dir, "entitlements-helper.plist"))

    digest = sha256_file(tipa_path)
    size_bytes = os.path.getsize(tipa_path)
    ver_file = tipa_path + ".verification"
    with open(ver_file, "w", encoding="utf-8") as vf:
        vf.write("STATUS: VERIFIED\n")
        vf.write(f"VERSION: {src_ver}\n")
        vf.write(f"BUNDLE_ID: {info.get('CFBundleIdentifier', '')}\n")
        vf.write(f"SIZE_BYTES: {size_bytes}\n")
        vf.write(f"SHA256: {digest}\n")

    print(f"[OK] JetBrowser.tipa v{src_ver} verified ({size_bytes} bytes, sha256={digest}): ARM64 Mach-O (iOS 15.0), LC_CODE_SIGNATURE, URL schemes, and entitlements match.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

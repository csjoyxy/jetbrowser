#!/usr/bin/env python3
"""
verify-jetbrowser.py: Strict post-package verification gate for JetBrowser.tipa.
Validates:
  1. Payload/JetBrowser.app/{JetBrowser, jetbrowserctl, Info.plist} presence
  2. JB_VERSION == Info.plist(CFBundleShortVersionString) and CFBundleIdentifier == com.lili.jetbrowser
  3. Info.plist MinimumOSVersion == 15.0 and http/https/jetbrowser Default Browser URL Schemes
  4. Mach-O 64-bit ARM64 headers, MinimumOSVersion == 15.0 load command, and LC_CODE_SIGNATURE SuperBlob
  5. Exact ldid -e entitlement parity with src/entitlements-app.plist & src/entitlements-helper.plist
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


EXPECTED_MINOS_PACKED = 0x000F0000  # 15.0.0


def check_macho_arm64_minos_signed(path: str) -> None:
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

        if cmd == 0x1D and off + 16 <= len(data):  # LC_CODE_SIGNATURE
            _, _, cs_off, cs_sz = struct.unpack("<IIII", data[off : off + 16])
            if cs_off > 0 and cs_sz >= 12 and cs_off + cs_sz <= len(data):
                sb_magic = struct.unpack(">I", data[cs_off : cs_off + 4])[0]
                if sb_magic == 0xFADE0CC0:
                    has_sig = True

        elif cmd == 0x32 and off + 24 <= len(data):  # LC_BUILD_VERSION
            _, _, platform, minos, _, _ = struct.unpack("<IIIIII", data[off : off + 24])
            if platform != 2:  # PLATFORM_IOS == 2
                raise RuntimeError(f"{path}: expected PLATFORM_IOS(2), got platform={platform}")
            found_minos = minos

        elif cmd == 0x25 and off + 16 <= len(data):  # LC_VERSION_MIN_IPHONEOS
            _, _, version, _ = struct.unpack("<IIII", data[off : off + 16])
            found_minos = version

        off += cmdsize

    if found_minos != EXPECTED_MINOS_PACKED:
        raise RuntimeError(
            f"{path}: expected Mach-O minos 15.0.0 (0x{EXPECTED_MINOS_PACKED:08x}), "
            f"got {('None' if found_minos is None else hex(found_minos))}"
        )
    if not has_sig:
        raise RuntimeError(f"{path}: missing valid LC_CODE_SIGNATURE SuperBlob")


def verify_entitlements(ldid_bin: str, bin_path: str, expected_plist_path: str) -> None:
    res = subprocess.run([ldid_bin, "-e", bin_path], capture_output=True, text=True, check=True)
    actual = plistlib.loads(res.stdout.encode("utf-8"))
    with open(expected_plist_path, "rb") as f:
        expected = plistlib.load(f)
    if actual != expected:
        raise RuntimeError(f"{bin_path}: embedded entitlements mismatch!\nactual={actual}\nexpected={expected}")

    if expected.get("application-identifier") == "com.lili.jetbrowser":
        if actual.get("com.apple.developer.web-browser") is not True:
            raise RuntimeError(f"{bin_path}: missing com.apple.developer.web-browser entitlement")
        if actual.get("com.apple.private.security.storage.Safari") is not True:
            raise RuntimeError(f"{bin_path}: missing com.apple.private.security.storage.Safari DataVault entitlement")
        iokit = set(actual.get("com.apple.security.iokit-user-client-class", []))
        required_iokit = {"AGXDeviceUserClient", "IOSurfaceRootUserClient"}
        missing = required_iokit - iokit
        if missing:
            raise RuntimeError(f"{bin_path}: missing required IOKit entitlements: {sorted(missing)}")
        default_handlers = set(actual.get("com.apple.private.launchservices.changedefaulthandlers", []))
        if not {"http", "https"}.issubset(default_handlers):
            raise RuntimeError(
                f"{bin_path}: missing http/https in com.apple.private.launchservices.changedefaulthandlers"
            )


def extract_jb_version(app_src_dir: str) -> str:
    header_path = os.path.join(app_src_dir, "JetBrowserBridge.h")
    if os.path.isfile(header_path):
        with open(header_path, "r", encoding="utf-8") as f:
            src = f.read()
        m = re.search(r'#define\s+JB_VERSION\s+"([^"]+)"', src)
        if m:
            return m.group(1)
    return ""


def verify_default_browser_schemes(info: dict) -> None:
    url_types = info.get("CFBundleURLTypes")
    if not isinstance(url_types, list) or not url_types:
        raise RuntimeError("Info.plist missing CFBundleURLTypes array")
    declared_schemes = set()
    for entry in url_types:
        if isinstance(entry, dict):
            schemes = entry.get("CFBundleURLSchemes", [])
            if isinstance(schemes, list):
                for s in schemes:
                    if isinstance(s, str):
                        declared_schemes.add(s.lower())
    required_schemes = {"http", "https", "jetbrowser"}
    missing = required_schemes - declared_schemes
    if missing:
        raise RuntimeError(f"Info.plist missing required Default Browser URL schemes: {sorted(missing)}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tipa", required=True)
    args = parser.parse_args()

    tipa_path = os.path.abspath(args.tipa)
    if not os.path.isfile(tipa_path):
        raise RuntimeError(f"TIPA file not found: {tipa_path}")

    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    src_dir = os.path.join(repo_root, "src")
    ldid_bin = shutil.which("ldid")
    if not ldid_bin:
        print("[FAIL] ldid not found in PATH", file=sys.stderr)
        return 2

    src_ver = extract_jb_version(os.path.join(src_dir, "app"))

    with open(tipa_path, "rb") as tf:
        tipa_bytes = tf.read()
    tipa_size = len(tipa_bytes)
    tipa_sha256 = hashlib.sha256(tipa_bytes).hexdigest()

    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(tipa_path, "r") as zf:
            zf.extractall(tmp)

        app_dir = os.path.join(tmp, "Payload", "JetBrowser.app")
        app_bin = os.path.join(app_dir, "JetBrowser")
        ctl_bin = os.path.join(app_dir, "jetbrowserctl")
        info_plist = os.path.join(app_dir, "Info.plist")
        settings_root = os.path.join(app_dir, "Settings.bundle", "Root.plist")

        for req in (app_bin, ctl_bin, info_plist, settings_root):
            if not os.path.isfile(req):
                raise RuntimeError(f"Missing required file in tipa: {req}")

        with open(info_plist, "rb") as f:
            info = plistlib.load(f)

        if info.get("CFBundleIdentifier") != "com.lili.jetbrowser":
            raise RuntimeError(f"Unexpected CFBundleIdentifier: {info.get('CFBundleIdentifier')}")
        if info.get("MinimumOSVersion") != "15.0":
            raise RuntimeError(f"Expected MinimumOSVersion == 15.0, got {info.get('MinimumOSVersion')}")

        plist_ver = info.get("CFBundleShortVersionString", "")
        if not src_ver or plist_ver != src_ver:
            raise RuntimeError(f"Version mismatch: Info.plist ({plist_ver}) != JB_VERSION ({src_ver})")

        verify_default_browser_schemes(info)
        check_macho_arm64_minos_signed(app_bin)
        check_macho_arm64_minos_signed(ctl_bin)
        verify_entitlements(ldid_bin, app_bin, os.path.join(src_dir, "entitlements-app.plist"))
        verify_entitlements(ldid_bin, ctl_bin, os.path.join(src_dir, "entitlements-helper.plist"))

    ver_file = tipa_path + ".verification"
    with open(ver_file, "w", encoding="utf-8") as vf:
        vf.write("STATUS: VERIFIED\n")
        vf.write(f"VERSION: {plist_ver}\n")
        vf.write(f"BUNDLE_ID: {info.get('CFBundleIdentifier', '')}\n")
        vf.write(f"MIN_IOS: {info.get('MinimumOSVersion', '')}\n")
        vf.write(f"SIZE_BYTES: {tipa_size}\n")
        vf.write(f"SHA256: {tipa_sha256}\n")

    print(
        f"[OK] JetBrowser.tipa v{plist_ver} verified: ARM64 Mach-O, minos=15.0, "
        f"Default Browser schemes, LC_CODE_SIGNATURE, and entitlements match "
        f"(size={tipa_size} bytes, sha256={tipa_sha256})."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

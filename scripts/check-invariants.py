#!/usr/bin/env python3
"""Static CI invariant gate for JetBrowser historical bug & constraint regression prevention."""

import pathlib
import plistlib
import re
import sys
from typing import Optional

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "src" / "app"
WORKFLOW_PATH = ROOT / ".github" / "workflows" / "build-jetbrowser.yml"


def fail(msg: str) -> None:
    print(f"INVARIANT_FAIL: {msg}", file=sys.stderr)
    sys.exit(1)


def strip_swift_line_comment(line: str) -> str:
    # Strip trailing // comment while keeping string contents untouched when simple
    in_str = False
    escaped = False
    i = 0
    while i < len(line):
        ch = line[i]
        if escaped:
            escaped = False
        elif ch == "\\" and in_str:
            escaped = True
        elif ch == '"':
            in_str = not in_str
        elif not in_str and line[i : i + 2] == "//":
            return line[:i]
        i += 1
    return line


def parse_byte_expr(expr: str) -> Optional[int]:
    cleaned = expr.strip()
    while cleaned.startswith("(") and cleaned.endswith(")"):
        cleaned = cleaned[1:-1].strip()
    if not cleaned:
        return None
    parts = [p.strip() for p in cleaned.split("*")]
    total = 1
    for part in parts:
        token = re.sub(r"(?:ULL|UL|U)$", "", part, flags=re.IGNORECASE).replace("_", "")
        if not token.isdigit():
            return None
        total *= int(token)
    return total


def extract_swift_log_cap(logger_text: str) -> int:
    for line in logger_text.splitlines():
        code = strip_swift_line_comment(line)
        m = re.search(r"\bmaxFileBytes\b[^=]*=\s*([0-9_]+(?:\s*\*\s*[0-9_]+)*)", code)
        if m:
            val = parse_byte_expr(m.group(1))
            if val is not None:
                return val
    fail("Logger.swift maxFileBytes assignment missing or unparseable")
    return 0


def extract_c_guard_log_cap(ctl_text: str) -> int:
    m_fn = re.search(
        r"static\s+void\s+append_guard_log_line\s*\([^)]*\)\s*\{(.*?)\n\}",
        ctl_text,
        re.S,
    )
    if not m_fn:
        fail("append_guard_log_line function not found in src/jetbrowserctl.c")
    fn_body = m_fn.group(1)
    m_cap = re.search(
        r"st\.st_size\s*<\s*(?:\(([^)]+)\)|([0-9_]+(?:\s*\*\s*[0-9_]+)*(?:ULL|UL|U)?))",
        fn_body,
        re.IGNORECASE,
    )
    if not m_cap:
        fail("st.st_size < (...) log cap check missing in jetbrowserctl.c append_guard_log_line")
    raw_expr = m_cap.group(1) if m_cap.group(1) is not None else m_cap.group(2)
    val = parse_byte_expr(raw_expr)
    if val is None:
        fail(f"Unparseable log cap expression in jetbrowserctl.c append_guard_log_line: {raw_expr!r}")
    return val


def main() -> None:
    swift_files = sorted(APP_DIR.glob("*.swift"))
    if not swift_files:
        fail("No .swift files found under src/app")

    # 1. Anti-zoom-engine regression: BrowserViewController*.swift must NEVER assign .pageZoom directly
    for p in sorted(APP_DIR.glob("BrowserViewController*.swift")):
        for idx, line in enumerate(p.read_text(encoding="utf-8").splitlines(), 1):
            code = strip_swift_line_comment(line)
            if re.search(r"\.pageZoom\s*=", code):
                fail(f"{p.name}:{idx}: direct .pageZoom assignment forbidden; must use JBWebViewSetViewScale")

    # 2. Anti-bg-reload battery drain regression: webViewWebContentProcessDidTerminate must check applicationState
    wk_file = APP_DIR / "BrowserViewController+WebKitDelegates.swift"
    wk_text = wk_file.read_text(encoding="utf-8")
    m_term = re.search(
        r"func\s+webViewWebContentProcessDidTerminate\s*\([^\)]*\)\s*\{(.*?)\n\s{4}\}",
        wk_text,
        re.S,
    )
    if not m_term:
        fail("webViewWebContentProcessDidTerminate not found in BrowserViewController+WebKitDelegates.swift")
    term_body = m_term.group(1)
    if "applicationState" not in term_body or ".active" not in term_body:
        fail("webViewWebContentProcessDidTerminate missing foreground UIApplication.shared.applicationState == .active check")

    # 3. Anti-tab-menu-title-overflow regression: TabSwitcherSheet UIMenu must truncate tab title
    ts_file = APP_DIR / "TabSwitcherSheet.swift"
    ts_text = ts_file.read_text(encoding="utf-8")
    if re.search(r"UIMenu\s*\(\s*title:\s*tab\.title\b", ts_text):
        fail("TabSwitcherSheet.swift passes raw tab.title directly into UIMenu(title:)")
    if ".prefix(24)" not in ts_text or "compactMenuTitle" not in ts_text:
        fail("TabSwitcherSheet.swift missing compactMenuTitle 24-char truncation guard")

    # 4 & 5. Anti-iOS16+ SwiftUI API crash + anti-innerHTML JS injection + C/ObjC /* block comment ban
    forbidden_swiftui = ["NavigationStack", "scrollContentBackground", "ShareLink", ".presentationDetents", ".toolbarBackground"]
    for p in swift_files:
        txt = p.read_text(encoding="utf-8")
        for idx, line in enumerate(txt.splitlines(), 1):
            code = strip_swift_line_comment(line)
            for api in forbidden_swiftui:
                if api in code:
                    fail(f"{p.name}:{idx}: iOS 16+ exclusive SwiftUI API '{api}' is forbidden (deployment target is iOS 15.0)")
            if "innerHTML" in code:
                fail(f"{p.name}:{idx}: 'innerHTML' in non-comment code is forbidden")

    c_objc_files = [
        ROOT / "src" / "jetbrowserctl.c",
        APP_DIR / "JetBrowserBridge.h",
        APP_DIR / "JetBrowserBridge.m",
    ]
    for p in c_objc_files:
        txt = p.read_text(encoding="utf-8")
        if "/*" in txt or "*/" in txt:
            fail(f"{p.relative_to(ROOT)}: C/ObjC block comment '/* ... */' is forbidden; use '//' line comments")

    # 6. Version sync (JB_VERSION == CFBundleShortVersionString) & Lite Mode cleanup gate
    bridge_h = (APP_DIR / "JetBrowserBridge.h").read_text(encoding="utf-8")
    m_ver = re.search(r'#define\s+JB_VERSION\s+"([^"]+)"', bridge_h)
    if not m_ver:
        fail("JB_VERSION macro missing in src/app/JetBrowserBridge.h")
    jb_ver = m_ver.group(1)

    plist = plistlib.loads((APP_DIR / "Info.plist").read_bytes())
    short_ver = plist.get("CFBundleShortVersionString")
    if jb_ver != short_ver:
        fail(f"Version mismatch: JB_VERSION={jb_ver!r} != CFBundleShortVersionString={short_ver!r}")

    swift_log_cap = extract_swift_log_cap((APP_DIR / "Logger.swift").read_text(encoding="utf-8"))
    c_log_cap = extract_c_guard_log_cap((ROOT / "src" / "jetbrowserctl.c").read_text(encoding="utf-8"))
    if swift_log_cap != c_log_cap:
        fail(
            f"Log size cap mismatch: Logger.swift maxFileBytes={swift_log_cap} != jetbrowserctl.c append_guard_log_line={c_log_cap}"
        )
    if swift_log_cap < 256 * 1024:
        fail(f"Log size cap too small: {swift_log_cap} < {256 * 1024}")

    for p in swift_files:
        txt = p.read_text(encoding="utf-8")
        for forbidden_tok in ("liteModeEnabled", "jb-lite-mode-style", "SiteLiteModeEngine"):
            if forbidden_tok in txt:
                fail(f"{p.name}: residual Lite Mode symbol/token '{forbidden_tok}' found")

    # 7. Ensure all src/app/*.swift files are compiled in workflow swiftc invocation
    wf_text = WORKFLOW_PATH.read_text(encoding="utf-8")
    for p in swift_files:
        rel = f"app/{p.name}"
        if rel not in wf_text:
            fail(f"{rel} is missing from .github/workflows/build-jetbrowser.yml swiftc file list")

    # 8. Anti-dual-JS-world & anti-full-DOM-monkeypatch regression in WebCompatEngine
    wc_text = (APP_DIR / "WebCompatEngine.swift").read_text(encoding="utf-8")
    if re.search(r"in:\s*\.defaultClient\b", wc_text):
        fail("WebCompatEngine.swift must not inject scripts into .defaultClient world (causes dual JSC DOMWrapperWorld heat/RAM)")
    for forbidden_hook in ("Element.prototype.attachShadow", "Node.prototype.appendChild"):
        if forbidden_hook in wc_text:
            fail(f"WebCompatEngine.swift must not monkey-patch '{forbidden_hook}' (causes SPA scroll jank/heat)")

    print(
        f"INVARIANTS_OK: {len(swift_files)} Swift files, version={jb_ver} (build {plist.get('CFBundleVersion')}), logCap={swift_log_cap}B, all 8 CI gates passed"
    )


if __name__ == "__main__":
    main()

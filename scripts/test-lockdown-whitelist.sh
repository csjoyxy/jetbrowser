#!/usr/bin/env bash
# Regression test for JBLockdownPolicy.isHostWhitelisted (src/app/Models.swift).
#
# Models.swift imports UIKit, so it cannot be compiled standalone on a host toolchain.
# Instead, extract the real function source verbatim and run it against a set of cases.
# Guards the v0.1.4-rc.1 / rc.2 launch crash: 2-label hosts produced `1...0` and trapped.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS="$ROOT/src/app/Models.swift"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FUNC="$(awk '
  /static func isHostWhitelisted\(/ { grab = 1 }
  grab {
    print
    n = gsub(/\{/, "{"); m = gsub(/\}/, "}")
    depth += n - m
    if (started && depth == 0) exit
    if (n > 0) started = 1
  }
' "$MODELS")"

if [ -z "$FUNC" ]; then
  echo "FAIL: could not extract isHostWhitelisted from $MODELS" >&2
  exit 1
fi

cat > "$WORK/main.swift" <<EOF
import Foundation

enum JBLockdownPolicy {
$FUNC
}

var failures = 0
func check(_ host: String, _ list: Set<String>, _ expected: Bool, line: UInt = #line) {
    let got = JBLockdownPolicy.isHostWhitelisted(host, in: list)
    if got != expected {
        failures += 1
        print("FAIL line \(line): isHostWhitelisted(\"\(host)\", \(list.sorted())) = \(got), expected \(expected)")
    }
}

let wl: Set<String> = ["google.com", "example.org", "a.b.c.io"]

// 2-label hosts (crashed before the fix)
check("github.com", wl, false)
check("google.com", wl, true)
check("GOOGLE.com ", wl, true)
check("google.com", ["www.google.com"], true)
// 1-label / empty
check("localhost", wl, false)
check("", wl, false)
check("   ", wl, false)
// empty whitelist
check("github.com", [], false)
// 3+ labels: parent-domain walk unchanged
check("antigravity.google.com", wl, true)
check("x.y.google.com", wl, true)
check("news.ycombinator.com", wl, false)
check("d.a.b.c.io", wl, true)
check("b.c.io", wl, false)          // parent of a whitelisted entry is NOT whitelisted
check("notgoogle.com", wl, false)   // no substring matching
// never match a bare TLD even if present in the list
check("foo.com", ["com"], false)

if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
print("OK: isHostWhitelisted regression tests passed")
EOF

if command -v swiftc >/dev/null 2>&1; then
  swiftc -O "$WORK/main.swift" -o "$WORK/t" && "$WORK/t"
elif command -v docker >/dev/null 2>&1; then
  docker run --rm -v "$WORK:/w" -w /w swift:5.10-jammy bash -c 'swiftc -O main.swift -o t && ./t'
else
  echo "FAIL: neither swiftc nor docker available" >&2
  exit 1
fi

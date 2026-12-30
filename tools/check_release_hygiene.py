"""Offline release-hygiene verifier (Stage 4).

Checks that tracked source trees contain no secrets, no telemetry/ad SDKs,
no stray unwrap()/expect() in production Rust, and required C-FFI exports.
"""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]

FORBIDDEN_FILENAMES = (".env", ".p12", ".jks", ".keystore", ".mobileprovision")
SECRET_PATTERNS = (
    re.compile(r"BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY"),
    re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
    re.compile(r"\bghp_[A-Za-z0-9]{36}\b"),
)
TELEMETRY_PATTERNS = (
    re.compile(r"\bfirebase_analytics\b", re.IGNORECASE),
    re.compile(r"\bgoogle_mobile_ads\b", re.IGNORECASE),
    re.compile(r"\bcrashlytics\b", re.IGNORECASE),
    re.compile(r"\bappsflyer\b", re.IGNORECASE),
)
UNWRAP_PATTERN = re.compile(r"\.(?:unwrap|expect)\(")
REQUIRED_HEADER_SYMBOLS = (
    "zonan_core_abi_version",
    "zonan_core_create",
    "zonan_core_destroy",
    "zonan_core_call_json",
    "zonan_core_string_free",
)


def main() -> int:
    errors: list[str] = []

    # 1. Required C header symbols
    header = ROOT / "core-rs/include/zonan_core.h"
    if not header.is_file():
        errors.append("Missing core-rs/include/zonan_core.h")
    else:
        htext = header.read_text(encoding="utf-8")
        for sym in REQUIRED_HEADER_SYMBOLS:
            if sym not in htext:
                errors.append(f"Missing C ABI symbol in header: {sym}")

    # 2. Scan production Rust source files
    for rs in (ROOT / "core-rs/crates").glob("*/src/*.rs"):
        text = rs.read_text(encoding="utf-8")
        # Ignore #[cfg(test)] tail for unwrap/expect check.
        prod = text.split("#[cfg(test)]", 1)[0]
        if UNWRAP_PATTERN.search(prod):
            errors.append(f"Forbidden unwrap()/expect() in {rs.relative_to(ROOT)}")
        for pat in SECRET_PATTERNS:
            if pat.search(text):
                errors.append(f"Possible secret in {rs.relative_to(ROOT)}")

    # 3. Check pubspec.yaml for telemetry / ad SDKs
    pubspec = (ROOT / "app/pubspec.yaml").read_text(encoding="utf-8")
    for pat in TELEMETRY_PATTERNS:
        if pat.search(pubspec):
            errors.append(f"Forbidden telemetry/ad dependency matching {pat.pattern}")

    # 4. Check Dart sources for secrets
    for dart in (ROOT / "app/lib").rglob("*.dart"):
        text = dart.read_text(encoding="utf-8")
        for pat in SECRET_PATTERNS:
            if pat.search(text):
                errors.append(f"Possible secret in {dart.relative_to(ROOT)}")

    # 5. Check no credential files sit inside repo root/app/core-rs
    for base in (ROOT, ROOT / "app", ROOT / "core-rs"):
        for item in base.iterdir():
            if item.is_file() and any(item.name.endswith(s) for s in FORBIDDEN_FILENAMES):
                errors.append(f"Forbidden credential file present: {item.relative_to(ROOT)}")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print("OK release hygiene checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

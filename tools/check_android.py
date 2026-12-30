"""Inspect final split APKs and the separately linked Rust Android artifacts."""

import argparse
import os
from pathlib import Path
import re
import struct
import subprocess
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
ABIS = {
    # Rust target, EI_CLASS, e_machine
    "armeabi-v7a": ("armv7-linux-androideabi", 1, 40),
    "arm64-v8a": ("aarch64-linux-android", 2, 183),
}
LIBS = {"libflutter.so", "libapp.so", "libmpv.so", "libmediakitandroidhelper.so", "libcore_api.so"}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def check_elf(file, abi):
    """Check little-endian ELF headers and arm64 load alignment without executing code."""
    _, elf_class, machine = ABIS[abi]
    header = file.read(64)
    require(header[:6] == b"\x7fELF" + bytes([elf_class, 1]), f"Invalid ELF for {abi}")
    require(int.from_bytes(header[18:20], "little") == machine, f"Wrong machine for {abi}")
    if elf_class == 2:
        offset = struct.unpack_from("<Q", header, 32)[0]
        stride, count = struct.unpack_from("<HH", header, 54)
        alignments = []
        for index in range(count):
            file.seek(offset + index * stride)
            segment = file.read(56)
            if struct.unpack_from("<I", segment)[0] == 1:  # PT_LOAD
                alignments.append(struct.unpack_from("<Q", segment, 48)[0])
        require(alignments and min(alignments) >= 16384, "arm64 PT_LOAD below 16 KiB")


def check_apk(flavor, abi, tools):
    apk = ROOT / f"app/build/app/outputs/flutter-apk/app-{abi}-{flavor}-release.apk"
    require(apk.is_file(), f"Missing {apk}")
    subprocess.run([tools / "zipalign", "-c", "-P", "16", "4", apk], check=True)
    info = subprocess.check_output([tools / "aapt2", "dump", "badging", apk], encoding="utf-8")
    require(("leanback-launchable-activity:" in info) == (flavor == "tv"), "Wrong launcher")
    require("application-debuggable" not in info, "Debuggable release APK")
    with ZipFile(apk) as archive:
        native = [name for name in archive.namelist() if name.startswith("lib/") and name.endswith(".so")]
        require({name.split("/")[1] for name in native} == {abi}, "Wrong ABI split")
        missing = LIBS - {Path(name).name for name in native}
        require(not missing, f"Missing libraries in {apk.name}: {missing}")
        for name in native:
            with archive.open(name) as file:
                check_elf(file, abi)
        if flavor == "tv":
            require("uses-feature-not-required: name='android.hardware.touchscreen'" in info,
                    "TV requires a touchscreen")
            banner = re.search(r"^application: .*banner='([^']+)'", info, re.MULTILINE)
            require(banner, "Missing TV banner")
            png = archive.read(banner.group(1))
            require(struct.unpack_from(">II", png, 16) == (320, 180), "Wrong TV banner size")
    print(f"OK {apk.name} ({apk.stat().st_size / 2**20:.1f} MiB)")


def check_bundle(flavor):
    aab = ROOT / f"app/build/app/outputs/bundle/{flavor}Release/app-{flavor}-release.aab"
    with ZipFile(aab) as archive:
        libs = {name for name in archive.namelist() if name.startswith("base/lib/") and name.endswith(".so")}
        require({name.split("/")[2] for name in libs} == set(ABIS), "Unexpected bundle ABIs")
        for abi in ABIS:
            require(all(f"base/lib/{abi}/{lib}" in libs for lib in LIBS), f"Incomplete {abi} bundle")
    print(f"OK {aab.name} ({aab.stat().st_size / 2**20:.1f} MiB)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("flavor", choices=("tv", "mobile"))
    parser.add_argument("--apk-only", action="store_true")
    args = parser.parse_args()
    tools = Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0"
    for abi, (target, _, _) in ABIS.items():
        check_apk(args.flavor, abi, tools)
        if not args.apk_only:
            path = ROOT / "core-rs/target" / target / "release/libcore_api.so"
            with path.open("rb") as file:
                check_elf(file, abi)
            probes = [p for p in (path.parent / "deps").glob("stack-*") if not p.suffix]
            require(probes, f"Missing linked stack test for {target}")
            with max(probes, key=lambda p: p.stat().st_mtime).open("rb") as file:
                check_elf(file, abi)
            print(f"OK {target} {path.name} and stack test (separate)")
    if not args.apk_only:
        check_bundle(args.flavor)


if __name__ == "__main__":
    main()

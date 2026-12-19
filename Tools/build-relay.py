#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Anvesh
"""Build and verify an isolated, optimized Relay Utilities personal bundle."""

from pathlib import Path
import os
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
TEMP_ROOT = Path("/private/tmp")
OUTPUT_ROOT = Path(os.environ.get("RELAY_BUILD_DIR", ROOT / "build")).resolve()
APP_NAME = "Relay Utilities"
EXECUTABLE = "RelayUtilities"
BUNDLE_ID = "io.github.anvesh9652.relay-utilities.dev"
APP_NAME_PATH = OUTPUT_ROOT / f"{APP_NAME}.app"


def run(args, *, cwd=None, env=None):
    subprocess.run([str(arg) for arg in args], cwd=cwd, env=env, check=True)


def ditto(source: Path, destination: Path):
    run(["/usr/bin/ditto", "--noextattr", "--noqtn", source, destination])


def required(text: str, old: str, new: str) -> str:
    if old not in text:
        raise RuntimeError(f"Expected build setting was not found: {old}")
    return text.replace(old, new)


def app_identity(app: Path) -> str:
    return subprocess.check_output(
        ["/usr/bin/plutil", "-extract", "CFBundleIdentifier", "raw", "-o", "-",
         app / "Contents/Info.plist"], text=True
    ).strip()


def verify(app: Path):
    if not app.is_dir() or app.is_symlink():
        raise RuntimeError(f"Built app is missing or is a symlink: {app}")
    identifier = app_identity(app)
    if identifier != BUNDLE_ID:
        raise RuntimeError(f"Unexpected app identifier {identifier!r} at {app}")
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app])


def replace_branding(directory: Path):
    # Change only the Developer variant's identifiers and displayed product
    # name. Preserve code identifiers, copyright notices, and upstream URLs.
    for path in (directory / "Sources").rglob("*.swift"):
        original = path.read_text()
        text = original.replace("com.vorssaint.utils.dev", BUNDLE_ID)
        text = text.replace("vorssaint-dev-new-file", "relay-utilities-new-file")
        if path.name == "AppInfo.swift":
            text = required(text, 'static let name = "Vorssaint"', f'static let name = "{APP_NAME}"')
        if text != original:
            path.write_text(text)


def make_personal_source(destination: Path):
    destination.mkdir()
    for folder in ("Sources", "Tools", "Resources", "Tests"):
        ditto(ROOT / folder, destination / folder)
    for filename in ("build.sh", "CHANGELOG.md"):
        ditto(ROOT / filename, destination / filename)

    branding = destination / "Resources/Brand"
    run(["/usr/bin/swift", destination / "Tools/RelayMark.swift",
         branding / "AppIcon-Default.png", branding / "logo.png"], cwd=destination)
    replace_branding(destination)

    build_script = (destination / "build.sh").read_text(encoding="utf-8")
    replacements = (
        ('git rev-parse --short HEAD', 'git -C "$RELAY_SOURCE_ROOT" rev-parse --short HEAD'),
        ('git status --porcelain', 'git -C "$RELAY_SOURCE_ROOT" status --porcelain'),
        ('APP_NAME="Vorssaint (Developer)"', f'APP_NAME="{APP_NAME}"'),
        ('EXECUTABLE="VorssaintDeveloper"', f'EXECUTABLE="{EXECUTABLE}"'),
        ('APP_BUNDLE_ID="com.vorssaint.utils.dev"', f'APP_BUNDLE_ID="{BUNDLE_ID}"'),
        ('APP_OPTIMIZATION_FLAGS=(-Onone)', 'APP_OPTIMIZATION_FLAGS=(-O)'),
        ('BUILD_CONFIGURATION="debug"', 'BUILD_CONFIGURATION="personal"'),
        ('ACTOOL_BIN="$(xcrun --find actool 2>/dev/null || true)"', 'ACTOOL_BIN=""'),
        ("vorssaint-dev-new-file", "relay-utilities-new-file"),
    )
    for old, new in replacements:
        build_script = required(build_script, old, new)
    (destination / "build.sh").write_text(build_script, encoding="utf-8")


def build():
    if not TEMP_ROOT.is_dir():
        raise RuntimeError(f"Temporary staging directory is unavailable: {TEMP_ROOT}")
    if APP_NAME_PATH.is_symlink() or (APP_NAME_PATH.exists() and app_identity(APP_NAME_PATH) != BUNDLE_ID):
        raise RuntimeError(f"Unexpected existing product: {APP_NAME_PATH}")
    with tempfile.TemporaryDirectory(dir=TEMP_ROOT, prefix="relay-utilities-") as temporary:
        source = Path(temporary) / "source"
        make_personal_source(source)
        run(["/bin/zsh", "build.sh", "--dev"], cwd=source,
            env={**os.environ, "RELAY_SOURCE_ROOT": str(ROOT)})
        built = source / "build/stage.noindex" / f"{APP_NAME}.app"
        verify(built)
        run([built / "Contents/MacOS" / EXECUTABLE, "--selftest"])
        OUTPUT_ROOT.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=OUTPUT_ROOT) as staging:
            new = Path(staging) / built.name
            ditto(built, new)
            verify(new)
            previous = Path(staging) / "previous.app"
            if APP_NAME_PATH.exists():
                APP_NAME_PATH.rename(previous)
            try:
                new.rename(APP_NAME_PATH)
                verify(APP_NAME_PATH)
            except Exception:
                if APP_NAME_PATH.exists():
                    APP_NAME_PATH.rename(new)
                if previous.exists():
                    previous.rename(APP_NAME_PATH)
                raise

    print(f"Verified {APP_NAME_PATH}")
    print(f"Bundle identifier: {BUNDLE_ID}")
    print("Code signature: valid (strict deep verification)")


if __name__ == "__main__":
    build()

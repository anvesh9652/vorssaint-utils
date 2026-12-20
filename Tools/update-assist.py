#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Update the installed personal Vorssaint build from a clean codex/assist checkout."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
APP = Path("/Applications/Vorssaint.app")
BUNDLE = "com.vorssaint.utils"
ARCHIVES = Path.home() / "Library/Developer/Vorssaint Backups.noindex"
SUPPORT = Path.home() / "Library/Application Support" / BUNDLE / "Assist"
SUITES = ("assist", "repository", "settings", "features", "shortcut-clearing",
          "app-updates", "scroll-modifier", "notch")


def run(*args):
    subprocess.run(args, check=True)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def clean():
    if output("git", "branch", "--show-current") != "codex/assist" or output("git", "status", "--porcelain"):
        raise SystemExit("Switch to codex/assist and commit or stash local changes first.")


def verify(app):
    if app.is_symlink() or plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"] != BUNDLE:
        raise RuntimeError("Unexpected app identity")
    run("codesign", "--verify", "--deep", "--strict", app)
    signature = subprocess.check_output(["codesign", "-dv", app], stderr=subprocess.STDOUT)
    if b"Signature=adhoc" in signature:
        raise RuntimeError("A stable signing identity is required")


def executable(app):
    return app / "Contents/MacOS/Vorssaint"


def snapshot(app, path, *, allow_stock=False):
    run(executable(app), "--export-settings", path)
    payload = plistlib.loads(path.read_bytes())
    if not isinstance(payload.get("settings"), dict) or not payload["settings"]:
        raise RuntimeError("Invalid settings export")
    if allow_stock and "io.github.anvesh9652.assist" not in payload:
        return None
    assist = payload["io.github.anvesh9652.assist"]
    return (assist["version"], json.loads(assist["configuration"]), assist["preferences"])


def running():
    result = subprocess.run(["pgrep", "-x", "Vorssaint"], stdout=subprocess.DEVNULL)
    if result.returncode not in (0, 1):
        raise RuntimeError("Could not determine app state")
    return result.returncode == 0


def quit_app():
    if running():
        run("swift", "-e", '''
import AppKit
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.vorssaint.utils")
guard apps.count == 1, let app = apps.first, app.bundleURL?.path == "/Applications/Vorssaint.app",
      app.terminate() else { exit(1) }
''')
        for _ in range(100):
            if not running():
                return
            time.sleep(0.15)
        raise RuntimeError("Vorssaint is still busy. Installation stopped.")


def install(candidate, revision, *, initial=False):
    verify(candidate)
    existing = APP.exists()
    if APP.is_symlink() or (not existing and not initial):
        raise RuntimeError("Expected a regular installed app. Use --install for a first installation.")
    if existing:
        verify(APP)
    ARCHIVES.mkdir(mode=0o700, parents=True, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix="before-" + revision[:10] + "-", dir=ARCHIVES))
    print("Rollback folder", backup, flush=True)
    if existing:
        archive = backup / "Vorssaint.zip"
        run("ditto", "-c", "-k", "--keepParent", APP, archive)
        run("unzip", "-tq", archive)
    with tempfile.TemporaryDirectory(prefix=".vorssaint-", dir=APP.parent) as temp:
        new = Path(temp) / APP.name
        run("ditto", candidate, new)
        verify(new)
        clean()
        if output("git", "rev-parse", "HEAD") != revision:
            raise RuntimeError("Checkout changed during the build")
        was_running = running()
        if not existing and was_running:
            raise RuntimeError("Quit the copy running outside /Applications first")
        quit_app()
        old = backup / "previous.bundle-backup"
        try:
            if existing or (Path.home() / "Library/Preferences" / (BUNDLE + ".plist")).exists():
                run("defaults", "export", BUNDLE, backup / "preferences.plist")
            if SUPPORT.exists():
                run("ditto", SUPPORT, backup / "Assist")
            config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "vorssaint/settings.plist"
            if config.exists():
                shutil.copyfile(config, backup / "startup.plist")
            before = snapshot(APP, backup / "settings.plist", allow_stock=initial) if existing else None
            after = snapshot(new, backup / "candidate.plist")
            if before is not None and before != after:
                raise RuntimeError("Assist export changed. Review the backup before upgrading.")
            run(executable(new), "--selftest")
            if existing:
                APP.rename(old)
            elif APP.exists() or APP.is_symlink():
                raise RuntimeError("Destination appeared during installation")
            new.rename(APP)
            verify(APP)
            run("open", APP)
            time.sleep(4)
            if not running():
                raise RuntimeError("New app failed to launch")
        except BaseException:
            if not existing and not new.exists() and APP.exists() and not running():
                APP.rename(backup / "failed.bundle-backup")
            if old.exists() and not running():
                if APP.exists():
                    APP.rename(backup / "failed.bundle-backup")
                old.rename(APP)
            if was_running and not running() and APP.exists():
                run("open", APP)
            raise
        # The tested zip is retained for recovery.
        if old.exists():
            shutil.rmtree(old)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--install", action="store_true", help="Install this checkout, backing up an existing app")
    mode.add_argument("--check", action="store_true", help="Fetch and check mergeability only")
    parser.add_argument("--full", action="store_true", help="Run all repository tests")
    args = parser.parse_args()
    os.chdir(ROOT)
    lock = open(output("git", "rev-parse", "--git-path", "assist-update.lock"), "a")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    clean()
    if args.install:
        run("./Tools/setup-signing.sh")
    else:
        if "upstream" not in output("git", "remote").splitlines():
            run("git", "remote", "add", "upstream", "https://github.com/vorssaint/vorssaint-utils.git")
        url = output("git", "remote", "get-url", "upstream")
        if url.endswith(".git"):
            url = url[:-4]
        if url not in ("git@github.com:vorssaint/vorssaint-utils", "https://github.com/vorssaint/vorssaint-utils"):
            raise SystemExit("Check the upstream remote")
        run("git", "fetch", "upstream", "main", "--no-tags")
        remote = output("git", "rev-parse", "FETCH_HEAD")
        run("git", "merge-tree", "--write-tree", "HEAD", remote)
        run("git", "log", "--oneline", "HEAD.." + remote)
        if args.check:
            return
        run("git", "merge", "--no-edit", remote)
    revision = output("git", "rev-parse", "HEAD")
    args_test = ["--test"] if args.full else ["--test-suite=" + name for name in SUITES]
    run("./build.sh", *args_test)
    run("./build.sh")
    os.umask(0o077)
    install(ROOT / "build/stage/Vorssaint.app", revision, initial=args.install)
    print("Installed", revision)


if __name__ == "__main__":
    main()

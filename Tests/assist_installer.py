#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise the curl entry point with local Git history and a disposable app."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class InstallerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.repo = self.home / "remote.git"
        self.checkout = self.home / "Developer/vorssaint-assist"
        self.binary = self.home / "Vorssaint.app/Contents/MacOS/Vorssaint"
        self.env = dict(os.environ, HOME=str(self.home), GIT_CONFIG_NOSYSTEM="1",
                        GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="test@example.org",
                        GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="test@example.org")
        self.repo.mkdir()
        self.git("init", "-b", "codex/assist")
        (self.repo / "Tools").mkdir()
        (self.repo / "Tools/update-assist.py").write_text("""
from pathlib import Path
import sys
assert sys.argv[1:] == ["--install"]
app = Path.home() / "Vorssaint.app/Contents/MacOS/Vorssaint"
app.parent.mkdir(parents=True, exist_ok=True)
if (Path.home() / "fail").exists():
    sys.exit(3)
app.write_text(Path("version").read_text())
app.chmod(0o755)
""")
        self.publish("one")
        source = (Path(__file__).resolve().parents[1] / "Tools/install-assist.command").read_text()
        self.script = self.home / "install.command"
        self.script.write_text(source.replace("https://github.com/anvesh9652/vorssaint-utils.git", str(self.repo))
                               .replace("/Applications/Vorssaint.app", "$HOME/Vorssaint.app")
                               .replace("</dev/tty", "").replace("codesign --verify --deep --strict", "test -d"))

    def git(self, *args, folder=None):
        return subprocess.check_output(["git", *args], cwd=folder or self.repo, env=self.env,
                                       text=True, stderr=subprocess.STDOUT).strip()

    def publish(self, version):
        (self.repo / "version").write_text(version)
        self.git("add", ".")
        self.git("commit", "-m", version)

    def install(self, answer="y", success=True):
        result = subprocess.run(["/bin/zsh", "-f", self.script], env=self.env, cwd=self.home,
                                text=True, input=answer + "\n", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode == 0, success, result.stdout)
        return result.stdout

    def test_repeat_and_repair(self):
        self.install()
        self.assertEqual(self.binary.read_text(), "one")
        self.assertIn("already up to date", self.install("n"))
        self.binary.write_text("stock")
        self.install()
        self.assertEqual(self.binary.read_text(), "one")
        self.binary.unlink()
        self.install()
        self.assertEqual(self.binary.read_text(), "one")
        self.publish("two")
        self.install("n", success=False)
        self.assertEqual((self.checkout / "version").read_text(), "one")
        (self.home / "fail").touch()
        self.install(success=False)
        self.assertEqual(self.binary.read_text(), "one")
        (self.home / "fail").unlink()
        self.install()
        self.assertEqual(self.binary.read_text(), "two")
        self.assertIn("already up to date", self.install("n"))

    def test_preserve_local_work(self):
        self.install()
        self.publish("two")
        (self.checkout / "version").write_text("local")
        self.assertIn("stash", self.install(success=False))
        self.git("commit", "-am", "local", folder=self.checkout)
        self.assertIn("need review", self.install(success=False))
        self.git("switch", "-c", "other", folder=self.checkout)
        self.assertIn("Switch", self.install(success=False))
        self.git("remote", "set-url", "origin", "unrelated", folder=self.checkout)
        self.assertIn("Unexpected origin", self.install(success=False))
        self.assertEqual((self.checkout / "version").read_text(), "local")
        self.assertEqual(self.binary.read_text(), "one")


if __name__ == "__main__":
    unittest.main()

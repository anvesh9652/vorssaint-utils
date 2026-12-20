#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
repo=https://github.com/anvesh9652/vorssaint-utils.git
dest="$HOME/Developer/vorssaint-assist"
if [[ "$(uname -m)" != arm64 ]] || (( $(sw_vers -productVersion | cut -d. -f1) < 14 )); then
    echo "Use an Apple Silicon Mac running macOS 14 or newer." >&2
    exit 1
fi
xcrun --find swiftc >/dev/null || { echo "Run xcode-select --install first." >&2; exit 1; }
if [[ -e "$dest" || -L "$dest" ]]; then
    echo "Existing checkout at $dest. See docs/assist-updates.md for updates." >&2
    exit 1
fi
if [[ -e /Applications/Vorssaint.app ]]; then
    echo "This replaces /Applications/Vorssaint.app after backing it up. Save any open work."
    read -r 'answer?Continue? [y/N] ' </dev/tty
    [[ "$answer" == [yY] ]] || exit 1
fi
mkdir -p "$HOME/Developer"
git clone --branch codex/assist --single-branch "$repo" "$dest"
cd "$dest"
exec python3 Tools/update-assist.py --install

#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
repo=https://github.com/anvesh9652/vorssaint-utils.git
branch=codex/assist
dest="$HOME/Developer/vorssaint-assist"
app=/Applications/Vorssaint.app
binary="$app/Contents/MacOS/Vorssaint"

stop() { echo "$1" >&2; exit 1; }
confirm_replacement() {
    if [[ -e "$app" ]]; then
        echo "This backs up and replaces $app. Save your work, including any in-memory chat."
        read -r 'answer?Continue? [y/N] ' </dev/tty
        [[ "$answer" == [yY] ]] || exit 1
    fi
}

if [[ "$(uname -m)" != arm64 ]] || (( $(sw_vers -productVersion | cut -d. -f1) < 14 )); then
    stop "Use an Apple Silicon Mac running macOS 14 or newer."
fi
xcrun --find swiftc >/dev/null || stop "Run xcode-select --install first."
[[ ! -L "$app" ]] || stop "Expected a regular app at $app."

if [[ -e "$dest" || -L "$dest" ]]; then
    [[ -d "$dest/.git" && ! -L "$dest" && ! -L "$dest/.git" ]] || stop "Expected a regular Git checkout at $dest."
    cd "$dest"
    origin=$(git remote get-url origin)
    case "${origin%.git}" in
        "${repo%.git}"|git@github.com:anvesh9652/vorssaint-utils) ;;
        *) stop "Unexpected origin at $dest. Check the repository before updating." ;;
    esac
    [[ "$(git branch --show-current)" == "$branch" ]] || stop "Switch $dest to $branch first."
    changes=$(git status --porcelain)
    [[ -z "$changes" ]] || stop "Commit or stash local changes in $dest first."

    echo "Checking $branch for updates in $dest…"
    git fetch --no-tags origin "refs/heads/$branch"
    target=$(git rev-parse --verify 'FETCH_HEAD^{commit}')
    git merge-base --is-ancestor HEAD "$target" || stop "Local commits in $dest need review. No files were reset."
    if [[ "$(git rev-parse HEAD)" == "$target" && -f .git/assist-installed && -x "$binary" ]] &&
       codesign --verify --deep --strict "$app" &&
       [[ "$(<.git/assist-installed)" == "$target $(shasum -a 256 < "$binary")" ]]; then
        echo "Vorssaint is already up to date at $target."
        exit 0
    fi
    confirm_replacement
    git merge --ff-only "$target"
else
    confirm_replacement
    mkdir -p "$HOME/Developer"
    git clone --branch "$branch" --single-branch "$repo" "$dest"
    cd "$dest"
    target=$(git rev-parse HEAD)
fi

python3 Tools/update-assist.py --install
# A successful checkout update alone does not prove the app was installed.
# A missing receipt, replaced executable or failed install must allow a retry.
digest=$(shasum -a 256 < "$binary")
echo "$target $digest" > .git/assist-installed

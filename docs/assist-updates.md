# Install and update the Assist fork

Use the [codex/assist branch](https://github.com/anvesh9652/vorssaint-utils/tree/codex/assist).
The default main branch and official releases omit Assist. This is a personal source build
for Apple Silicon Macs running macOS 14 or later. Each Mac needs Python 3, Git,
the current Xcode Command Line Tools and write access to /Applications.
If the tools are missing, run `xcode-select --install` and finish installation first.

## If you already have Vorssaint

The personal release replaces `/Applications/Vorssaint.app`. It shares the
original bundle ID, preferences and Application Support folder. Save your work
before proceeding. The installer archives the existing app and settings before
the swap. It quits the app, verifies the candidate and launches it. macOS may
ask you to approve Accessibility, Screen Recording or other permissions again
because the local signature differs. Check Settings → Assist → Permissions.

Keep the rollback folder private. If the existing app cannot export a valid
backup, installation stops. If you use Homebrew to manage the original app,
a cask upgrade or reinstall can replace your personal build. Use the fork
commands below for updates. Quit any extra copy running from another folder.

## Option 1 — Install or update from GitHub

Use the same command for the first installation and future updates.
It downloads a fresh copy of the [installer](../Tools/install-assist.command)
to Downloads each time. The first compilation can take several minutes.

```sh
curl -fsSL https://raw.githubusercontent.com/anvesh9652/vorssaint-utils/refs/heads/codex/assist/Tools/install-assist.command -o "$HOME/Downloads/install-assist.command" &&
  /bin/zsh "$HOME/Downloads/install-assist.command"
```

### What happens when you run it again?

- **First run** — Git clones the fork into `~/Developer/vorssaint-assist`.
  The installer checks for `/Applications/Vorssaint.app` separately and asks
  before replacing it, including when you have the original app.
- **Update available** — The installer reuses that checkout, fetches
  `origin/codex/assist` and asks before replacing an existing app. A fast-forward
  brings in the new commits. The installer prepares local signing, runs focused
  tests, builds the release, backs up the app and settings, and installs and
  opens the verified build. Restarting clears the in-memory chat.
- **Already current** — The installer skips the build and restart if the checkout
  and GitHub revision match, the installed signature verifies and the executable
  matches the last successful curl installation. The local record lives at
  `~/Developer/vorssaint-assist/.git/assist-installed`. Older installations
  have no record, so the first rerun may rebuild once.
- **Missing or replaced app** — The existing checkout can reinstall the app.
  If you removed the checkout, the next run clones it again. The installer does
  not search other folders for manual clones.
- **Local work or failed update** — A different repository, wrong branch,
  uncommitted changes or divergent local commits stop the update. No reset or
  forced checkout is performed. If a build fails after the checkout advances,
  fix the reported issue and rerun the same command.

## Option 2 — Build from a clone

```sh
git clone --branch codex/assist https://github.com/anvesh9652/vorssaint-utils.git
cd vorssaint-utils
python3 Tools/update-assist.py --install
```

For an existing clean clone, run `git fetch origin` and `git switch codex/assist`
before the install command. A clone from the official repository needs the fork
as its origin for these instructions.

To compile and verify only, run these commands from the fork instead of the installer.

```sh
./Tools/setup-signing.sh
./build.sh --test-suite=assist
./build.sh
./build/stage/Vorssaint.app/Contents/MacOS/Vorssaint --selftest
```

The result is `build/stage/Vorssaint.app`. For a side-by-side trial, use
`./build.sh --dev --install` and open **Vorssaint (Developer)**. It has separate
settings and permissions. Quit the other copy while testing shared shortcuts.
See the [project branding rules](../TRADEMARKS.md) before redistributing builds.

## Bring settings to another Mac

The fork starts with that Mac’s preferences. Use Settings → Advanced →
Export Settings on the source Mac and Import Settings on the destination
only if you want to replace the destination’s portable settings.
Export the destination’s own backup first. Reconnect API keys and ensure
local model servers are available on that Mac. See [backup coverage](assist-backups.md).

## Search and read links in Chat

For a one-time search, choose **+ → Web search with Exa for next send**.
Enter up to 500 characters of public search terms. With a slash preset,
only the text you type after the command becomes the direct search query.
Assist sends that query to [Exa](https://exa.ai/mcp) and sends excerpts to
your selected model. This works with models that lack native search or
function calling. Exa's free service has rate limits and needs no account
or search key. Your model provider's usual charges still apply.

For automatic calls, enable **Settings → Assist → Chat → Tools → Let the
model use tools** and choose the tools individually. Use a model that
supports function calling. With **Web Search** enabled, the model can
compose public queries from conversation context. Leave it off in private
chats and use one-time search to control the exact query.

With **Web Search** and **Read Links** enabled, ask a question in ordinary
language. The model can search by topic, then choose up to two numbered
results for a closer read. You can also ask “What does result #2 say?”
in the same chat. Numbers refer to the most recent search. Assist resolves
them to addresses, so you don’t need to paste a URL.

**Read Links** can also open a direct public HTTPS URL you shared earlier
in the current chat. Assist fetches
the page without browser cookies and shares up to 16,000 characters with
the model. For redirects, copy the final URL from your browser. Pages that
require sign-in or JavaScript may return little or no useful text.

## Get the latest Assist version on another Mac

If you used the curl installer, repeat the command in Option 1. For a manual
clone, run these commands from the clean `codex/assist` checkout

```sh
git pull --ff-only origin codex/assist
python3 Tools/update-assist.py --install
```

## Merge upstream changes on your development Mac

Run from your clean fork checkout.

```sh
python3 Tools/update-assist.py
```

Save any in-memory conversation first. The update restarts Vorssaint.
Use `--check` to fetch upstream and preview incoming commits and conflicts.
Use `--full` for the full test suite instead of the focused checks.

The command requires a clean `codex/assist` branch, checks the merge before
changing the branch, merges upstream main locally, tests and builds the release.
It verifies the app signature and compares both Assist exports before replacing
the installed app. A merge conflict stops the update before the merge. A failed
test or build leaves the local merge available for review and retry.
After verification, publish your branch with `git push origin codex/assist`.
Official release DMGs replace the custom executable and omit Assist.

## Recovery

Each installation prints its private backup folder under
`~/Library/Developer/Vorssaint Backups.noindex`. For an existing installation it contains a checked
`Vorssaint.zip`, a settings export, raw preferences and the Assist folder.
Keychain credentials stay on the Mac. Keep these folders private.

If launch fails the updater attempts to put the previous bundle back.
For manual recovery, quit Vorssaint, extract that zip and replace the app
in Applications with the extracted copy. Launch it and verify Assist.
If settings also need restoring, import the matching `settings.plist` in
Settings → Advanced. Preserve any newer work before restoring.
The optional `~/.config/vorssaint/settings.plist` reasserts every listed
setting on each launch. Keep ordinary backups outside that path.

# Updating personal Vorssaint builds

From the fork on a Mac with the Swift build tools and a stable local signing identity, run

```sh
cd ~/go-workspace/src/github.com/anvesh9652/vorssaint-utils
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
`~/Library/Developer/Vorssaint Backups.noindex`. It contains a checked
`Vorssaint.zip`, a settings export, raw preferences and the Assist folder.
Keychain credentials stay on the Mac. Keep these folders private.

If launch fails the updater attempts to put the previous bundle back.
For manual recovery, quit Vorssaint, extract that zip and replace the app
in Applications with the extracted copy. Launch it and verify Assist.
If settings also need restoring, import the matching `settings.plist` in
Settings → Advanced. Preserve any newer work before restoring.
The optional `~/.config/vorssaint/settings.plist` reasserts every listed
setting on each launch. Keep ordinary backups outside that path.

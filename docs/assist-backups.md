# Assist settings backups

Use **Settings → Advanced → Export Settings**. Import the original plist with
**Import Settings** in an Assist-enabled build. The command-line settings
flags and the optional launch configuration use the same format. Only import
trusted files. Tools, snippets, prompt templates, shortcuts and provider URLs
can contain private information or change where requests go.

The file includes provider definitions, active states, default and per-tool
models, tool settings, chat preferences and presets. Keychain secrets, recent
answers, chat messages, window positions and system permissions stay local.
A provider keeps its local key only when both its ID and endpoint match.
On another installation, reconnect providers that require credentials.

## Compatibility contract

- Keep the upstream plist version and settings dictionary unchanged. The
  existing Assist switches remain readable by earlier fork builds.
- The optional top-level `io.github.anvesh9652.assist` dictionary has its own
  integer version, configuration JSON data and allowlisted preferences.
  Treat the section as a single snapshot. Omitting it preserves local tools
  and chat preferences. Missing legacy Assist switches are also preserved.
- Stock readers ignore the extension. A stock re-export can discard it.
  Keep the original combined backup for a future Assist-enabled build.
- Reject unsupported host versions through the upstream reader. Skip damaged
  or newer Assist sections without applying their legacy switches. Bump the
  extension version before making incompatible changes and retain a decoder
  for each previous version. Never accept credential references from a file.
- After syncing upstream, run `./build.sh --test-suite=settings --test-suite=assist`
  and check the host reader, writer and launch overlay before shipping.

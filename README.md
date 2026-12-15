
# Tabula

Tabula is a macOS tiling window manager driven by an i3 config. Pleb parses the config and maintains the workspace and split trees. The macOS host uses Swift, AppKit, Quartz, and Accessibility to receive shortcuts, identify windows, and apply the layout.

## Install with Homebrew

Tabula is available for **Apple silicon Macs running macOS 13 or later**.

```sh
brew tap myan-developments/tabula
if brew command trust >/dev/null 2>&1; then
  brew trust --formula myan-developments/tabula/tabula
fi
brew install myan-developments/tabula/tabula
open "$(brew --prefix tabula)/libexec/Tabula.app"
```

In **System Settings → Privacy & Security**, enable Tabula under **Accessibility** (called **Device Control and Data Access** on some versions of macOS). Quit Tabula from the menu bar if it is already running, then start it as a login service.

```sh
brew services start myan-developments/tabula/tabula
brew services info myan-developments/tabula/tabula
```

Run these commands from Terminal while logged in to your Mac, without `sudo`. Use `brew services stop myan-developments/tabula/tabula` to stop Tabula and remove it from login startup.

### Upgrade with Homebrew

Run these commands from Terminal while logged in to your Mac, without `sudo`.

```sh
brew update
brew upgrade myan-developments/tabula/tabula
brew services restart myan-developments/tabula/tabula
brew services info myan-developments/tabula/tabula
```

Check for `Running: ✔`. If the service log asks for Accessibility after an upgrade, open **System Settings → Privacy & Security → Accessibility** (called **Device Control and Data Access** on some versions of macOS). Remove the old **Tabula** entry with **−**, then use **+** to add and enable the current **Tabula.app**. To find that copy, print its folder path and use **Command + Shift + G** in the file chooser.

```sh
(cd "$(brew --prefix tabula)/libexec" && pwd -P)
```

Run the restart and status commands again after granting access. See [Homebrew service troubleshooting](#homebrew-service-troubleshooting) for the log location and startup errors.

#### Where to find Accessibility permissions manually

1. Open ** → System Settings**.
2. Scroll down the left sidebar to **Privacy & Security**.
3. Scroll down the right-hand panel.
4. Find **Accessibility** or **Device Control and Data Access**, depending on your macOS version.

From here, use the **−** and **+** buttons to remove the old **Tabula** entry and add the current **Tabula.app**.

### Homebrew service troubleshooting

If `brew services start` reports `Bootstrap failed: 5: Input/output error` and `brew services info` shows `Loaded: ✔` and `Running: ✘`, macOS has registered the login agent and the Tabula process is stopped. Restart the service and check that it shows `Running: ✔`.

```sh
brew services restart myan-developments/tabula/tabula
brew services info myan-developments/tabula/tabula
```

If Tabula still exits, run `tail -n 20 "$(brew --prefix)/var/log/tabula.log"`. If the log asks for Accessibility access, enable the Homebrew copy of Tabula in System Settings, then restart the service again. Use `tabula --check-access` to check the installed app's Accessibility approval.

## Run the downloaded app

Download the Apple silicon app from [GitHub Releases](https://github.com/MYAN-DEVELOPMENTS/tabula/releases). Extract the archive and open Tabula.

Enable Tabula in **System Settings → Privacy & Security → Accessibility**, then reopen it. If macOS requests Input Monitoring for global shortcuts, enable that permission too. Choose **Retabulate** in the menu bar to reload the config and reapply the layout. Quitting restores windows hidden by Tabula.

Releases through v0.1.11 are ad hoc signed. When moving from one of those builds to a Developer ID-signed release, remove the old **Tabula** entry from Accessibility using **−**, add the current app using **+**, and reopen it. Keep the same Apple Developer team and bundle ID for later releases so macOS can recognize Tabula across upgrades.

For a ZIP install, move Tabula.app to Applications and grant Accessibility before registering the login service. Quit the app from the menu bar before running these commands.

```sh
/Applications/Tabula.app/Contents/MacOS/Tabula install
/Applications/Tabula.app/Contents/MacOS/Tabula status
/Applications/Tabula.app/Contents/MacOS/Tabula uninstall
```

If the ZIP login service exits at startup, run `/Applications/Tabula.app/Contents/MacOS/Tabula --check-access` to check its Accessibility approval. The ZIP login service logs to `~/Library/Logs/Tabula.log`.

Tabula reads `~/.config/tabula/config` by default. If you set `XDG_CONFIG_HOME`, it reads `$XDG_CONFIG_HOME/tabula/config`. It uses the bundled [i3 config](config/i3.config) when the user config is absent. Pass `--config` to use a different i3 config. These commands check config compatibility and list macOS output names without starting window management.

```sh
./Tabula.app/Contents/MacOS/Tabula --check-config
./Tabula.app/Contents/MacOS/Tabula --list-outputs
open ./Tabula.app --args --config /absolute/path/to/i3/config
```

## Bundled shortcuts

| Shortcut | Action |
| --- | --- |
| **Option + 1–9, 0** | Switch to workspace I–IX or X |
| **Option + Shift + 1–9, 0** | Send the window under the pointer, falling back to the focused window |
| **Option + H/J/K/L** | Focus left/down/up/right |
| **Option + Shift + H/J/K/L** | Move the focused window left/down/up/right |
| **Option + B / V** | Split horizontally / vertically |
| **Option + E** | Toggle the current split orientation |
| **Option + Control + H/J/K/L** | Move the entire workspace to the output left/down/up/right |
| **Option + Control + N** | Move the entire workspace to the next output |
| **Option + Tab** | Return to the previous workspace on the current output |

Each display shows one Tabula workspace. The bundled config puts I–V on the macOS primary display and VI–X on the secondary display. With one display, all ten open there. Moving a workspace manually overrides its default for the session.

In the bundled config, pressing Option+2 on a single display switches to workspace II. The menu bar shows **II · Empty** until you open a window there or send one with Option+Shift+2. Option+1 brings back the windows from workspace I. Switching to a workspace already visible on another display focuses that display. Moving a workspace to a different display preserves the split tree and fills the source display with another workspace.

## Using an i3 config

```i3
set $mod Mod1
set $web "2: Web"
set $code "3: Code"

bindsym $mod+2 workspace $web
bindsym $mod+Shift+2 move container to workspace $web
bindsym $mod+Control+l move workspace to output right
assign [class="^Safari$"] $web
assign [instance="^com\\.microsoft\\.VSCode$"] $code
workspace $code output "Studio Display" primary
```

`Mod1` maps to Option and `Mod4` maps to Command. Assignment criteria are regular expressions. `class` matches the localized app name, `instance` and `bundle_id` match the bundle identifier, `title` matches the Accessibility window title, and `window_role` matches its Accessibility subrole. Multiple criteria must all match. Rules run when Tabula first sees a window.

Output names accept macOS display names and IDs, `primary`, `secondary` (the first non-primary display), `builtin`, and common built-in aliases such as `eDP-1`. Relative output commands also accept `left`, `right`, `up`, `down`, `next`, and `prev`.

Tabula handles ordinary `set`, `bindsym`, `assign`, `workspace … output`, and `for_window … move … workspace` directives. It supports horizontal and vertical tiling, keyboard focus and moves, `focus output`, `focus_follows_mouse`, and `workspace_auto_back_and_forth` per output. `--check-config` reports skipped directives and bindings. Config includes, binding modes, shell commands, stacking, and tabbed layouts are currently outside this implementation. See the [i3 User’s Guide](https://i3wm.org/docs/userguide.html) for the source syntax.

Tabula workspaces run inside the macOS desktop. Workspace animations are off by default. Tabula moves inactive windows out of view and restores their positions when you switch back. If an app or display arrangement prevents this, Tabula uses macOS minimization for that window. Add `tabula_animations yes` to use macOS Dock transitions for all workspace changes. Native full-screen windows and non-resizable windows are outside its tiling set. Apps may enforce their own minimum window sizes.

## Publish a macOS release

The [macOS release workflow](.github/workflows/release-macos.yml) uses the pinned Pleb compiler to build the core, builds the Swift host, and runs Tabula’s tests. It signs both executables with Brambl’s Developer ID Application identity, submits the app for notarization, and verifies the stapled ticket after unpacking the release ZIP.

Set up the workflow in [Tabula’s GitHub repository settings](https://github.com/MYAN-DEVELOPMENTS/tabula/settings/environments). Limit the `macos-signing` environment to the `main` branch and numbered release tags matching `v[0-9]*`. Store private values in GitHub Actions secrets.

| Scope | Name | Value |
| --- | --- | --- |
| Repository secret | `PLEB_REPO_TOKEN` | Fine-grained token with **Contents: Read-only** for the private `MYAN-DEVELOPMENTS/pleb-lang` repository |
| `macos-signing` variable | `APPLE_TEAM_ID` | Brambl’s Apple Developer Team ID |
| `macos-signing` secret | `APPLE_CERT_BASE64` | Base64 of the password-protected Developer ID Application `.p12` containing the certificate and private key |
| `macos-signing` secret | `APPLE_CERT_PASSWORD` | Password for the `.p12` export |
| `macos-signing` secret | `ASC_API_KEY_BASE64` | Base64 of the App Store Connect **team** API key `.p8` |
| `macos-signing` secret | `ASC_API_KEY_ID` | App Store Connect key ID for that key |
| `macos-signing` secret | `ASC_API_ISSUER_ID` | App Store Connect issuer ID for Brambl’s team |

Use a Developer ID **Application** certificate and a team API key from the same Brambl account. See Apple’s [Developer ID certificate instructions](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) and [team API key instructions](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api). To store the exported files without printing their contents, adapt these commands to your local file paths.

```sh
base64 -i /path/to/Brambl-Developer-ID.p12 |
  gh secret set APPLE_CERT_BASE64 --repo MYAN-DEVELOPMENTS/tabula --env macos-signing
base64 -i /path/to/AuthKey.p8 |
  gh secret set ASC_API_KEY_BASE64 --repo MYAN-DEVELOPMENTS/tabula --env macos-signing
```

In GitHub Actions, run **Build, Sign, and Notarize Tabula** on `main` with **Notarize** enabled to verify the credentials and download the signed artifact before tagging. For a release, set the new version in `pleb.toml` and `CFBundleShortVersionString` in `macos/Info.plist`, increment `CFBundleVersion`, then push the matching `vX.Y.Z` tag. GitHub publishes `Tabula-vX.Y.Z-arm64.zip` and its SHA-256 sidecar after notarization. Use those two files to update and verify the Homebrew tap formula.

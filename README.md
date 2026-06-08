# TerminalArranger

TerminalArranger is a small macOS menu-less app that arranges visible terminal windows with one hotkey.

Press `Option+T` to tile visible, non-minimized Terminal windows on the main display.

## Layouts

| Window count | Layout |
| --- | --- |
| 1 | `1` |
| 2 | `2` |
| 3 | `2+1` |
| 4 | `2+2` |
| 5 | `2+3` |
| 6 | `3+3` |
| 7+ | balanced grid |

Apple Terminal is handled with Apple Events so its character-grid resizing stays stable. Other terminal apps are handled through macOS Accessibility when possible.

## Install

Requirements:

- macOS 13 or newer
- Xcode Command Line Tools

Install the command line tools if needed:

```sh
xcode-select --install
```

Clone and install from source:

```sh
git clone https://github.com/LunaSpell/terminal-arranger.git
cd terminal-arranger
./install.sh
```

The installer builds `TerminalArranger.app`, copies it to `~/Applications`, registers a LaunchAgent, and starts the app in the background.

You can also download `TerminalArranger.zip` from GitHub Releases, unzip it, and move `TerminalArranger.app` to `~/Applications`.

## Permissions

On the first run, macOS may ask whether TerminalArranger can control Terminal. Allow it.

For Apple Terminal, Accessibility permission is not normally required. If you want to arrange other terminal apps such as iTerm2, WezTerm, Alacritty, kitty, Warp, or Ghostty, enable:

`System Settings > Privacy & Security > Accessibility > TerminalArranger`

If macOS asks for permission again after rebuilding from source, that is normal for ad-hoc signed local builds. TCC permissions are tied to code identity, not just the app name.

## Uninstall

```sh
./uninstall.sh
```

This stops the app, removes the LaunchAgent, and removes `~/Applications/TerminalArranger.app`.

## Developer Commands

```sh
make build       # Build build/TerminalArranger.app
make install     # Build, install, register login item, and start
make uninstall   # Stop and remove installed app/login item
make package     # Create dist/TerminalArranger.zip
make lint        # Validate plist and Swift syntax
make clean       # Remove build artifacts
```

By default, local builds are ad-hoc signed:

```sh
make build
```

To use a Developer ID certificate:

```sh
make package SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
```

For public binary releases, sign and notarize the app before publishing the zip.

Create a release tag:

```sh
scripts/release.sh v1.0.0
git push origin main --tags
```

The GitHub Actions release workflow builds a universal `arm64` + `x86_64` zip and attaches it to the release.

Publish the repository with GitHub CLI:

```sh
gh auth login
scripts/publish_github.sh terminal-arranger public
```

## Notes

- Hotkey: `Option+T`
- App bundle ID: `com.sackzero.TerminalArranger`
- LaunchAgent label: `com.sackzero.terminal-arranger`
- Log file: `~/Library/Logs/TerminalArranger.log`

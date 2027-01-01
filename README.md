# MoonDock

A small macOS menu-bar companion for [Moonlight](https://github.com/moonlight-stream/moonlight-qt). MoonDock opens and raises the Moonlight window, can end a running stream without quitting Moonlight, and offers a menu to switch an external 4K/120-Hz display between native 4K and HiDPI modes.

MoonDock does not bundle or patch Moonlight or Sunshine; it changes only the Moonlight preferences named below. No host names, credentials, or pairing data are stored in the source.

The interface is available in English and German and follows the macOS system language. Other languages fall back to English.

## Features

- **Start Stream / Show Stream**. Starts the desktop of the first paired host directly, without Moonlight's main window. It addresses the host as `NAME.local` and overwrites the host's manually added address in Moonlight with the local one, which works around `moonlight stream` missing a host that is already online. During a stream it raises the stream. Hold Option for **Open Moonlight** (pairing and settings).
- **End Stream**. Enabled only while a stream is running. It closes the local stream.
- **Mac Resolution**. Lists the 120-Hz modes (or the highest rate the display offers at 4K) of the main display: 2560 × 1440 HiDPI, native 3840 × 2160, and several 16:9 HiDPI scales. The current mode is checked. Moonlight is closed before the mode changes and reopened afterwards.
- **Window Mode**. Borderless or windowed for the next stream. Switching the stream profile sets its own mode again.
- **Stream Profile**. Switches Moonlight's stream settings between any number of profiles. It starts with *Gaming* (4K, 120 fps, 350 Mbit/s, 4:4:4, fullscreen) and *Screen* (1080p, 60 fps, 20 Mbit/s, windowed, light enough for Wi-Fi). Only resolution, frame rate, bitrate, color format, codec, decoder and window mode are written; profiles leave hosts and pairing untouched. Moonlight is closed, the profile written, and Moonlight reopened. "Save Current Moonlight Settings As" stores your Moonlight settings in a profile or in a new one ("New Profile…"); profiles can also be renamed and deleted. From a shell: `MoonDock --profile <name>`, `--list-profiles`.
- **Launch at Login** and **About MoonDock**. The first toggles starting MoonDock at login (the app should be installed in `/Applications`).
- **Quit MoonDock**. Closes Moonlight and MoonDock and restores the display mode that was active when MoonDock started, but only if you changed it from the menu.
- **⌥⌘Tab** hides Moonlight and returns to the previously active Mac app, even while a stream captures the keyboard.

Closing Moonlight itself (window close button or ⌘Q) leaves MoonDock in the menu bar, so you can reopen Moonlight from there. Starting MoonDock never changes the display mode. If Moonlight is already running, MoonDock attaches to it instead of launching or closing anything. Quitting MoonDock during log out or shutdown is never blocked. Display changes are made with `kCGConfigureForAppOnly`, so macOS reverts them if MoonDock crashes.

## Requirements

- macOS 13 or later (developed and tested on Apple Silicon).
- Xcode Command Line Tools (`xcode-select --install`) for building.
- Moonlight installed (found by its bundle identifier, so `/Applications` and `~/Applications` both work).
- For the resolution menu: an external main display with 4K modes (120 Hz preferred; otherwise the highest rate of its 4K modes). Without one, MoonDock still works, and the menu shows no modes. The built-in MacBook display is never reconfigured.

## Build and install

```sh
./scripts/build.sh
./scripts/install.sh
open /Applications/MoonDock.app
```

`build.sh` compiles the app to `build/MoonDock.app`, renders the icon, and writes `build/MoonDock.zip`. The build number is the Git commit count plus a fixed offset. `scripts/check-strings.sh` verifies that all UI strings have translations; GitHub Actions runs it and the build on every push. Quit MoonDock before running `install.sh` again for an update.

### Code signing

macOS ties the Accessibility permission to the app's signature. Without further setup the build is ad-hoc signed, which changes with every build, so ⌥⌘Tab stops working after each update until you re-grant the permission.

To keep the permission across updates, sign with a stable identity from your keychain, for example an Apple Development certificate or a self-signed code-signing certificate:

```sh
security find-identity -v -p codesigning
echo "YOUR_IDENTITY_HASH_OR_NAME" > signing-identity.local
```

`build.sh` reads `signing-identity.local` (ignored by Git), or the `CODE_SIGN_IDENTITY` environment variable, which takes precedence. After the first install with a new identity, grant the permission once more; later updates keep it.

### Releases and Homebrew

Releases are built and signed by the `Release` workflow with the `MoonDock Signing` certificate. Create it once on your Mac; the script also writes a password-protected `.p12` for GitHub, which must stay private and outside the repository:

```sh
scripts/create-signing-identity.sh ~/MoonDock-signing
```

The workflow needs these repository secrets: `SIGNING_CERTIFICATE_P12` (the base64-encoded `.p12`), `SIGNING_CERTIFICATE_PASSWORD`, and optionally `HOMEBREW_TAP_TOKEN` (a fine-grained token with write access to `ari92p/homebrew-tap`). Always sign releases with the same certificate; a new one makes everybody grant the Accessibility permission again.

To publish: raise `CFBundleShortVersionString` in `Resources/Info.plist`, commit, then tag and push the tag (`git tag v1.17.0 && git push origin v1.17.0`). The workflow builds the signed ZIP, publishes the GitHub release and creates or updates `Casks/moondock.rb` in the tap from `packaging/moondock.rb`. Afterwards:

```sh
brew install --cask ari92p/tap/moondock
```

The app is signed with the project's own certificate but not notarized, so the cask removes the download quarantine. Moonlight is installed as a dependency.

To start a desktop stream directly instead of the main window:

```sh
/Applications/MoonDock.app/Contents/MacOS/MoonDock --desktop YOUR_HOST
```

## Permissions

The ⌥⌘Tab shortcut needs **System Settings → Privacy & Security → Accessibility → MoonDock**. MoonDock uses this permission to watch for the Tab key, and only while Moonlight is in front; the keyboard tap is switched off otherwise. Other keys are passed through untouched, and nothing is recorded or logged. With an ad-hoc signed build you need to turn the permission off and on again after each update; see [Code signing](#code-signing).

## Translations

UI strings use their English text as the key, wrapped in `L("…")` in `Sources/MoonDock.swift`. Translations live in `Resources/<language>.lproj/Localizable.strings`. To add a language, copy `Resources/de.lproj`, translate the values, and add the language code to `CFBundleLocalizations` in `Resources/Info.plist`. `build.sh` copies every `.lproj` folder into the app.

## Optional: Logitech Options+ helper

`./scripts/install-mouse-helper.sh` installs a per-user LaunchAgent that pauses Logi Options+ while Moonlight runs and restarts it afterwards. This frees mouse side buttons for the stream, but also pauses all other Options+ features during that time. The helper only checks whether Moonlight is running; it does not read any input. Install it only if you want this behavior.

## How it works and limits

- MoonDock detects an active stream by inspecting Moonlight's UDP sockets and its log file. Moonlight has no public control API, so future Moonlight versions may need adjustments. If the state is unclear, MoonDock raises the existing window rather than closing anything.
- The offered resolutions are tuned for a 4K monitor and are hard-coded in `resolutionChoices(for:)`. Other monitors may show fewer or no modes.
- Display changes happen only after the Moonlight process has exited, with a short settling delay.
- The bundle identifier `de.mlemors.Moonlight4K` comes from the project's earlier name and is kept so existing Accessibility permissions keep working.

## License

[MIT](LICENSE)

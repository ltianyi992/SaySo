# SaySo

SaySo is a tiny macOS menu bar app for translating English the way people actually speak it.

I built it because most translation tools on macOS feel oddly literal. They can translate words, but they often miss the part that matters: the joke, the internet tone, the little bit of sarcasm, the all-caps emphasis, the casual native-speaker phrasing, the feeling behind a sentence.

Sometimes the hard part is not English. It is context.

SaySo keeps the workflow simple: select English anywhere on your Mac, press `Option + Space`, and get a natural Chinese translation in a small floating window. It uses the DeepSeek API, so the only running cost is your own DeepSeek API usage. For short snippets, that cost is usually tiny.

![SaySo icon](Assets/SaySoIcon.png)

## What It Does

- Translates selected English into natural Chinese
- Works from most macOS apps where selected text can be copied
- Opens from a global hotkey: `Option + Space`
- Shows the result in a small draggable floating window
- Lets you select and copy any part of the translated text
- Stores your DeepSeek API key in macOS Keychain
- Tries to restore your original clipboard after reading the selection

## Download

The easiest way to use SaySo will be from the GitHub Releases page:

1. Download `SaySo.zip`.
2. Unzip it.
3. Move `SaySo.app` to your `Applications` folder.
4. Open SaySo.

If the app is not signed and notarized yet, macOS may say it cannot verify the developer. You can usually open it by right-clicking `SaySo.app`, choosing `Open`, and confirming once. A future public release should use Apple Developer ID signing and notarization for a smoother install.

## Setup

1. Create a DeepSeek API key from your DeepSeek account.
2. Open SaySo.
3. Click the SaySo icon in the menu bar.
4. Choose `设置 DeepSeek API Key...`.
5. Paste your API key and save it.
6. The first time you translate, macOS will ask for Accessibility permission. Allow SaySo in System Settings.

SaySo needs Accessibility permission because it reads the text you selected by temporarily sending `Cmd + C`, reading the clipboard, and then restoring the old clipboard contents.

## Usage

1. Select a piece of English text in any app.
2. Press `Option + Space`.
3. Read the Chinese translation in the floating window.
4. Drag the window if it is in the way.
5. Select part of the Chinese translation and copy it with right-click or `Cmd + C`.

## Privacy

SaySo is local except for translation requests.

When you press `Option + Space`, the selected text is sent to DeepSeek for translation. Your API key is stored in macOS Keychain. SaySo does not run its own server and does not collect analytics.

Do not use SaySo on text you are not comfortable sending to DeepSeek.

## Build From Source

Requirements:

- macOS 14 or newer
- Xcode command line tools
- Swift 6

Run from source:

```bash
env CLANG_MODULE_CACHE_PATH=/private/tmp/sayso-module-cache \
  SWIFTPM_MODULECACHE_OVERRIDE=/private/tmp/sayso-swiftpm-cache \
  swift run --disable-sandbox
```

Build a local app bundle:

```bash
scripts/package_release_app.sh
```

The script writes:

```text
dist/SaySo.app
dist/SaySo.zip
```

If you have a local code signing identity named `SaySo Local Code Signing`, the script uses it. Otherwise it falls back to ad-hoc signing, which is useful for local testing but not ideal for public distribution.

## Public Release Notes

For a simple user-facing release, publish `dist/SaySo.zip` in GitHub Releases.

For the smoothest experience, sign and notarize the app with an Apple Developer ID before uploading it. Without notarization, users may need to right-click open the app the first time.

## Development Notes

The translation prompt lives in:

```text
Sources/ContextTranslator/main.swift
```

The current model is configured as `deepseek-v4-flash`.

The app intentionally keeps the architecture small: one Swift executable, one menu bar item, one floating panel, and one translation request.

## License

MIT

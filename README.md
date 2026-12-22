<div align="center">

<img src="docs/assets/icon.png" alt="Editorio" width="128" height="128">

# Editorio

**A fast, native Markdown reader and code editor for macOS.**<br>
Free and open source. No account, no analytics, no subscription.

<a href="https://apps.apple.com/app/editorio/id6759334075"><img src="https://img.shields.io/badge/Download_on_the-Mac_App_Store-0D96F6?style=for-the-badge&logo=apple&logoColor=white" alt="Download on the Mac App Store" height="36"></a>
&nbsp;
<a href="https://github.com/crnc3vic/homebrew-tap"><img src="https://img.shields.io/badge/Homebrew-brew_install_editorio-FBB040?style=for-the-badge&logo=homebrew&logoColor=white" alt="Install with Homebrew" height="36"></a>
&nbsp;
<a href="https://editorio.crncevic.org"><img src="https://img.shields.io/badge/Website-editorio.crncevic.org-ff9800?style=for-the-badge" alt="Website" height="36"></a>

[![CI](https://github.com/crnc3vic/editorio/actions/workflows/ci.yml/badge.svg)](https://github.com/crnc3vic/editorio/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey?logo=apple)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)
![Rust](https://img.shields.io/badge/Rust-core-000000?logo=rust&logoColor=white)

[Features](#features) •
[Install](#install) •
[Shortcuts](#keyboard-shortcuts) •
[Build](#build-from-source) •
[Contributing](#contributing)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png">
  <img src="docs/screenshots/hero-dark.png" alt="Editorio showing Markdown source and its rendered preview side by side" width="100%">
</picture>

</div>

## About

Editorio opens a Markdown file the way you want to read it: rendered, in a fraction of a second. Press `⌘U` and you are editing the source. It also handles code, logs and plain text, including files that are hundreds of megabytes large.

It is built with AppKit and a Rust core, so it starts instantly, scrolls smoothly and feels at home on your Mac. Editorio is the first of a family of free, community-built Mac apps for working with text.

## Features

- **Markdown first:** rendered preview by default, source with `⌘U`, or both side by side with synced scrolling
- **Write from the preview:** click a word and type, and the source opens at that place. Tick tasks and follow links right there
- **GitHub Flavored Markdown:** tables, task lists, alerts, front matter, HTML, code blocks and images
- **Format as you type:** bold, headings, lists and links from the Format menu. Paste an address over a word to link it
- **Plugins:** three come with the app, and you [write your own](Editorio/Editorio/Resources/Guides/PluginGuide.md) in a few lines of Lua. They run in a sandbox inside the Rust core
- **Folders:** open one and get its files, Quick Open, live search in all files and an outline of the document
- **Take it along:** copy with formatting, export as one HTML page or as PDF
- **Code editing:** syntax highlighting, line numbers, comment toggling, bracket pairing, select next occurrence
- **Huge files:** a memory-mapped editor and Rust core open multi-hundred-megabyte files without freezing
- **Themes:** Heather in light and dark, plus Velvet, Nord, Dracula, Solarized, Gruvbox, One Dark, Monokai and GitHub Light
- **Never lose work:** autosave, session restore and crash recovery. Changes by other apps show up at once
- **Private by design:** no account, no tracking, no analytics

See all [screenshots](docs/SCREENSHOTS.md).

## Install

### Homebrew

```sh
brew trust --cask crnc3vic/tap/editorio
brew install --cask crnc3vic/tap/editorio
```

Homebrew 7 asks you to trust a tap that is not official, so the first line comes once. After that `brew upgrade --cask editorio` keeps the app current. This build is signed with an Apple Developer ID and notarized by Apple, so it opens without a Gatekeeper warning. It does not update itself: Homebrew does that.

### Mac App Store

<a href="https://apps.apple.com/app/editorio/id6759334075"><img src="https://img.shields.io/badge/Download_on_the-Mac_App_Store-0D96F6?style=for-the-badge&logo=apple&logoColor=white" alt="Download on the Mac App Store" height="36"></a>

Editorio is free on the [Mac App Store](https://apps.apple.com/app/editorio/id6759334075) and updates automatically.

Both channels install the same app at `/Applications/Editorio.app`, so pick one. To move from the Mac App Store to Homebrew, delete the App Store copy first.

Editorio requires macOS 14 Sonoma or later and runs natively on Apple silicon and Intel Macs.

Prefer to build it yourself? See [Build from source](#build-from-source).

## Keyboard shortcuts

| Action | Shortcut | | Action | Shortcut |
| --- | --- | --- | --- | --- |
| Toggle preview and source | `⌘U` | | Quick Open | `⌘P` |
| Side by side | `⌘\` | | Command palette | `⇧⌘P` |
| New tab | `⌘T` | | Open folder | `⌃⌘O` |
| Find | `⌘F` | | Search in folder | `⇧⌘F` |
| Find and replace | `⌥⌘F` | | Go to line | `⌃G` |
| Toggle sidebar | `⌃⌘S` | | Distraction-free mode | `⇧⌘D` |
| Bold, italic, link | `⌘B` `⌘I` `⌘K` | | Toggle comment | `⌘/` |
| Select next occurrence | `⌘D` | | Zoom in, out, reset | `⌘+` `⌘-` `⌘0` |

[All shortcuts](Editorio/Editorio/Resources/Guides/Shortcuts.md)

## Build from source

You need macOS 14 or later, Xcode 15 or later and [Rust](https://rustup.rs).

```bash
git clone https://github.com/crnc3vic/editorio.git
cd editorio

# Build the Rust core as a universal static library
rustup target add aarch64-apple-darwin x86_64-apple-darwin
./EditorioCore/build.sh

open Editorio/Editorio.xcodeproj
```

Select the **Editorio** scheme and press `⌘R`. The project has no development team set, so pick your own team or *Sign to Run Locally* under Signing & Capabilities.

<details>
<summary><b>Command line build and tests</b></summary>

```bash
# Build
xcodebuild -project Editorio/Editorio.xcodeproj -scheme Editorio \
  -configuration Debug -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build

# App tests
xcodebuild -project Editorio/Editorio.xcodeproj -scheme Editorio \
  -configuration Debug -destination 'platform=macOS' test

# Rust core tests
cd EditorioCore && cargo test
```

</details>

<details>
<summary><b>How the code is organized</b></summary>

```
.
├── Editorio/              macOS app
│   ├── Editorio.xcodeproj
│   ├── Editorio/          app sources (App, Core, Document, Models, Services, Views, Resources)
│   └── EditorioTests/     unit, regression and performance tests
├── EditorioCore/          Rust library: storage, parsing, highlighting, viewport logic
├── EditorioCoreFFI/       Swift package wrapping the Rust library
├── MetalTextEngine/       experimental GPU text renderer (not used by the app yet)
├── docs/                  design notes, screenshots and brand assets
└── scripts/               build and maintenance scripts
```

The app is written in Swift with AppKit and TextKit 2. Performance-critical work (text storage, Markdown parsing, syntax highlighting) runs in `EditorioCore`, a Rust library linked through a small C interface in `EditorioCoreFFI`.

</details>

Have an idea? [Open a feature request](https://github.com/crnc3vic/editorio/issues/new?template=feature_request.yml).

## Contributing

Contributions are welcome, from bug reports and typo fixes to new features.

- Read the [contributing guide](CONTRIBUTING.md) to get set up
- Pick up an issue labelled [good first issue](https://github.com/crnc3vic/editorio/labels/good%20first%20issue)
- Report bugs with the [bug report form](https://github.com/crnc3vic/editorio/issues/new?template=bug_report.yml)

Please follow the [Code of Conduct](CODE_OF_CONDUCT.md), and report security issues privately as described in [SECURITY.md](SECURITY.md).

## Support

Editorio is free and always will be. If you find it useful:

- Star the repository so more people find it
- Rate it on the [Mac App Store](https://apps.apple.com/app/editorio/id6759334075)
- [Buy the maintainer a coffee](https://buymeacoffee.com/lovrecrncevic)

## License

Editorio is released under the [MIT License](LICENSE). Third-party libraries and theme palettes are credited in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

# Contributing to Editorio

Thanks for your interest in contributing to Editorio.

## Ways to help

- **Report a bug** with the [bug report form](https://github.com/crnc3vic/editorio/issues/new?template=bug_report.yml)
- **Suggest a feature** with the [feature request form](https://github.com/crnc3vic/editorio/issues/new?template=feature_request.yml)
- **Fix something**: issues labelled `good first issue` and `help wanted` are a great start
- **Improve docs**, translations, themes or test coverage

For anything bigger than a small fix, please open an issue first so we can agree on the approach before you spend time on it.

## Getting set up

1. Install Xcode 15 or later and Rust via [rustup](https://rustup.rs)
2. Fork and clone the repo
3. Build the Rust core once (and again whenever you change `EditorioCore/`):
   ```bash
   rustup target add aarch64-apple-darwin x86_64-apple-darwin
   ./EditorioCore/build.sh
   ```
4. Open `Editorio/Editorio.xcodeproj`, pick the **Editorio** scheme, set your own signing team (or *Sign to Run Locally*) and press `⌘R`

Please don't commit your signing team. Before committing, reset it with `git checkout -- Editorio/Editorio.xcodeproj/project.pbxproj` or stage only your source changes.

## Running tests

```bash
# Swift tests: hermetic, no network, no modal dialogs
xcodebuild -project Editorio/Editorio.xcodeproj -scheme Editorio \
  -configuration Debug -destination 'platform=macOS' test

# Rust tests
cd EditorioCore && cargo test
```

[`scripts/vm-tests/`](scripts/vm-tests/README.md) drives the built app in a macOS VM as a user does. Run the rows for the feature you changed, for example `--rows find replace`.

Add or update tests with every behavior change. Bug fixes should come with a test that fails before the fix.

### Markdown test files

[`test-files/`](test-files/README.md) holds Markdown files for every edge case: all writing systems, Unicode, Markdown, old encodings, damaged bytes, huge files and strange names. Both test suites run on them. The files over 200 KB are not in git, and the tests skip them until you make them:

```bash
python3 test-files/generate.py
```

Its README says which files to open for each feature, and how to add one. Add a file when you fix a bug that a new kind of file shows.

## Code style

- **Swift:** follow the existing style. The [SwiftLint](https://github.com/realm/SwiftLint) configuration is in `.swiftlint.yml`.
- **Rust:** keep `cargo fmt` and `cargo clippy` clean.
- No new third-party dependencies without discussing it in an issue first.

## Engineering standards

1. **Keep the main thread free.** UI work happens on the main thread; parsing, rendering, highlighting and file I/O do not.
2. **Measure performance changes.** For any change near file open, mode toggle or scrolling, include before and after numbers in the pull request.
3. **Be careful with large-file handling.** The logic that picks between the regular and large-file editors has regressed before. Add a test for any change to it.
4. **Change both sides of the Rust boundary together.** `EditorioCore/src/ffi.rs`, `EditorioCore/include/` and `EditorioCoreFFI/Sources/` move in one change, and both test suites must pass.
5. **Don't edit version numbers.** Versions in `Info.plist` are set by the maintainers at release time.

## File size limits

Sizes are counted in code lines, without blank and comment lines.

| Kind | Target | Needs justification | Hard limit |
| --- | --- | --- | --- |
| Swift view or view controller | up to 300 | 301 to 400 | over 400 |
| Swift service, model or manager | up to 200 | 201 to 300 | over 300 |
| Rust module | up to 400 | 401 to 600 | over 600 |
| Function body | up to 50 | 51 to 80 | over 80 |

Some older files are already over their limit. They may not grow: if you add lines to one, move at least as many lines out of it in the same change, for example into a component in `Views/Components/`, a small utility or a sibling Rust module.

The optional pre-commit hook checks this for you:

```bash
git config core.hooksPath .githooks
```

## Commits and pull requests

- Use [Conventional Commits](https://www.conventionalcommits.org): `fix(minimap): …`, `feat(split): …`, `docs: …`
- One logical change per PR, with a clear description and screenshots for UI changes
- Make sure the build and tests pass
- Be patient and kind in review

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).

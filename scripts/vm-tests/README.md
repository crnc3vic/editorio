# VM tests

These tests drive a built Editorio in a macOS VM as a user does: with the mouse, the wheel, the
keyboard and the menus. They read the result back through the accessibility tree, the bytes of the
saved file, the pasteboard and the pixels on the screen. The app never starts on your own Mac.

## You need

- A Mac with Apple silicon, Xcode, Python 3.8 or later and [Tart](https://tart.run) (`brew install cirruslabs/cli/tart`).
- A Tart image with macOS 14 or later that logs in to the desktop by itself and has Tart's guest agent. For example:
  `tart clone ghcr.io/cirruslabs/macos-sequoia-base:latest editorio-test-image`
- In that image, the guest agent (`tart-guest-agent`) with the **Accessibility** and **Screen & System Audio Recording**
  rights, in System Settings > Privacy & Security. Start the image once with `tart run`, look there, turn both on when
  they are off. Then run `tart exec editorio-test-image screencapture -x /tmp/a.png`: macOS asks whether
  `tart-guest-agent` may access the screen directly. Answer it, and shut the VM down. Every clone has the answers then.
  macOS asks again after about a month. The tool stops when it sees the question, and never answers it.
- About 15 GB of free disk. macOS runs two macOS VMs at a time.

## Run

```bash
./EditorioCore/build.sh
xcodebuild -project Editorio/Editorio.xcodeproj -scheme Editorio -configuration Release \
  -derivedDataPath build/DerivedData build

python3 test-files/generate.py
python3 scripts/vm-tests/run.py --image editorio-test-image \
  --app build/DerivedData/Build/Products/Release/Editorio.app
```

The tool clones the image, copies the app and the test files in, runs every row, and deletes the clone. It makes one row
for each file in `test-files/manifest.json`. A full run takes about two hours, so run the rows for your change while you
work. The results go to `build/vm-tests/`: `results.md` with one line per row, `results.json`, and a picture
of the screen at the end of each row in `pictures/`.

| Option | Effect |
| --- | --- |
| `--list` | shows all rows and what each one demands |
| `--rows 'find*' caret` | runs rows by id or by area; `*` stands for any text |
| `--skip minimap` | leaves rows out, by id or by area |
| `--files FOLDER` | other test files; the folder needs a `manifest.json` like the one in `test-files/` |
| `--keep` | leaves the VM running, and prints its name |
| `--vm NAME` | runs in a VM that `--keep` left; without `--app` it uses the app that is there |
| `--no-pictures` | takes no picture of the screen: rows that look at pixels are skipped, and the rows for files check only the text and the saved bytes |
| `--out FOLDER` | another place for the results |
| `VM_TEST_IMAGE` | the image, instead of `--image` |

The exit code is 0 when every row passed.

## Results

- **PASS**: the state that the row demands was there.
- **FAIL**: it was not, in two tries. The line says what was seen.
- **FLAKY**: the two tries differ. That is a fault too, in the app or in the row.
- **SKIP**: the VM or the folder of files lacks something, such as an input method.
- **ERROR**: the row or the VM failed, so it says nothing about the app.

A crash of Editorio during a row makes it a FAIL.

## Write a row

A row is a Python function in `rows/`. It starts on a Mac on which Editorio never ran, with fresh copies of the files.

```python
@row("find", "Escape closes the find bar and the keyboard is in the text again")
def find_close(app):
    app.note("alpha\n")                 # a small file, open in the source
    app.key("cmd+f")
    app.key("escape")
    app.type("X")
    wait("the key in the text", lambda: "X" in app.source().read(), 5)
```

- `kit.py` holds what a user can do (`click`, `drag`, `wheel`, `key`, `type`, `menu`) and see (`source`, `preview`,
  `disk`, `pixels`, `copied`). `driver.swift` is the program in the VM that does it.
- Check a state. The picture is evidence for the reader, never the check.
- Wait with `wait(what, probe, limit)`. A fixed pause is right only when the row is about something that must *not* happen.
- `@each(cases, area, must)` makes one row per case, for example one per file or per script.
- Work on one row with `--keep` and then `--vm NAME --rows my-row`: that takes seconds.

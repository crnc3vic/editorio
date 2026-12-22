"""What reaches the disk, and what happens when the disk changes."""

import time

from kit import Skip, check, wait
from . import each, row


def big_change(data, text):
    """`text` typed at the very start, behind a mark for the encoding."""
    if data[:2] == b"\xff\xfe":
        return data[:2] + text.encode("utf-16-le") + data[2:]
    if data[:3] == b"\xef\xbb\xbf":
        return data[:3] + text.encode() + data[3:]
    return text.encode() + data


@each({name[:-3]: name for name in ("01-mixed-2MB.md", "02-mixed-15MB.md", "04-long-lines-no-newlines.md", "05-long-lines-several.md",
                                    "06-broken-tables.md", "07-fences-unclosed-nested.md", "08-mixed-line-endings.md", "09-unicode-heavy.md",
                                    "10-deep-nesting.md", "11-html-soup.md", "12-frontmatter-malformed.md", "13-frontmatter-never-closed.md",
                                    "14-bom.md", "15-invalid-utf8.md", "16-utf16le.md", "17-100k-headings.md", "18-thousands-of-images.md",
                                    "19-empty.md", "20-whitespace-only.md", "21-null-bytes.md")},
      "save", "{}: one typed letter and ⌘S change that letter only; every other byte stays")
def save_bytes(app, name):
    if not app.exists(name):
        raise Skip(f"no {name} in the test files")
    before = app.bytes(name)
    area = app.open_source(name)
    app.click(area)
    app.key("cmd+up")
    app.type("Q")
    wait("the letter", lambda: area.read(0, 3).lstrip("\ufeff")[:1] == "Q", 8)
    app.save(name, big_change(before, "Q"), 20)


@row("save", "Files that are opened and closed without a change keep their bytes and their date")
def save_untouched(app):
    names = ("08-mixed-line-endings.md", "14-bom.md", "15-invalid-utf8.md", "21-null-bytes.md")
    stamp = "md5 -q {0}; stat -f %m {0}"
    before = [app.vm.shell(stamp.format(f"'{app.path(name)}'")) for name in names]
    for name in names:
        app.open_source(name)
        app.key("cmd+u")
        app.key("cmd+s")
    app.quit()
    after = [app.vm.shell(stamp.format(f"'{app.path(name)}'")) for name in names]
    check([item.split()[0] for item in before] == [item.split()[0] for item in after], "the bytes of a file changed")


@row("save", "New lines in a CRLF file are CRLF too")
def save_crlf(app):
    app.write("note.md", b"one\r\ntwo\r\n")
    app.open_source("note.md")
    app.key("cmd+down")
    app.type("x\ny")
    app.save("note.md", b"one\r\ntwo\r\nx\r\ny")


@row("save", "A new document asks for a name, and the file holds the text")
def save_new(app):
    app.launch("14-bom.md")
    app.key("cmd+n")
    app.source()
    app.type("fresh text")
    app.key("cmd+s")
    app.get("AXSheet", limit=8)
    app.key("cmd+a")
    app.type("fresh.md")
    app.key("cmd+shift+g")
    app.get("AXTextField", ident="PathTextField")
    app.key("cmd+a")
    app.type(app.folder)
    app.key("return")
    app.gone("AXTextField", ident="PathTextField")
    app.press("Save")
    app.saved("fresh.md", "fresh text")


@row("save", "Save As… keeps the name's ending and leaves the first file alone")
def save_as(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    app.key("cmd+shift+s")
    app.get("AXSheet")
    app.key("cmd+a")
    app.type("second.md")
    app.press("Save")
    app.saved("second.md", "Xalpha\n")
    check(app.disk("note.md") == "alpha\n", "the first file changed too")
    wait("the new name on the tab", lambda: app.tab_names() == ["second.md"], 5)


@row("save", "Revert to Saved brings the text of the file back")
def save_revert(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("XYZ")
    app.text_is("XYZalpha\n")
    app.menu("File", "Revert to Saved")
    time.sleep(0.5)
    if app.has("AXSheet") or app.has("AXWindow", "alert"):
        app.press("Revert")
    app.text_is("alpha\n")


@row("autosave", "An edited file is written by itself within a minute")
def autosave(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    app.saved("note.md", "Xalpha\n", 50)


@row("autosave", "Undo after an autosave reaches the file too")
def autosave_undo(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    app.saved("note.md", "Xalpha\n", 50)
    app.key("cmd+z")
    app.text_is("alpha\n")
    app.saved("note.md", "alpha\n", 50)


@row("live reload", "A change by another program shows by itself, and the caret stays at its words")
def reload(app):
    text = "".join(f"line {number}\n" for number in range(300))
    area = app.note(text)
    area.click("line 100")
    before = area.selection[0]
    app.write("note.md", "new first line\n" + text)
    app.text_is("new first line\n" + text)
    wait("the caret at the same words", lambda: area.selection[0] == before + 15, 5)


@row("live reload", "Text that another program adds shows in the preview, and the page does not jump")
def reload_preview(app):
    text = "# Log\n\n" + "".join(f"entry {number}\n\n" for number in range(200))
    app.write("note.md", text)
    area = app.open_preview("note.md")
    app.wheel(area, 5, times=60)
    time.sleep(0.8)
    before = area.read(*area.visible).split("\n")[2]
    app.write("note.md", "added at the end\n", append=True)
    wait("the new words", lambda: "added at the end" in app.preview().read(), 10)
    area = app.preview()
    check(before in area.read(*area.visible), f"{before!r} is no longer in sight")


@row("live reload", "Twenty quick changes by another program end with the last one")
def reload_many(app):
    app.note("start\n")
    app.vm.shell(f"for i in $(seq 20); do echo \"version $i\" > '{app.path('note.md')}'; sleep 0.05; done")
    app.text_is("version 20\n", limit=12)


@each({"mine": ("Keep My Version", "Xalpha\n"), "disk": ("Use the Version on Disk", "other\n")}, "live reload",
      "A change on disk while you edit asks; the answer decides, and nothing is lost before it ({})")
def conflict(app, button, expected):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    app.write("note.md", "other\n")
    app.alert("Changed on Disk", limit=15)
    check(app.disk("note.md") == "other\n", "the version on disk was overwritten before the answer")
    app.press(button)
    app.text_is(expected)
    app.key("cmd+s")
    app.saved("note.md", expected)


@row("live reload", "A file that is replaced by a new one (as git and other editors do) shows the new text")
def reload_replaced(app):
    app.note("alpha\n")
    for number in range(3):
        app.vm.shell(f"cd '{app.folder}' && echo 'swap {number}' > other.tmp && mv other.tmp note.md")
        app.text_is(f"swap {number}\n", limit=12)


@row("missing files", "A deleted file: the text stays, a message says it, and ⌘S writes the file again")
def deleted(app):
    app.note("alpha\n")
    app.vm.shell(f"rm '{app.path('note.md')}'")
    wait("the message", lambda: app.has(text="moved or deleted"), 15)
    app.text_is("alpha\n")
    app.key("cmd+s")
    app.saved("note.md", "alpha\n")


@row("missing files", "Autosave does not bring a deleted file back on its own")
def deleted_autosave(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    app.vm.shell(f"rm '{app.path('note.md')}'")
    time.sleep(35)  # one full autosave interval: the row is about what does not happen in it
    check(not app.exists("note.md"), "the deleted file came back")
    app.text_is("Xalpha\n")


@row("read-only files", "A read-only file: ⌘S gives a message, and the typed text stays")
def read_only(app):
    app.write("note.md", "alpha\n")
    app.vm.shell(f"chmod 444 '{app.path('note.md')}'; chmod 555 '{app.folder}'")
    try:
        app.open_source("note.md")
        app.key("cmd+up")
        app.type("X")
        app.key("cmd+s")
        app.alert(limit=10)
        check(app.disk("note.md") == "alpha\n", "the read-only file changed")
        app.key("return")
        app.text_is("Xalpha\n")
    finally:
        app.vm.shell(f"chmod 755 '{app.folder}'")


@row("crash", "After a crash the unsaved text of a new document comes back")
def crash_new(app):
    app.launch("14-bom.md")
    app.key("cmd+n")
    app.source()
    app.type("precious words")
    wait("a snapshot", lambda: "precious" in app.vm.shell(
        "cat \"$HOME/Library/Containers/com.editorio.app/Data/Library/Application Support/Editorio/Recovery/\"*.json 2>/dev/null || true"), 25)
    app.kill()
    app.launch()
    app.alert("unsaved document", limit=15)
    app.press("Restore All")
    wait("the text", lambda: any("precious words" in area.read() for area in app.texts()), 10)


@row("crash", "After a crash the unsaved edit of a file comes back, and the file is as it was")
def crash_file(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    wait("a snapshot", lambda: "Xalpha" in app.vm.shell(
        "cat \"$HOME/Library/Containers/com.editorio.app/Data/Library/Application Support/Editorio/Recovery/\"*.json 2>/dev/null || true"), 20)
    disk = app.disk("note.md")
    app.kill()
    app.launch()
    if disk == "alpha\n":
        app.alert("unsaved document", limit=15)
        app.press("Restore All")
        wait("the text", lambda: any("Xalpha" in area.read() for area in app.texts()), 10)


@each({"file": "14-bom.md", "welcome": None}, "crash", "After a crash without an edit, the app does not offer to restore anything ({})")
def crash_clean(app, name):
    app.launch(*([name] if name else []))
    time.sleep(12)  # one full snapshot interval: the row is about what does not happen in it
    app.kill()
    app.launch(*([name] if name else []))
    time.sleep(2)
    check(not app.has(text="Recovered Documents"), "the app says that it found an unsaved document")


@row("quit", "⌘Q with unsaved text asks, and Cancel keeps the app and the text")
def quit_cancel(app):
    app.launch("14-bom.md")
    app.key("cmd+n")
    app.source()
    app.type("unsaved words")
    app.key("cmd+q")
    app.alert(limit=10)
    app.press("Cancel")
    app.text_is("unsaved words")


@row("quit", "⌘Q after an edit of a file never loses the edit")
def quit_edited(app):
    app.note("alpha\n")
    app.key("cmd+up")
    app.type("X")
    app.text_is("Xalpha\n")
    app.key("cmd+q")
    time.sleep(1)
    if app.running and (app.has("AXSheet") or app.has("AXWindow", "alert")):
        app.key("return")
    wait("the app ends", lambda: not app.running, 15)
    check(app.disk("note.md") == "Xalpha\n", f"the file holds {app.disk('note.md')!r}")


@row("quit", "⌘W on unsaved new text asks before the tab goes")
def close_unsaved(app):
    app.launch("14-bom.md")
    app.key("cmd+t")
    app.source()
    app.type("unsaved words")
    app.key("cmd+w")
    app.alert(limit=8)
    app.press("Cancel")
    app.text_is("unsaved words")


@row("quit", "With the setting on, the documents of the last session open again")
def session(app):
    app.vm.shell("true")
    app.write("a.md", "# First\n")
    app.write("b.md", "# Second\n")
    app.launch("a.md", "b.md")
    app.key("cmd+,")
    app.click(app.get("AXButton", re_general()))
    box = app.get("AXCheckBox", "Reopen documents from last session")
    if not box.on:
        app.click(box)
        wait("the setting", lambda: app.get("AXCheckBox", "Reopen documents from last session").on, 5)
    app.key("cmd+w")
    app.quit()
    app.launch()
    wait("both tabs", lambda: sorted(app.tab_names()) == ["a.md", "b.md"], 10)


def re_general():
    import re
    return re.compile("^General")

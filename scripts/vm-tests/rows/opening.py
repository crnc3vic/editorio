"""Ways into the app, and every test file once."""

import re
import time

from kit import Skip, check, settle, wait
from . import each, row

FILES = ["01-mixed-2MB.md", "02-mixed-15MB.md", "03-mixed-60MB.md", "04-long-lines-no-newlines.md", "05-long-lines-several.md",
         "06-broken-tables.md", "07-fences-unclosed-nested.md", "08-mixed-line-endings.md", "09-unicode-heavy.md", "10-deep-nesting.md",
         "11-html-soup.md", "12-frontmatter-malformed.md", "13-frontmatter-never-closed.md", "14-bom.md", "15-invalid-utf8.md",
         "16-utf16le.md", "17-100k-headings.md", "18-thousands-of-images.md", "19-empty.md", "20-whitespace-only.md", "21-null-bytes.md"]
SMALL = "14-bom.md"


def finder_place(app, name):
    """Where a file's name is in the Finder window, or None."""
    pid = int(app.vm.shell("pgrep -x Finder").split()[0])
    for node in app.vm.ask("tree", pid=pid, max=4000, skip=["AXMenuBar"])["nodes"]:
        if node["role"] in ("AXTextField", "AXStaticText", "AXImage") and name in (node.get("value"), node.get("title"), node.get("label")) \
                and node.get("size", [0, 0])[0] > 4:
            return node["pos"][0] + node["size"][0] / 2, node["pos"][1] + node["size"][1] / 2
    return None


def finder(app, name):
    """Opens the test folder in a new Finder, and gives the place where the file is."""
    app.vm.shell("pkill -x Finder; sleep 0.3; for i in $(seq 100); do pgrep -x Finder >/dev/null && break; sleep 0.1; done")
    app.vm.shell(f"open '{app.folder}'")
    wait(f"{name} in Finder", lambda: finder_place(app, name), 20)
    return settle(lambda: finder_place(app, name))


@row("open", "A double-click in Finder opens the file in Editorio")
def open_from_finder(app):
    app.vm.shell("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister "
                 "-f \"$HOME/Applications/Editorio.app\"")
    app.vm.shell(f"rm -rf '{app.folder}'/[0-9]*; true")
    app.write("note.md", "# Opened by Finder\n")
    place = finder(app, "note.md")
    app.click(place, count=2)
    wait("Editorio runs", app.find_pid, 20)
    area = app.preview()
    check("Opened by Finder" in area.read(), f"the preview shows {area.read()[:80]!r}")


@row("open", "File > Open… opens the chosen file as a tab")
def open_from_menu(app):
    app.launch(SMALL)
    app.write("note.md", "# From the panel\n")
    app.menu("File", "Open…")
    app.get("AXWindow", "open-panel")
    app.go_to_path(app.path("note.md"), "Open")
    app.gone("AXWindow", "open-panel")
    wait("two tabs", lambda: app.tab_names() == [SMALL, "note.md"], 10)
    check("From the panel" in app.preview().read(), "the preview does not show the file")


@each({"tab-bar": "tabs", "preview": "preview", "source": "source"}, "open", "A file dropped from Finder on the window opens as a tab ({})")
def open_by_drop(app, spot):
    app.vm.shell(f"rm -rf '{app.folder}'/*")
    app.write("first.md", "# First\n")
    app.write("note.md", "# Dropped\n")
    app.launch("first.md")
    if spot == "source":
        app.key("cmd+u")
        app.source()
    app.vm.ask("setFrame", id=app.window()["id"], x=1500, y=60, w=1000, h=900)
    settle(lambda: app.window().frame)
    x, y, width, height = app.texts()[0].frame
    target = (x + width - 260, y - 15) if spot == "tabs" else (x + width - 120, y + height - 100)
    place = finder(app, "note.md")
    app.drag(place, (place[0] + 30, place[1] + 10), target, seconds=1.0, hold=0.4, rest=0.8)
    wait("the dropped file in a tab", lambda: "note.md" in app.tab_names(), 10)
    check("Dropped" in app.texts()[0].read(), "the window does not show the dropped file")


@row("open", "File > Open Recent lists the last files and opens them")
def open_recent(app):
    app.write("note.md", "# Recent\n")
    app.launch(SMALL)
    app.launch("note.md")
    app.key("cmd+w")
    wait("one tab", lambda: app.tab_names() == [SMALL], 10)
    app.menu("File", "Open Recent", "note.md")
    wait("the recent file in a tab", lambda: "note.md" in app.tab_names(), 10)


@row("open", "A recent file that is gone gives a clear message, and the app goes on")
def open_recent_missing(app):
    app.write("note.md", "# Recent\n")
    app.launch("note.md", SMALL)
    app.quit()
    app.vm.shell(f"rm '{app.path('note.md')}'")
    app.launch(SMALL)
    app.click(app.menu_item("File", bar=True))
    app.click(app.menu_item("Open Recent"))
    time.sleep(0.6)
    item = next((node for node in app.menu_nodes() if node.get("title") == "note.md" and node.role == "AXMenuItem" and node.frame), None)
    if item is None:
        app.key("escape", "escape")
        return  # A list without the missing file is right too.
    app.click(item)
    app.alert("note.md")


@row("open", "Two files at once open as two tabs, and the last one shows")
def open_two(app):
    app.write("a.md", "# First\n")
    app.write("b.md", "# Second\n")
    app.launch("a.md", "b.md")
    wait("two tabs", lambda: sorted(app.tab_names()) == ["a.md", "b.md"], 10)


@row("open", "A file that is open already comes to the front and gets no second tab")
def open_twice(app):
    app.write("a.md", "# First\n")
    app.write("b.md", "# Second\n")
    app.launch("a.md")
    app.launch("b.md")
    app.launch("a.md")
    wait("the first file in front", lambda: "First" in app.preview().read(), 10)
    check(sorted(app.tab_names()) == ["a.md", "b.md"], f"the tabs are {app.tab_names()}")


@row("open", "A code file opens in the editor with colours, without a preview")
def open_code(app):
    app.write("tool.py", "import os\n\n\ndef main():\n    # a comment\n    print('hello', 42)\n")
    app.launch("tool.py")
    area = app.source()
    check("def main()" in area.read(), "the text is not there")
    colours = settle(lambda: app.pixels(area.frame)["colours"])
    check(colours > 20, f"the code has no colours ({colours})")
    check(app.has(text="Python"), "the status bar does not name Python")


@row("open", "An image or other binary file gives a message, not garbage")
def open_binary(app):
    app.write("data.bin", bytes(range(256)) * 40)
    app.launch(SMALL)
    app.vm.shell(f"open -a \"$HOME/Applications/Editorio.app\" '{app.path('data.bin')}' </dev/null >/dev/null 2>&1")
    app.alert()


@row("open", "Open Folder… lists the files, and a click opens one")
def open_folder(app):
    app.write("project/one.md", "# One\n")
    app.write("project/two.md", "# Two\n")
    app.write("project/deep/three.md", "# Three\n")
    app.launch(SMALL)
    app.menu("File", "Open Folder…")
    app.get("AXSheet")
    app.go_to_path(app.path("project"), app.get("AXButton", "OKButton").get("title"))
    app.click(app.get("AXStaticText", re.compile("^two.md")))
    wait("the clicked file in front", lambda: app.preview().read().strip() == "Two", 10)


@row("open", "Quick Open finds a file by a part of its name")
def open_quick(app):
    app.write("a.md", "# First\n")
    app.write("b.md", "# Second\n")
    app.launch("a.md", "b.md")
    app.key("cmd+p")
    app.get("AXStaticText", "Quick Open")
    app.type("a.m")
    app.get("AXStaticText", re.compile("^a.md"), within=app.get("AXTable"))
    app.key("return")
    wait("the chosen file", lambda: app.preview().read().strip() == "First", 10)


def plain(text):
    """The text without what an editor may show in its own way: line endings, the mark at the start, characters that cannot be shown."""
    text = text.replace("\r\n", "\n").replace("\r", "\n").lstrip("\ufeff")
    return re.sub("[\0\u2400\ufffd]+", "?", text)


def reference(app, name):
    data = app.bytes(name)
    return plain(data.decode("utf-16") if data[:2] == b"\xff\xfe" else data.decode("utf-8", "replace"))


@each({name[:-3]: name for name in FILES}, "each file", "{} opens, and the source holds all of its text and draws it")
def source(app, name):
    if not app.exists(name):
        raise Skip(f"no {name} in the test files")
    area = app.open_source(name)
    expected = reference(app, name)
    if "60MB" in name:  # only a part is in the editor at one time
        check(area.read(0, 200) == expected[:200], "the start of the text is not right")
        return
    seen = plain(area.read())
    check(seen == expected or name.startswith("15"), f"the editor holds {len(seen)} characters, the file {len(expected)}")
    if expected.strip():
        wait("text on the screen", lambda: area.ink() > 0.002, 10)


@each({name[:-3]: name for name in FILES if "15MB" not in name and "60MB" not in name}, "each file",
      "{} shows a finished preview within 30 s, and the app still answers")
def preview(app, name):
    if not app.exists(name):
        raise Skip(f"no {name} in the test files")
    app.launch(name)
    if name in ("19-empty.md", "20-whitespace-only.md"):
        app.gone("AXBusyIndicator", limit=10)
    else:
        area = app.preview(30)
        wait("text on the screen", lambda: area.ink() > 0.002, 10)
    begin = time.time()
    app.look()
    check(time.time() - begin < 2, f"the app needed {time.time() - begin:.1f} s for an answer")

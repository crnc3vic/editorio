"""Ways into the app, and every test file once."""

import re
import time

from kit import check, settle, wait
from . import each, row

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
    app.vm.shell(f"rm -rf '{app.folder}'/*; true")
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
    app.open_menu("File", "Open Recent")
    app.move([node for node in app.menu_nodes() if node.get("title") == "Open Recent" and node.role == "AXMenuItem" and node.frame][-1])
    time.sleep(0.6)
    if not any(node.get("title") == "note.md" and node.role == "AXMenuItem" and node.frame and node.frame[2] > 0 for node in app.menu_nodes()):
        return app.key("escape", "escape")  # a list without the missing file is right too
    app.click(app.menu_item("note.md"))
    app.alert("note.md")


@row("open", "Each item is once in the File menu")
def open_menu_once(app):
    app.launch(SMALL)
    app.open_menu("File", "Save")
    titles = [node["title"] for node in app.menu_nodes() if node.role == "AXMenuItem" and node.get("title") and node.frame and node.frame[2] > 0]
    twice = sorted({title for title in titles if titles.count(title) > 1})
    app.key("escape")
    check("Save" in titles and not twice, f"twice in the menu: {twice}")

@row("open", "Two files at once open as two tabs, and the last one shows")
def open_two(app):
    app.write("a.md", "# First\n")
    app.write("b.md", "# Second\n")
    app.launch("a.md", "b.md")
    wait("two tabs", lambda: sorted(app.tab_names()) == ["a.md", "b.md"], 10)
    wait("the last file in front", lambda: "Second" in app.preview().read(), 10)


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
    wait("a colour on the keyword", lambda: app.pixels(area.bounds(area.find("import"), 6))["vivid"] > 0.02, 5)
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

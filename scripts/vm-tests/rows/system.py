"""First start, help, plugins, VoiceOver and the use of the Mac."""

import re
import time

from kit import check, wait
from . import each, row


@row("first start", "The first start shows the Welcome page without a question, and the second one does not")
def welcome(app):
    app.launch()
    area = app.preview()
    check(area.read().startswith("Welcome to Editorio"), "the Welcome page is not there")
    check(len(app.windows()) == 1, f"there are {len(app.windows())} windows")
    app.quit()
    app.launch(wait_window=False)
    time.sleep(3)
    check(not any("Welcome" in node.text for node in app.windows()), "the Welcome page came again")


@row("first start", "The box on the Welcome page ticks, and ⌘Q does not ask to save")
def welcome_try(app):
    app.launch()
    area = app.preview()
    app.click(area.place(area.find("☐")))
    wait("the tick", lambda: app.preview().read().count("☐") == 4, 5)
    app.quit()


@row("first start", "The links on the Welcome page open the guides")
def welcome_links(app):
    app.launch()
    area = app.preview()
    app.click(area.spot("all of them"))
    wait("the shortcuts", lambda: "Keyboard Shortcuts" in app.tab_names(), 8)


@row("help", "The Help menu opens each guide")
def help_menu(app):
    app.launch("14-bom.md")
    for title in ("Welcome to Editorio", "Keyboard Shortcuts", "Plugin Guide"):
        app.menu("Help", title)
        wait(title, lambda: title in app.tab_names(), 8)
        app.preview()


@row("help", "About shows the version")
def about(app):
    app.launch("14-bom.md")
    app.menu("Editorio", "About Editorio")
    version = app.vm.shell("defaults read \"$HOME/Applications/Editorio.app/Contents/Info\" CFBundleShortVersionString").strip()
    app.get(text=version, limit=8)


@row("help", "Every shortcut of the Shortcuts guide is in the menus")
def shortcuts_guide(app):
    app.launch("14-bom.md")
    app.click(app.menu_item("File", bar=True))
    app.key("escape", "escape")
    titles = {node.get("title") for node in app.menu_nodes() if node.role == "AXMenuItem"}
    guide = app.vm.shell("cat \"$HOME/Applications/Editorio.app/Contents/Resources/Guides/Shortcuts.md\"")
    names = [line.split("|")[1].strip() for line in guide.split("\n") if line.startswith("| ") and "---" not in line and "Action" not in line]
    check(len(names) > 30, "the guide has no table")
    missing = [name for name in names if name not in titles and name.replace("Hide", "Show") not in titles and name.replace("Show", "Hide") not in titles]
    check(not missing, f"not in the menus: {missing}")


def turn_on(app, name):
    app.key("cmd+,")
    app.click(app.get("AXButton", re.compile("^Plugins")))
    switch = wait(f"the switch of {name}", lambda: next((node for node in app.look() if f"Turn on {name}" in node.text), None), 8)
    if not switch.on:
        app.click(switch)
    wait("the plugin on", lambda: next(node for node in app.look() if f"Turn on {name}" in node.text).on, 8)
    app.key("cmd+w")


@row("plugins", "Text Tools: turn it on, sort lines by its command, and undo")
def plugin_text_tools(app):
    app.note("pear\napple\nmelon\n")
    turn_on(app, "Text Tools")
    app.menu("Plugins", "Text Tools")
    item = wait("a sort command", lambda: next((node for node in app.menu_nodes() if node.role == "AXMenuItem" and "Sort" in node.get("title", "")
                                                and node.frame and node.frame[2] > 0), None), 5)
    app.click(item)
    wait("the sorted lines", lambda: app.source().read().strip() == "apple\nmelon\npear", 8)
    app.click(app.source())
    app.key("cmd+z")
    app.text_is("pear\napple\nmelon\n")


@row("plugins", "Markdown Tools: insert a table of contents")
def plugin_contents(app):
    app.note("\n# One\n\n## Two\n")
    turn_on(app, "Markdown Tools")
    app.click(app.source())
    app.key("cmd+up")
    app.menu("Plugins", "Markdown Tools")
    app.click(wait("the command", lambda: next((node for node in app.menu_nodes() if node.role == "AXMenuItem"
                                                and re.search("[Cc]ontents", node.get("title", "")) and node.frame and node.frame[2] > 0), None), 5))
    wait("the links", lambda: "(#two)" in app.source().read(), 8)


@row("plugins", "Writing Goal shows its text in the status bar")
def plugin_goal(app):
    app.note("one two three\n")
    turn_on(app, "Writing Goal")
    app.menu("Plugins", "Writing Goal", "Set Writing Goal…")
    field = app.get("AXTextField", "500")
    app.click(field)
    app.key("cmd+a")
    app.type("10")
    app.key("return")
    app.get("AXStaticText", "3 of 10 words", limit=8)
    app.click(app.source())
    app.key("cmd+down")
    app.type("four")
    app.get("AXStaticText", "4 of 10 words", limit=8)


@row("voiceover", "Every button and field that shows has a name")
def names(app):
    app.note("# Title\n")
    app.key("cmd+opt+f")
    app.get("AXTextField", "EditorioFindBar.ReplaceField")
    nameless = []
    for node in app.look():
        if node.role in ("AXButton", "AXCheckBox", "AXTextField", "AXPopUpButton", "AXRadioButton", "AXTextArea") and node.frame and node.frame[2] > 4:
            words = [node.get(key) for key in ("title", "label", "help")] + [node.get("subrole") if node.get("subrole") != "AXSearchField" else None]
            if not any(words):
                nameless.append(f"{node.role} {node.text!r} at {[round(part) for part in node.frame]}")
    check(not nameless, f"without a name: {nameless}")


@each({"small": "note.md", "2MB": "01-mixed-2MB.md", "60MB": "03-mixed-60MB.md"}, "voiceover", "The text areas say what they are ({})")
def text_names(app, name):
    app.write("note.md", "# Title\n")
    unnamed = []
    app.launch(name)
    if "60MB" not in name:
        area = app.preview()
        if not area.node.get("label") and not area.node.get("title"):
            unnamed.append("the preview")
        app.key("cmd+u")
    area = app.source()
    if not area.node.get("label") and not area.node.get("title"):
        unnamed.append("the source editor")
    check(not unnamed, f"without a name: {unnamed}")


@row("voiceover", "The tabs and the Source and Preview switch are buttons that say which one is active")
def tab_roles(app):
    app.write("a.md", "# A\n")
    app.write("b.md", "# B\n")
    app.launch("a.md", "b.md")
    app.look()
    controls = [node for node in app.nodes if node.role in ("AXButton", "AXRadioButton", "AXTab") and re.search("a.md|b.md|Source|Preview", node.text)]
    check(len(controls) >= 4, f"only {len(controls)} of 4 are controls: VoiceOver reads the rest as plain text")


@row("voiceover", "The closed sidebar is not read out")
def hidden_sidebar(app):
    app.write("note.md", "# Title\n")
    app.open_preview("note.md")
    left = [node.text for node in app.look() if node.role in ("AXButton", "AXRadioButton") and re.search("Files|Outline|Folder", node.text)]
    check(not left, f"VoiceOver still finds {left}")

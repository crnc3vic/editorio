"""Themes, zoom, window sizes and settings."""

import re

from kit import check, settle, wait
from . import each, row

THEMES = ["Heather Light", "Heather Dark", "dark", "light", "Nord", "Solarized Dark", "Solarized Light", "Velvet Dark", "Velvet Light"]


def settings(app, tab):
    app.key("cmd+,")
    app.get("AXWindow", "Preferences")
    app.click(app.get("AXButton", re.compile(f"^{tab}")))


def background(app):
    return app.pixels(app.texts()[0].frame)["common"]


def contrast(app):
    """The difference between the page and the strongest ink on it."""
    area = app.texts()[0]
    box = area.bounds(area.find("Title"), 5)
    x, y, w, h = box
    values = app.vm.ask("column", x=x + 3, y=y, h=max(8, h))["values"]
    return max(values) - min(values)


@each({name.lower().replace(" ", "-"): name for name in THEMES}, "themes", "The theme {} changes the page, and the text stays readable")
def theme(app, name):
    dark = name.lower().endswith("dark") or name == "Nord"
    app.vm.ask("appearance", dark=not dark)  # so that the page has to change
    app.write("note.md", "# Title\n\nsome text\n")
    app.open_preview("note.md")
    wait("the page before", lambda: (sum(background(app)) < 300) != dark, 8)
    settings(app, "Appearance")
    follow = app.get("AXCheckBox", "Follow System Appearance")
    if follow.on:
        app.click(follow)

    def card():
        found = [node for node in app.look() if node.role == "AXStaticText" and node.get("value") == name and node.frame[2] > 60]
        return found[0] if found else None
    first = app.get("AXStaticText", "Heather Light")
    area = next(item for item in app.nodes if item.role == "AXScrollArea" and app.inside(first, item))
    top, bottom = area.frame[1], area.frame[1] + area.frame[3]
    for _ in range(30):  # a card that is out of sight is not there at all
        node = card()
        if node and top < node.center[1] < bottom - 10:
            break
        app.wheel(area, 2)
    check(node, f"there is no card {name}")
    app.click((node.center[0], node.center[1] - 20 if node.center[1] - 20 > top else node.center[1]))
    wait("the choice", lambda: app.has("AXStaticText", f"Showing: \"{name}\""), 5)
    app.key("cmd+w")
    wait("the page in the new colour", lambda: (sum(background(app)) < 300) == dark, 8)
    check(contrast(app) > 80, f"the title is hard to read (contrast {contrast(app)} of 255)")


@row("themes", "The app follows the system from light to dark and back")
def dark_mode(app):
    app.write("note.md", "# Title\n\nsome text\n")
    app.open_preview("note.md")
    wait("a light page", lambda: sum(background(app)) > 600, 5)
    app.vm.ask("appearance", dark=True)
    wait("a dark page", lambda: sum(background(app)) < 300, 8)
    check(contrast(app) > 80, f"the title is hard to read (contrast {contrast(app)} of 255)")
    app.key("cmd+u")
    app.source()
    wait("a dark source", lambda: sum(background(app)) < 300, 5)
    app.vm.ask("appearance", dark=False)
    wait("a light page again", lambda: sum(background(app)) > 600, 8)


def zoom(app):
    return next(int(text[:-1]) for text in app.status() if re.fullmatch(r"\d+%", text))


@each({"preview": False, "source": True}, "zoom", "⌘=, ⌘- and ⌘0 change the size of the text and the number in the status bar ({})")
def zoom_keys(app, source):
    app.write("note.md", "# Title\n\nsome text\n")
    area = app.open_source("note.md") if source else app.open_preview("note.md")
    size = area.bounds(area.find("some"), 4)[2]
    app.key("cmd+=", "cmd+=", "cmd+=")
    wait("larger text", lambda: area.bounds(area.find("some"), 4)[2] > size * 1.1 and zoom(app) > 100, 5)
    app.key("cmd+0")
    wait("the usual size", lambda: abs(area.bounds(area.find("some"), 4)[2] - size) < 1 and zoom(app) == 100, 5)
    app.key("cmd+-", "cmd+-")
    wait("smaller text", lambda: area.bounds(area.find("some"), 4)[2] < size and zoom(app) < 100, 5)


@row("zoom", "The zoom buttons work, and the largest and smallest size do no harm")
def zoom_limits(app):
    app.write("note.md", "# Title\n\nsome text\n")
    app.open_preview("note.md")
    app.click(app.get("AXButton", "zoom in"))
    wait("more than 100%", lambda: zoom(app) > 100, 5)
    app.key("cmd+=", times=30)
    large = settle(lambda: zoom(app))
    check("some text" in app.preview().read(), "the text is gone")
    app.key("cmd+-", times=60)
    small = settle(lambda: zoom(app))
    check(small >= 10 and large <= 1000, f"the limits are {small}% and {large}%")
    wait("text on the screen", lambda: app.preview().ink() > 0, 5)


@row("zoom", "Zoom in the 2 MB preview keeps the place")
def zoom_place(app):
    area = app.open_preview("01-mixed-2MB.md")
    app.wheel(area, 5, times=100)
    start = settle(lambda: area.visible)
    names = re.findall(r"Section \d+", area.read(*start))
    app.key("cmd+=", "cmd+=")
    wait("the new size", lambda: zoom(app) > 100, 10)
    area = app.preview()
    settle(lambda: area.visible, quiet=1)
    after = re.findall(r"Section \d+", area.read(*area.visible))
    check(set(names) & set(after), f"before {names}, after {after}")


@each({"tiny": (420, 320), "narrow": (420, 1200), "flat": (1600, 330), "large": (2500, 1330)}, "windows",
      "At the window size {} the text, the tabs and the status bar stay usable")
def window_size(app, width, height):
    app.write("note.md", "# Title\n\nsome text here\n\n" + "more words in a longer line of text " * 20 + "\n")
    app.open_preview("note.md")
    window = app.window()
    app.vm.ask("setFrame", id=window["id"], x=20, y=40, w=width, h=height)
    frame = settle(lambda: app.window().frame)
    area = app.preview()
    check(area.frame[2] > 100 and area.frame[3] > 100, f"the text has {area.frame[2:]} points")
    app.key("cmd+up")
    word = area.bounds(area.find("some"), 4)
    x, y, w, h = area.frame
    check(x <= word[0] and word[0] + word[2] <= x + w, "the text is cut off at the side")
    for name in ("Source", "Preview"):
        pill = app.pill(name).frame
        check(pill[0] >= frame[0] and pill[0] + pill[2] <= frame[0] + frame[2] + 1, f"{name} is outside the window")
    for item in ("zoom in", "zoom out"):
        button = app.get("AXButton", item).frame
        check(button[0] + button[2] <= frame[0] + frame[2] + 1, f"{item} is outside the window")


@row("windows", "Full screen fills the screen and comes back to the same size")
def full_screen(app):
    app.write("note.md", "# Title\n")
    app.open_preview("note.md")
    before = app.window().frame
    app.key("cmd+ctrl+f")
    wait("the full screen", lambda: app.window().frame[2] >= 2500, 15)
    settle(lambda: app.window().frame)
    check("Title" in app.preview().read(), "the text is gone")
    app.key("cmd+ctrl+f")
    wait("the old size", lambda: app.window().frame == before, 15)


@row("windows", "Distraction-Free Mode hides the bars and Escape or the same key brings them back")
def distraction_free(app):
    app.note("# Title\n")
    app.key("cmd+shift+d")
    wait("no status bar or tab bar", lambda: not app.has("AXButton", "zoom in") and not app.has("AXRadioButton", "Display mode, Preview"), 8)
    app.type("X")
    wait("the typed key", lambda: "X" in app.source().read(), 5)
    app.key("cmd+shift+d")
    app.get("AXButton", "zoom in", limit=10)
    app.pill("Preview")


@row("windows", "The window comes back at the size and place where it was")
def window_restore(app):
    app.launch("14-bom.md")
    app.vm.ask("setFrame", id=app.window()["id"], x=200, y=100, w=900, h=700)
    frame = settle(lambda: app.window().frame)
    app.quit()
    app.launch("14-bom.md")
    after = settle(lambda: app.window().frame)
    check(all(abs(a - b) < 3 for a, b in zip(frame, after)), f"it was {frame}, it is {after}")


@row("windows", "Readable Line Width makes long lines shorter in a wide window")
def reading_width(app):
    app.write("note.md", "word " * 400 + "\n")
    app.open_preview("note.md")
    app.vm.ask("setFrame", id=app.window()["id"], x=20, y=40, w=2400, h=1000)
    settle(lambda: app.window().frame)

    def width():
        area = app.preview()
        return area.bounds(0, 1900)[2]
    before = settle(width)
    app.menu("View", "Readable Line Width")
    wait("another line length", lambda: abs(width() - before) > 200, 5)


@row("windows", "The sidebar shows and hides, and leaves the text whole")
def sidebar(app):
    app.note("# Title\n")
    x = app.source().frame[0]
    app.key("cmd+ctrl+s")
    wait("the sidebar", lambda: app.source().frame[0] > x + 100, 5)
    app.key("cmd+ctrl+s")
    wait("no sidebar", lambda: app.source().frame[0] <= x + 2, 5)


@row("settings", "Open markdown files in: Source opens the next file in the source")
def setting_mode(app):
    app.write("a.md", "# First\n")
    app.launch("14-bom.md")
    settings(app, "Appearance")
    app.click(app.get("AXRadioButton", re.compile("^Source")))
    app.key("cmd+w")
    app.launch("a.md")
    app.source(limit=8)


@row("settings", "Render line breaks inside paragraphs changes the open preview")
def setting_breaks(app):
    app.write("note.md", "one\ntwo\n")
    app.open_preview("note.md")
    check(re.match("one[\n\u2028]two", app.preview().read()), "the lines flow together")
    settings(app, "General")
    app.click(app.get("AXCheckBox", "Render line breaks"))
    app.key("cmd+w")
    wait("one line", lambda: app.preview().read().startswith("one two"), 8)


@row("settings", "The editor font changes the source")
def setting_font(app):
    app.note("iiiiiiiiiiiiiiiiiiii\n")
    settings(app, "General")
    popup = app.get("AXPopUpButton", "Editor font")
    app.click(popup)
    item = wait("a font", lambda: next((node for node in app.look() if node.role == "AXMenuItem" and "Courier" in node.text), None), 5)
    before = app.pixels(app.source().frame, keep="font")
    app.vm.ask("action", id=item["id"], name="AXPress")
    wait("the chosen font", lambda: "Courier" in str(app.get("AXPopUpButton", "Editor font").get("value")), 5)
    app.key("cmd+w")
    wait("other letters", lambda: app.pixels(app.source().frame, compare="font")["changed"] > 0.0003, 8)
    del before

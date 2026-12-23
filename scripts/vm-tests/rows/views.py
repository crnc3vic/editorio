"""Source, preview and side by side, and the way from reading to writing."""

import re
import time

from kit import check, settle, units, wait
from . import each, row

SECTIONS = "".join(f"## Part {number}\n\nThe words of part {number} are here, with **bold{number}** text.\n\n" for number in range(120))
BIG = "01-mixed-2MB.md"


@row("views", "Markdown opens in the preview; ⌘U shows the source and comes back")
def view_toggle(app):
    app.write("note.md", "# Title\n\nsome *text*\n")
    area = app.open_preview("note.md")
    check(area.read().startswith("Title"), f"the preview shows {area.read()[:40]!r}")
    app.key("cmd+u")
    app.text_is("# Title\n\nsome *text*\n")
    time.sleep(0.6)  # the change is animated; view-toggle-fast is the row for a quick second press
    app.key("cmd+u")
    check(app.preview().read().startswith("Title"), "the preview did not come back")


@row("views", "A click on Source and Preview changes the view")
def view_buttons(app):
    app.write("note.md", "# Title\n")
    app.open_preview("note.md")
    app.click(app.pill("Source"))
    app.source()
    app.click(app.pill("Preview"))
    app.preview()


@row("views", "From the top of the preview, ⌘U shows the top of the source, with the caret in sight")
def view_toggle_place_top(app):
    app.write("note.md", SECTIONS)
    app.open_preview("note.md")
    app.key("cmd+u")
    area = app.source()
    top = settle(lambda: area.visible)
    check(top[0] < 200, f"the source starts at {top[0]}")
    place = area.selection[0]
    check(top[0] <= place <= top[0] + top[1], f"the caret is at {place}, the window shows {top[0]} to {sum(top)}: the next key jumps away")


@each({"small": None, "2MB": BIG}, "views", "⌘U keeps the place in the document in both directions ({})")
def view_toggle_place(app, name):
    if name is None:
        name = app.write("note.md", SECTIONS)
    area = app.open_preview(name)
    app.wheel(area, 5, times=60)
    settle(lambda: area.visible)

    def headings(area):
        return re.findall(r"(?:Part|Section) \d+", area.read(*area.visible))
    before = headings(area)
    app.key("cmd+u")
    area = app.source()
    settle(lambda: area.visible)
    seen = headings(area)
    check(set(before) & set(seen), f"the preview showed {before[:4]}, the source shows {seen[:4]}")
    app.key("cmd+u")
    area = app.preview()
    settle(lambda: area.visible)
    after = headings(area)
    check(set(before) & set(after), f"the preview showed {before[:4]}, then {after[:4]}")


@row("views", "Side by Side shows both, and typing changes the preview")
def split_live(app):
    app.note("# Title\n\nalpha\n")
    app.key("cmd+\\")
    app.preview()
    area = app.source()
    area.click("alpha")
    app.key("cmd+right")
    app.type(" **strong** end")
    wait("the typed words in the preview", lambda: "alpha strong end" in app.preview().read(), 10)


def panes(app):
    """Source and preview, once they stand side by side."""
    settle(lambda: (app.source().frame, app.preview().frame))
    return app.source(), app.preview()


@each({"small": None, "2MB": BIG}, "views", "Side by side, both panes scroll together ({})")
def split_scroll(app, name):
    turns = 80 if name else 15  # far, but not to the end, where the second pane has no way left to go
    if name is None:
        name = app.write("note.md", SECTIONS)
    app.open_preview(name)
    app.key("cmd+\\")
    source, preview = panes(app)

    def numbers(area):
        return [int(found) for found in re.findall(r"(?:Part|Section) (\d+)", area.read(*area.visible))]
    app.wheel(source, 5, times=turns)
    settle(lambda: (source.visible, preview.visible))
    left, right = numbers(source), numbers(preview)
    check(left and left[0] > 3, f"the source did not scroll ({left[:3]})")
    check(set(left) & set(right), f"the source shows {left[:5]}, the preview {right[:5]}")
    app.wheel(preview, 5, times=turns)
    settle(lambda: (source.visible, preview.visible))
    left2, right2 = numbers(source), numbers(preview)
    check(right2 and right2[0] > right[0], "the preview did not scroll")
    check(set(left2) & set(right2), f"the preview shows {right2[:5]}, the source {left2[:5]}")


@row("views", "The divider between both panes moves with the mouse")
def split_divider(app):
    app.note(SECTIONS)
    app.key("cmd+\\")
    source, preview = panes(app)
    width = source.frame[2]
    x = preview.frame[0] - 3
    y = preview.center[1]
    app.drag((x, y), (x - 120, y))
    wait("a narrower source", lambda: app.source().frame[2] < width - 60, 5)


def edited(app, before, act, expected):
    app.write("note.md", before)
    app.open_preview("note.md")
    act()
    app.text_is(expected)


@row("edit from preview", "A click on a word in the preview, then a key, writes at that place in the source")
def preview_click_type(app):
    before = "# Title\n\nalpha beta gamma\n\n- one\n- two\n"

    def act():
        area = app.preview()
        place = area.find("beta")
        box = area.bounds(place, 1)
        app.click((box[0] + 1, box[1] + box[3] / 2))
        app.type("X")
    edited(app, before, act, before.replace("beta", "Xbeta"))


@each({"plain": ("alpha beta gamma\n", "beta"), "bold": ("alpha **beta** gamma\n", "beta"), "list": ("- one\n- two beta\n- three\n", "beta"),
       "table": ("| A | B |\n| --- | --- |\n| one | beta |\n", "beta"), "heading": ("# Big beta\n\ntext\n", "beta"),
       "quote": ("> said beta\n\ntext\n", "beta"), "link": ("see [a link](x.md) beta end\n", "beta"),
       "code": ("```\nlet beta = 1\n```\n", "beta"), "after-emoji": ("👩‍👩‍👧‍👦 🇭🇷 beta end\n", "beta"),
       "second-of-two": ("beta one\n\nbeta two\n", None), "arabic": ("مرحبا سلام بالعالم\n", "سلام"),
       "chinese": ("你好 世界 beta 再见\n", "beta")},
      "edit from preview", "A double-click selects a word in the preview, and typing replaces that word in the source ({})")
def preview_double_click(app, before, word):
    def act():
        area = app.preview()
        place = area.find("beta", area.find("one")) if word is None else area.find(word)
        app.click(area.place(place, 4), count=2)
        wait("the selected word", lambda: area.selected.strip() == (word or "beta"), 5)
        app.type("Z")
    if word is None:
        edited(app, before, act, "beta one\n\nZ two\n")
    else:
        edited(app, before, act, before.replace(word, "Z"))


@row("edit from preview", "In the 2 MB file, a click in the preview and a key change that place, and nothing else")
def preview_edit_big(app):
    area = app.open_preview(BIG)
    before = app.disk(BIG)
    app.wheel(area, 5, times=100)
    settle(lambda: area.visible)
    start, length = area.visible
    text = area.read(start, length)
    title = re.search(r"Section (\d+): ", text[200:])
    check(title, "no heading is in sight")
    word = title.group(0)
    place = start + units(text[:200 + title.start()])
    box = area.bounds(place, 7)
    app.click((box[0] + 1, box[1] + box[3] / 2))
    app.type("Q")
    source = app.source()
    after = wait("the typed key", lambda: (lambda now: now if now != before else None)(source.read()), 10)
    check(after == before.replace(word, "Q" + word, 1), f"the key did not go in front of {word!r}")


@row("edit from preview", "Edit Here in the menu of the preview opens the source at that place")
def preview_edit_here(app):
    app.write("note.md", SECTIONS)
    area = app.open_preview("note.md")
    app.context_menu(area.spot("part 2 are"), "Edit Here")
    source = app.source()
    place = source.find("part 2 are")
    wait("the caret at the place", lambda: abs(source.selection[0] - place) <= 10, 5)


@row("edit from preview", "A key without a click first writes nothing and says what to do")
def preview_type_unasked(app):
    app.write("note.md", "# Title\n\nalpha\n")
    app.open_preview("note.md")
    app.type("x")
    app.get("AXStaticText", "Click where you want to write", limit=4)
    check(app.disk("note.md") == "# Title\n\nalpha\n", "the file changed")


@row("views", "⌘U pressed five times, as fast as a person can, ends in the source")
def view_toggle_fast(app):
    app.write("note.md", SECTIONS)
    app.open_preview("note.md")
    for _ in range(5):
        app.key("cmd+u")
        time.sleep(0.1)
    time.sleep(1)
    check(app.pane(True), "a press was lost: the preview is in front")
    app.text_is(SECTIONS)

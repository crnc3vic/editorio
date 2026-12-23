"""Typing and the editing commands."""

import re

from kit import check, units, wait
from . import each, row


@row("writing", "Typed text is there, letter for letter, and ⌘S writes it")
def write_type(app):
    app.note("")
    text = "Hello, World! 123 (a) [b] \"q\" 'z' #1 ~ ^ & * | \\ / < > = + - _ ; : ? . `x`"
    app.type("plain words come first ")
    app.text_is("plain words come first ")
    app.key("cmd+a", "delete")
    app.type(text.split("(")[0])
    app.save("note.md", text.split("(")[0])


@row("writing", "An opening bracket gets its partner, and typing the partner steps over it")
def write_brackets(app):
    app.note("")
    app.type("f(")
    app.text_is("f()")
    app.type("a[")
    app.text_is("f(a[])")
    app.type("1])")
    app.text_is("f(a[1])")


@row("writing", "Return in a list makes the next item; Return in an empty item ends the list")
def write_list(app):
    app.note("")
    app.type("- one\ntwo\n\nend")
    wait("the list", lambda: app.source().read() in ("- one\n- two\nend", "- one\n- two\n\nend"), 5)


@row("writing", "Return in a numbered and in a task list goes on with the right mark")
def write_list_numbers(app):
    app.note("")
    app.type("1. one\ntwo")
    app.text_is("1. one\n2. two")
    app.key("cmd+a", "delete")
    app.type("- [x] one\ntwo")
    app.text_is("- [x] one\n- [ ] two")


@row("writing", "Undo takes everything back to the file, and Redo brings it all again")
def write_undo_all(app):
    area = app.note("start\n")
    app.key("cmd+down")
    app.type("one two\nthree")
    app.paste("PASTED")
    app.key("delete", "delete")
    after = wait("the last change", lambda: (lambda text: text if text.endswith("PAST") else None)(area.read()), 5)
    app.key("cmd+z", times=40)
    app.text_is("start\n")
    app.key("cmd+shift+z", times=40)
    app.text_is(after)


@row("writing", "Cut, Copy, Paste and Select All from the Edit menu")
def write_menu(app):
    app.note("alpha beta\n")
    app.menu("Edit", "Select All")
    app.menu("Edit", "Cut")
    app.text_is("")
    app.menu("Edit", "Paste")
    app.text_is("alpha beta\n")
    app.menu("Edit", "Undo")
    app.text_is("")
    app.menu("Edit", "Redo")
    app.text_is("alpha beta\n")


@row("writing", "Undo takes back one paste at a time")
def write_undo_pastes(app):
    app.note("")
    for number in (1, 2):
        app.paste(f"paste {number}\n")
        app.text_is("".join(f"paste {count}\n" for count in range(1, number + 1)))
    app.key("cmd+z")
    app.text_is("paste 1\n")


@row("writing", "Text selected with the mouse is replaced by what is typed")
def write_mouse_select(app):
    area = app.note("alpha beta gamma\n")
    box = area.bounds(6, 4)
    app.drag((box[0], box[1] + box[3] / 2), (box[0] + box[2], box[1] + box[3] / 2))
    wait("the selection", lambda: area.selected == "beta", 5)
    app.type("X")
    app.text_is("alpha X gamma\n")


@row("writing", "Three clicks select the line, and ⇧-click makes the selection longer")
def write_clicks(app):
    area = app.note("alpha beta\nsecond line\nthird\n")
    area.click("beta", count=3)
    wait("the line", lambda: area.selected.strip() == "alpha beta", 5)
    area.click("alpha")
    first = area.selection[0]
    area.click("third", mods=["shift"])
    wait("the longer selection", lambda: area.selection[0] == first and "second line" in area.selected, 5)


@row("writing", "Selected text can be dragged to another place")
def write_drag_text(app):
    area = app.note("alpha beta gamma\n\nend\n")
    area.click("beta", count=2)
    wait("the word", lambda: area.selected == "beta", 5)
    start, end = area.spot("beta"), area.bounds(area.find("end") + 2, 1)
    app.drag(start, (end[0] + end[2] + 1, end[1] + end[3] / 2), hold=0.7, seconds=0.8)
    wait("the moved word", lambda: area.read().split("\n\n")[1:] and "beta" in area.read().split("\n\n")[1] and
         "beta" not in area.read().split("\n\n")[0], 5)


FORMATS = {"bold": ("Bold", "alpha **beta** gamma\n"), "italic": ("Italic", ("alpha *beta* gamma\n", "alpha _beta_ gamma\n")),
           "strikethrough": ("Strikethrough", "alpha ~~beta~~ gamma\n"), "code": ("Inline Code", "alpha `beta` gamma\n"),
           "heading-1": ("Heading 1", "# alpha beta gamma\n"), "heading-3": ("Heading 3", "### alpha beta gamma\n"),
           "bullets": ("Bulleted List", "- alpha beta gamma\n"), "numbers": ("Numbered List", "1. alpha beta gamma\n"),
           "tasks": ("Task List", "- [ ] alpha beta gamma\n", "- alpha beta gamma\n"), "quote": ("Quote", "> alpha beta gamma\n")}


@each(FORMATS, "format", "The Format menu makes the text {}, a second time takes it off, and Undo works")
def format(app, title, expected, off="alpha beta gamma\n"):
    expected = (expected,) if isinstance(expected, str) else expected
    area = app.note("alpha beta gamma\n")
    area.click("beta", count=2)
    app.menu("Format", title)
    wait(f"{title} in the source", lambda: area.read() in expected, 5)
    app.menu("Format", title)
    app.text_is(off)
    app.key("cmd+z")
    wait("the format again", lambda: area.read() in expected, 5)


@row("format", "⌘B, ⌘I, ⌘K and ⌥⌘C work from the keyboard")
def format_keys(app):
    area = app.note("alpha beta gamma\n")
    area.click("beta", count=2)
    app.key("cmd+b")
    app.text_is("alpha **beta** gamma\n")
    app.key("cmd+z", "cmd+i")
    wait("italic", lambda: area.read() in ("alpha *beta* gamma\n", "alpha _beta_ gamma\n"), 5)
    app.key("cmd+z", "cmd+opt+c")
    app.text_is("alpha `beta` gamma\n")
    app.key("cmd+z", "cmd+k")
    wait("the link", lambda: area.read().startswith("alpha [beta]("), 5)


@row("format", "Code Block puts fences around the lines")
def format_code_block(app):
    area = app.note("alpha\nbeta\n")
    app.key("cmd+a")
    app.menu("Format", "Code Block")
    wait("the fences", lambda: area.read().strip() == "```\nalpha\nbeta\n```", 5)


@row("format", "Bold on a word with emoji or accents keeps the word whole")
def format_unicode(app):
    area = app.note("a 👩‍👩‍👧‍👦 é̂x end\n")
    app.key("cmd+a", "cmd+b")
    wait("bold", lambda: area.read() == "**a 👩‍👩‍👧‍👦 é̂x end**\n", 5)


@row("format", "A web address pasted over a word makes a link")
def paste_link(app):
    area = app.note("alpha beta gamma\n")
    area.click("beta", count=2)
    app.paste("https://example.com/a?b=1")
    app.text_is("alpha [beta](https://example.com/a?b=1) gamma\n")


@row("writing", "Select Line selects the line; Next Occurrence selects more places, and typing changes all of them")
def write_commands(app):
    area = app.note("one two\none three\n")
    area.click("two")
    app.key("cmd+l")
    wait("the line", lambda: area.selected.rstrip("\n") == "one two", 5)
    area.click("one")
    app.key("cmd+d")
    wait("the word", lambda: area.selected == "one", 5)
    app.key("cmd+d")
    app.type("X")
    app.text_is("X two\nX three\n")


@row("writing", "Toggle Comment in a Python file adds and removes the mark")
def write_comment(app):
    app.write("tool.py", "x = 1\ny = 2\n")
    area = app.open_source("tool.py")
    area.click("x = 1")
    app.key("cmd+/")
    app.text_is("# x = 1\ny = 2\n")
    app.key("cmd+/")
    app.text_is("x = 1\ny = 2\n")


@row("writing", "Tab with two selected lines indents them, and \u21e7Tab takes the indent back")
def write_tab(app):
    area = app.note("- one\n- two\n")
    app.key("cmd+up", "shift+down", "shift+down")
    wait("the selected lines", lambda: area.selected == "- one\n- two\n", 5)
    app.key("tab")
    wait("the text after Tab", lambda: area.read() != "- one\n- two\n", 5)
    check(re.fullmatch(r"([ \t]+)- one\n\1- two\n", area.read()), f"the text is {area.read()!r}")
    app.key("shift+tab")
    app.text_is("- one\n- two\n")


@row("writing", "A 2 MB paste arrives whole, and the app stays quick")
def paste_big(app):
    area = app.note("")
    app.vm.shell(f"pbcopy < '{app.path('01-mixed-2MB.md')}'")
    app.key("cmd+v")
    expected = app.disk("01-mixed-2MB.md")
    wait("the pasted text", lambda: app.source().length == units(expected), 20)
    check(app.source().read() == expected, "the pasted text is not the same")
    app.type("Z")
    wait("the next key", lambda: app.source().length == units(expected) + 1, 5)
    del area


@row("writing", "In the 2 MB file, typing at the start, in the middle and at the end is right and quick")
def write_big(app):
    name = "01-mixed-2MB.md"
    area = app.open_source(name)
    before = area.read()
    app.click(area)
    app.key("cmd+up")
    app.type("AAA")
    app.key("cmd+down")
    app.type("ZZZ", delay=0.03)
    wait("both edits", lambda: area.length == units(before) + 6, 5)
    app.save(name, "AAA" + before + "ZZZ")


@row("writing", "The 60 MB file is read-only: typing changes nothing and the status bar says so")
def write_mapped(app):
    app.launch("03-mixed-60MB.md")
    area = app.source()
    first = area.read(0, 300)
    app.click(area)
    app.key("cmd+up")
    app.type("XYZ")
    check(app.has("AXStaticText", "Read-only"), "the status bar does not say that the file is read-only")
    check(area.read(0, 300) == first, "the text changed")


@row("writing", "Word count and line number follow the typing")
def write_status(app):
    app.note("")
    app.type("one two three\nfour")
    app.get("AXStaticText", "4 words", limit=6)
    app.get("AXStaticText", "Ln 2", limit=6)


@row("writing", "Vertical moves keep the column, also over short lines")
def write_column(app):
    area = app.note("abcdefgh\nab\nabcdefgh\n")
    app.key("cmd+up")
    app.key("right", times=6)
    app.key("down", "down")
    wait("the same column", lambda: area.selection == (18, 0), 5)

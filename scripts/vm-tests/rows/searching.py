"""Find, replace, go to line, the outline and the search over files."""

import re

from kit import check, units, wait
from . import each, row

BIG = "01-mixed-2MB.md"
TEXT = "Alpha beta\nalpha betas\nALPHA\ngamma alpha 👩‍👩‍👧‍👦 alpha\n"


def field(app):
    """The search field, with its old words selected."""
    if not app.has("AXTextField", "EditorioFindBar.SearchField"):
        app.key("cmd+f")
    app.click(app.get("AXTextField", "EditorioFindBar.SearchField"))
    app.key("cmd+a")


def find(app, words):
    field(app)
    app.type(words)


def counter(app):
    words = re.compile(r"\b\d[\d,.]* of \d[\d,.]*$")
    node = app.has("AXStaticText", words)
    return tuple(int(re.sub(r"\D", "", part)) for part in words.search(node.text).group().split(" of ")) if node else None


def total(app, count, limit=10):
    wait(f"{count} matches", lambda: (counter(app) or (0, 0))[1] == count, limit)


@row("find", "Find counts every match; the arrows and ⌘G walk through them and wrap around")
def find_walk(app):
    area = app.note(TEXT)
    app.key("cmd+up")
    find(app, "alpha")
    total(app, 5)
    app.key("return")
    places = [match.start() for match in re.finditer("alpha", TEXT.encode("utf-16-le").decode("utf-16-le"), re.I)]
    places = [units(TEXT[:place]) for place in places]
    seen = []
    for _ in range(6):
        app.key("cmd+g")
        current = wait("a selected match", lambda: area.selection if area.selection[1] == 5 and area.selection[0] != (seen or [-1])[-1] else None, 5)
        seen.append(current[0])
    check(set(seen) == set(places), f"⌘G went to {seen}, the matches are at {places}")
    app.key("cmd+shift+g")
    wait("the match before", lambda: area.selection[0] == seen[-2], 5)


@row("find", "Match case, whole word and regular expression change the count")
def find_options(app):
    app.note(TEXT)
    find(app, "beta")
    total(app, 2)
    app.click(app.get("AXCheckBox", "Whole word"))
    total(app, 1)
    app.click(app.get("AXCheckBox", "Whole word"))
    find(app, "alpha")
    total(app, 5)
    app.click(app.get("AXCheckBox", "Match case"))
    total(app, 3)
    app.click(app.get("AXCheckBox", "Regular expression"))
    find(app, "^a[a-z]+")
    total(app, 1)


@row("find", "A broken regular expression does no harm")
def find_bad_expression(app):
    app.note(TEXT)
    find(app, "alpha")
    app.click(app.get("AXCheckBox", "Regular expression"))
    find(app, "(alpha[")
    wait("no matches", lambda: not counter(app) or counter(app)[1] == 0, 5)
    app.key("escape")
    app.text_is(TEXT)


@row("find", "⌘F with the find bar open puts the keyboard in its field")
def find_again(app):
    area = app.note(TEXT)
    find(app, "alpha")
    app.click(area)
    app.key("cmd+f")
    app.type("beta")
    bar = app.has("AXTextField", "EditorioFindBar.SearchField")
    check(bar, "the find bar is closed")
    check(bar.get("value") == "beta", f"the field holds {bar.get('value')!r}")
    app.text_is(TEXT)


@row("find", "Escape closes the find bar and the keyboard is in the text again")
def find_close(app):
    app.note("alpha\n")
    app.key("cmd+up")
    find(app, "zzz")
    app.key("escape")
    app.gone("AXTextField", "EditorioFindBar.SearchField")
    app.type("X")
    wait("the key in the text", lambda: "X" in app.source().read(), 5)


@row("find", "Find works for an emoji, for Arabic and for accents")
def find_unicode(app):
    app.note("a 👩‍👩‍👧‍👦 b 👩‍👩‍👧‍👦\nمرحبا مرحبا مرحبا\nČovjek čovjek\n")
    for words, count in (("👩‍👩‍👧‍👦", 2), ("مرحبا", 3), ("čovjek", 2)):
        field(app)
        app.paste(words)
        total(app, count)


@row("find", "In the 2 MB file the count is right and Find Next is quick")
def find_big(app):
    area = app.open_source(BIG)
    count = len(re.findall("console", app.disk(BIG), re.I))
    find(app, "console")
    total(app, count, 20)
    app.key("return")
    before = wait("a match", lambda: area.selection if area.selection[1] == 7 else None, 5)
    app.key("cmd+g")
    wait("the next match", lambda: area.selection[0] > before[0], 3)
    wait("the match in sight", lambda: area.visible[0] <= area.selection[0] <= sum(area.visible), 3)


@row("find", "In the read-only 60 MB file, Find reaches a word on the last line")
def find_mapped(app):
    name = "03-mixed-60MB.md"
    app.launch(name)
    app.source()
    words = re.findall(r"Section \d+", app.vm.shell(f"tail -c 4000 '{app.path(name)}'"))[-1]
    find(app, words)
    app.key("return")
    area = app.source()
    wait(f"{words} in sight", lambda: words in area.read(*area.visible), 30)


@row("find", "Find in the preview marks a word that is on the screen")
def find_preview(app):
    app.write("note.md", "# Title\n\nalpha **beta** gamma\n\n" + "filler\n\n" * 200 + "the needle\n")
    area = app.open_preview("note.md")
    find(app, "needle")
    total(app, 1)
    app.key("return")
    wait("the word in sight", lambda: "needle" in area.read(*area.visible), 5)


@row("replace", "Replace changes one match, Replace All the rest, and Undo brings all back")
def replace(app):
    area = app.note(TEXT)
    app.key("cmd+up", "cmd+opt+f")
    app.get("AXTextField", "EditorioFindBar.ReplaceField")
    app.click(app.get("AXTextField", "EditorioFindBar.SearchField"))
    app.key("cmd+a")
    app.type("alpha")
    total(app, 5)
    app.click(app.get("AXTextField", "EditorioFindBar.ReplaceField"))
    app.type("omega")
    app.press("Replace")
    wait("one change", lambda: area.read().count("omega") == 1, 5)
    app.press("All")
    expected = re.sub("alpha", "omega", TEXT, flags=re.I)
    app.text_is(expected)
    app.key("escape")
    app.key("cmd+z")
    wait("the undone Replace All", lambda: area.read().count("omega") == 1, 5)
    app.key("cmd+z")
    app.text_is(TEXT)


@row("replace", "Replace All in the 2 MB file changes every match, and one Undo brings the text back")
def replace_big(app):
    area = app.open_source(BIG)
    before = area.read()
    app.key("cmd+opt+f")
    app.click(app.get("AXTextField", "EditorioFindBar.SearchField"))
    app.type("lorem")
    total(app, len(re.findall("lorem", before, re.I)), 20)
    app.click(app.get("AXTextField", "EditorioFindBar.ReplaceField"))
    app.type("LONGER WORD")
    app.press("All")
    expected = re.sub("lorem", "LONGER WORD", before, flags=re.I)
    wait("the changed text", lambda: app.source().length == units(expected), 30)
    check(app.source().read() == expected, "the text is not what Replace All must give")
    app.key("escape")
    app.click(app.source())
    app.key("cmd+z")
    wait("the text as before", lambda: app.source().length == units(before), 30)
    check(app.source().read() == before, "Undo did not bring the text back")


@row("find", "Use Selection for Find looks for the selected word")
def find_selection(app):
    area = app.note("one two one two one\n")
    area.click("two")
    app.click(area.spot("two"), count=2)
    app.key("cmd+e", "cmd+g")
    second = "one two one two one".rindex("two")
    wait("the second match", lambda: area.selection == (second, 3), 5)


def line_at(app, name, number):
    return app.vm.shell(f"sed -n '{number}p' '{app.path(name)}'").rstrip("\n")


@each({"small-middle": (None, 500), "2MB-middle": (BIG, 30000), "2MB-far": (BIG, 60000), "15MB-far": ("02-mixed-15MB.md", 400000),
       "60MB-middle": ("03-mixed-60MB.md", 900000), "60MB-far": ("03-mixed-60MB.md", 1800000)},
      "go to line", "Go To Line shows that line ({})")
def line(app, name, number):
    if name is None:
        name = app.write("note.md", "".join(f"text of line {count}\n" for count in range(1, 1001)))
    lines = int(app.vm.shell(f"wc -l < '{app.path(name)}'"))
    number = min(number, lines - 5)
    while not line_at(app, name, number).strip():
        number += 1
    area = app.open_source(name)
    app.key("ctrl+g")
    app.get("AXSheet")
    app.type(str(number))
    app.key("return")
    app.get("AXStaticText", re.compile(rf"^Ln {number}\b"), limit=15)
    words = line_at(app, name, number)
    area = app.source()
    wait(f"line {number} ({words[:40]!r}) in sight", lambda: words[:60] in area.read(*area.visible), 10)
    wait("text on the screen", lambda: area.ink() > 0.005, 5)


@row("go to line", "Go To Line takes LINE:COL, and a number that is too large goes to the end")
def line_column(app):
    area = app.note("one\ntwo\nthree\n")
    for typed, place in (("3:3", 10), ("99999", None), ("1", 0)):
        app.key("ctrl+g")
        app.get("AXSheet")
        app.type(typed)
        app.key("return")
        app.gone("AXSheet")
        wait(f"the caret for {typed}", lambda: area.selection[0] == place if place is not None else area.selection[0] >= 8, 5)


@row("outline", "The symbol outline lists the headings, and Return goes to the chosen one")
def outline_palette(app):
    text = "# One\n\n" + "filler\n\n" * 150 + "## Target here\n\nend\n"
    area = app.note(text)
    app.key("cmd+shift+o")
    app.get("AXStaticText", "Symbol Outline")
    app.type("targ")
    app.get("AXStaticText", re.compile("Target here"), within=app.get("AXTable"))
    app.key("return")
    wait("the heading in sight", lambda: "Target here" in area.read(*area.visible), 5)


def outline(app):
    app.key("cmd+ctrl+s")
    app.click(app.get("AXRadioButton", "Outline", limit=5))
    return app.get("AXTable", "Outline", limit=20)


@each({"source": True, "preview": False}, "outline", "A click on a heading in the sidebar outline goes there ({})")
def outline_sidebar(app, source):
    app.write("note.md", "# One\n\n" + "filler\n\n" * 150 + "## Target here\n\n" + "end\n\n" * 80)
    area = app.open_source("note.md") if source else app.open_preview("note.md")
    table = outline(app)
    app.click(app.get("AXStaticText", "Target here", within=app.get("AXTable", "Outline") or table))
    area = app.source() if source else app.preview()
    wait("the heading in sight", lambda: "Target here" in area.read(*area.visible), 5)


@row("outline", "100,000 headings: the outline comes up, and the app stays usable")
def outline_huge(app):
    app.open_source("17-100k-headings.md")
    outline(app)
    wait("headings in the outline", lambda: len(app.all("AXRow", within=app.has("AXTable", "Outline"))) > 10, 20)
    app.key("cmd+shift+o")
    app.get("AXStaticText", "Symbol Outline", limit=15)
    app.type("99999")
    wait("the found heading", lambda: app.has("AXStaticText", "99999", within=app.has("AXSheet")), 15)


@row("search files", "Search in Project finds a word in all files of the folder and opens the place")
def search_project(app):
    app.write("project/one.md", "# One\n\nnothing\n")
    app.write("project/deep/two.md", "# Two\n\n" + "filler\n\n" * 100 + "the needle is here\n")
    app.launch("project/one.md")
    app.menu("File", "Open Folder…")
    app.get("AXSheet")
    app.go_to_path(app.path("project"), app.get("AXButton", "OKButton").get("title"))
    app.gone("AXSheet")
    app.key("cmd+shift+f")
    app.get("AXSheet")
    app.type("needle")
    app.get("AXStaticText", "needle is here", limit=10)
    app.key("return")
    wait("the file", lambda: "two.md" in app.tab_names(), 10)

    def shown():
        area = app.texts()[0]
        return "needle is here" in area.read(*area.visible)
    wait("the found line in sight", shown, 10)


@row("palette", "The command palette finds a command by its name and runs it")
def palette(app):
    app.write("note.md", "# Title\n")
    app.open_preview("note.md")
    app.key("cmd+shift+p")
    app.get("AXStaticText", "Command Palette")
    app.type("view source")
    app.get("AXStaticText", "View Source", within=app.get("AXTable"))
    app.key("return")
    app.source()

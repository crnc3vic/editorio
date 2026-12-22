"""What Markdown shows in the preview, and what a click there does."""

import re

from kit import Skip, check, settle, wait
from . import row


@row("tasks", "A click on a task box ticks it in the source, a second click clears it, and Undo works")
def task_box(app):
    text = "# List\n\n- [ ] one\n- [x] two\n  - [ ] deep\n\n1. [ ] numbered\n"
    app.write("note.md", text)
    area = app.open_preview("note.md")
    app.click(area.place(area.find("☐")))
    wait("two ticked boxes", lambda: app.preview().read().count("☐") == 2, 5)
    app.save("note.md", text.replace("- [ ] one", "- [x] one"))
    app.key("cmd+z")
    app.save("note.md", text)
    app.click(area.place(area.find("deep") - 2))
    app.save("note.md", text.replace("[ ] deep", "[x] deep"))


@row("tasks", "A task box far down in the 2 MB file ticks its own line and no other")
def task_box_big(app):
    name = "01-mixed-2MB.md"
    before = app.disk(name)
    area = app.open_preview(name)
    app.wheel(area, 5, times=150)
    start, length = settle(lambda: area.visible)
    text = area.read(start, length)
    check("☐" in text, "no open box is in sight")
    place = start + len(text[:text.index("☐")].encode("utf-16-le")) // 2
    number = area.read(0, place).count("☐")
    app.click(area.place(place))
    app.key("cmd+s")
    after = wait("the saved file", lambda: (lambda now: now if now != before else None)(app.disk(name)), 15)
    spot = [match.start() for match in re.finditer(r"- \[ \]", before)][number]
    check(after == before[:spot] + "- [x]" + before[spot + 5:], "another place changed")


@row("tables", "A table keeps rows, columns and alignment in the preview")
def table(app):
    app.write("note.md", "| Left | Right | Mid |\n| :-- | --: | :-: |\n| a | 1 | x |\n| b **bold** | 22 | y \\| z |\n")
    area = app.open_preview("note.md")
    text = area.read()
    for cell in ("Left", "Right", "Mid", "b bold", "22", "y | z"):
        check(cell in text, f"the cell {cell!r} is not in the preview")
    first, second = area.bounds(area.find("Left"), 4), area.bounds(area.find("Right"), 5)
    check(abs(first[1] - second[1]) < 3 and second[0] > first[0] + 10, "the cells of a row are not side by side")


@row("tables", "A table that is wider than the window can be read to its last column")
def table_wide(app):
    names = [f"column-{number}" for number in range(40)]
    app.write("note.md", f"| {' | '.join(names)} |\n|{' --- |' * 40}\n| {' | '.join(str(number) for number in range(40))} |\n\nend\n")
    area = app.open_preview("note.md")
    place = area.find("column-39")
    x, y, width, height = area.frame
    box = area.bounds(place, 9)
    if box[0] + box[2] > x + width:
        app.wheel(area, 0, times=60, sideways=20)
        box = wait("the last column in sight", lambda: (lambda now: now if now[0] + now[2] <= x + width + 2 else None)(area.bounds(place, 9)), 5)
    check(box[0] >= x - 2, "the last column is out of sight")
    drawn = app.pixels([box[0], box[1], max(4, box[2]), max(4, box[3])])["ink"]
    check(drawn > 0.01, "the last column is not drawn")


@row("code", "The copy button on a code block copies exactly the code")
def code_copy(app):
    code = "let a = 1\n\tif a < 2 { print(\"ü\") }\n\nend"
    app.write("note.md", f"text\n\n```swift\n{code}\n```\n\nafter\n")
    area = app.open_preview("note.md")
    app.move(area.spot("let a"))
    app.click(app.get("AXButton", "Copy code block", limit=5))
    wait("the code on the pasteboard", lambda: (app.vm.ask("pasteboard")["text"] or "").rstrip("\n") == code, 5)


@row("code", "Code blocks keep spaces and have colours for the language")
def code_colours(app):
    app.write("note.md", "```python\ndef main():\n    return 'x'  # note\n```\n")
    area = app.open_preview("note.md")
    check("def main():\n    return 'x'  # note" in area.read().replace("\u2028", "\n"), f"the code is {area.read()[:80]!r}")
    box = area.bounds(area.find("def"), 3)
    word = app.pixels([box[0], box[1], box[2], box[3]])
    other = area.bounds(area.find("main"), 4)
    check(word["mean"] != app.pixels([other[0], other[1], other[2], other[3]])["mean"], "the keyword has no colour")


@row("images", "Local images show after the permission question, and a missing one has a sign")
def images(app):
    if not app.exists("images/wide.png"):
        raise Skip("no images in the test files")
    app.write("pictures.md", "top\n\n![wide](images/wide.png)\n\nmiddle\n\n![gone](images/none.png)\n\nend\n")
    area = app.open_preview("pictures.md")
    gap = area.bounds(area.find("middle"), 1)[1] - area.bounds(area.find("top"), 1)[1]
    allow = app.has("AXButton", "imageFolderAccessAllow")
    if allow:
        app.click(allow)
        app.click(wait("the folder panel", lambda: next((node for node in app.all("AXButton", "OKButton")), None), 10))
        app.gone("AXButton", "imageFolderAccessAllow")
        area = app.preview()
        wait("room for the image", lambda: area.bounds(area.find("middle"), 1)[1] - area.bounds(area.find("top"), 1)[1] > gap + 10, 10)
    top, middle = area.bounds(area.find("top"), 3), area.bounds(area.find("middle"), 1)
    drawn = app.pixels([top[0], top[1] + top[3] + 4, 200, max(6, middle[1] - top[1] - top[3] - 8)])
    check(drawn["ink"] > 0.02 or drawn["colours"] > 3, "no image is drawn")
    check("gone" in area.read(), "the missing image has no sign")


@row("images", "5000 images: the preview comes up, scrolls to the end and still answers")
def images_many(app):
    area = app.open_preview("18-thousands-of-images.md")
    app.click(area)
    app.key("cmd+down")
    wait("the end", lambda: sum(area.visible) >= area.length - 5, 20)
    memory = int(app.vm.shell(f"ps -o rss= -p {app.pid}")) / 1024
    check(memory < 2000, f"the app uses {memory:.0f} MB")


@row("links", "A link to another file opens it as a tab; with a heading it goes there")
def link_file(app):
    app.write("other.md", "# Other\n\n" + "filler\n\n" * 150 + "## Deep Part\n\n" + "end\n\n" * 80)
    app.write("note.md", "go [to the file](other.md#deep-part) now\n")
    area = app.open_preview("note.md")
    app.click(area.spot("to the file"))
    if app.has("AXSheet"):
        app.press("Allow") if app.has("AXButton", "OKButton") else None
    wait("the linked file", lambda: "other.md" in app.tab_names(), 10)
    area = app.preview()
    wait("the heading in sight", lambda: "Deep Part" in area.read(*area.visible), 8)


@row("links", "A link to a heading of the same page scrolls there")
def link_heading(app):
    app.write("note.md", "[go down](#the-ünder-part)\n\n" + "filler\n\n" * 150 + "## The Ünder Part\n\n" + "end\n\n" * 80)
    area = app.open_preview("note.md")
    app.click(area.spot("go down"))
    wait("the heading in sight", lambda: "Ünder" in area.read(*area.visible), 5)


@row("links", "A link to a file that is not there gives a message, not silence")
def link_missing(app):
    app.write("note.md", "go [to nothing](nothing.md) now\n")
    area = app.open_preview("note.md")
    app.click(area.spot("to nothing"))
    wait("a message", lambda: app.has("AXSheet") or app.has(text="nothing.md") or app.has("AXStaticText", re.compile("not found|does not exist|no file|cannot|can’t", re.I)), 5)


@row("links", "A web link opens the browser with that address")
def link_web(app):
    app.write("note.md", "see [the site](http://127.0.0.1:9/page) now\n")
    area = app.open_preview("note.md")
    app.click(area.spot("the site"))
    wait("the browser in front", lambda: app.vm.ask("apps")["front"] == "com.apple.Safari", 20)


@row("links", "A link whose words name another site asks before it opens")
def link_disguised(app):
    app.write("note.md", "see [www.bank.com](http://127.0.0.1:9/evil) now\n")
    area = app.open_preview("note.md")
    app.click(area.spot("www.bank.com"))
    app.alert("127.0.0.1")


@row("markdown", "Headings, emphasis, quotes, footnotes, rules and front matter show without their marks")
def elements(app):
    app.write("note.md", "---\ntitle: Front\n---\n\n# Big\n\n*it* **bo** ~~st~~ `co`\n\n> quote\n\n---\n\nnote[^1]\n\n[^1]: the foot\n\n"
                         "a<br>b &amp; &copy; \\*star\\*\n")
    text = app.open_preview("note.md").read()
    for words in ("Big", "it bo st co", "quote", "the foot", "& ©", "*star*"):
        check(words in text, f"{words!r} is not in the preview: {text[:200]!r}")
    for mark in ("**", "~~", "# Big", "[^1]:", "&amp;"):
        check(mark not in text, f"the mark {mark!r} shows")


@row("markdown", "HTML in the text does not run and does not hide what follows")
def html_inert(app):
    app.write("note.md", "before\n\n<script>alert('x')</script>\n\n<div>inside <b>bold</b>\n\nafter the open div\n\n<!-- never closed\n\nlast\n")
    text = app.open_preview("note.md").read()
    check("before" in text and "after the open div" in text, f"text is gone: {text[:200]!r}")


@row("markdown", "Right-to-left paragraphs start at the right side")
def rtl_alignment(app):
    app.write("note.md", "left to right text\n\nمرحبا بالعالم\n\nשלום עולם\n")
    area = app.open_preview("note.md")
    middle = area.center[0]
    for word in ("مرحبا", "שלום"):
        box = area.bounds(area.find(word), 1)
        check(box[0] > middle, f"{word} starts at {box[0]:.0f}, the middle of the page is {middle:.0f}")


@row("markdown", "The text after a NUL byte is in the preview")
def nul_bytes(app):
    app.write("note.md", b"# One\n\nbefore\0after\n\n## Last heading\n")
    check("Last heading" in app.open_preview("note.md").read(), "the preview stops at the NUL byte")


@row("markdown", "The preview of the 2 MB file ends with the last words of the file")
def preview_complete(app):
    name = "01-mixed-2MB.md"
    area = app.open_preview(name)
    titles = re.findall(r"Section \d+", app.disk(name))
    text = area.read()
    check(titles[-1] in text, "the last section is not in the preview")
    check(len(set(re.findall(r"Section \d+", text))) == len(set(titles)), "a section is missing")

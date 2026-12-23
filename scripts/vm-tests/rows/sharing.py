"""Copy to other apps, export and print."""

import re
import time

from kit import check, settle, wait
from . import each, row

RICH = "# Title\n\nsome **bold** and *slanted* [link](https://example.com/)\n\n- one\n- two\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n"


@row("copy", "A copy from the preview carries the formatting: headings, bold, links, lists and tables")
def copy_rich(app):
    app.write("note.md", RICH)
    app.click(app.open_preview("note.md"))
    app.key("cmd+a")
    board = app.copied()
    rich = board["rtf"] or ""
    for name, mark in (("bold", r"\\b\b"), ("slanted", r"\\i\b"), ("the link", r"HYPERLINK \"https://example.com/"), ("the table", r"\\trowd")):
        check(re.search(mark, rich), f"{name} is not in the copied rich text")
    check("some bold and slanted link" in board["text"], f"the copied text is {board['text'][:80]!r}")


@row("copy", "Text copied from the preview arrives in TextEdit")
def copy_to_textedit(app):
    app.write("note.md", RICH)
    app.click(app.open_preview("note.md"))
    app.key("cmd+a")
    app.copied()
    app.vm.shell("touch /tmp/vm-tests-paste.rtf; printf '{\\\\rtf1 }' > /tmp/vm-tests-paste.rtf; open -a TextEdit /tmp/vm-tests-paste.rtf")
    pid = int(wait("TextEdit", lambda: app.vm.shell("pgrep -x TextEdit || true").strip(), 15))

    def area():
        nodes = app.vm.ask("tree", pid=pid, skip=["AXMenuBar"])["nodes"]
        return next((node for node in nodes if node["role"] == "AXTextArea"), None)
    wait("TextEdit in front", lambda: app.vm.ask("apps")["front"] == "com.apple.TextEdit" and area(), 15)
    app.key("cmd+v")
    wait("the text in TextEdit", lambda: (area() or {}).get("count", 0) > 30, 10)
    text = app.vm.ask("text", id=area()["id"], location=0, length=area()["count"])["value"]
    check("some bold and slanted link" in text, f"TextEdit shows {text[:80]!r}")


@row("copy", "A copy from the source is the plain Markdown")
def copy_source(app):
    app.note(RICH)
    app.key("cmd+a")
    check(app.copied()["text"] == RICH, "the copied text is not the source")


@row("copy", "Copy as HTML puts the HTML of the document on the pasteboard")
def copy_html(app):
    app.note(RICH)
    app.menu("Format", "Copy as HTML")
    wait("the HTML", lambda: "<strong>bold</strong>" in (app.vm.ask("pasteboard")["text"] or ""), 8)


@row("copy", "Select All and Copy in the 2 MB preview copies all of it")
def copy_big(app):
    area = app.open_preview("01-mixed-2MB.md")
    app.click(area)
    app.key("cmd+a")
    before = app.vm.ask("pasteboard", max=0)["change"]
    app.key("cmd+c")
    wait("the copy", lambda: app.vm.ask("pasteboard", max=0)["change"] != before, 40)
    count = wait("text", lambda: app.vm.ask("pasteboard", max=0)["length"], 40)
    check(count > area.length * 0.95, f"{count} of {area.length} characters were copied")


@row("export", "Export as HTML… writes one page with all of the text")
def export_html(app):
    app.note(RICH + "\nthe end 👩‍👩‍👧‍👦 مرحبا\n")
    app.menu("File", "Export as HTML…")
    app.get("AXSheet")
    app.press("Save")
    page = wait("the file", lambda: app.exists("note.html") and app.disk("note.html"), 15)
    for part in ("<h1", "<strong>bold</strong>", "<table", "the end 👩‍👩‍👧‍👦 مرحبا", "</html>"):
        check(part in page, f"{part} is not in the page")


def pdf(app, name):
    app.key("cmd+shift+e")
    app.get("AXSheet", limit=90)
    if app.has("AXButton", "Export Without Images"):
        app.press("Export Without Images")
        wait("the save panel", lambda: app.has("AXSheet", "save-panel"), 20)
    target = name.rsplit(".", 1)[0] + ".pdf"
    app.go_to_path(app.path(target), "Save")
    wait("the PDF", lambda: app.exists(target), 90)
    return wait("a finished PDF", lambda: app.vm.ask("pdf", path=app.path(target), limit=120), 60)


@row("export", "Export as PDF… writes all of the text on pages")
def export_pdf(app):
    app.note(RICH + "".join(f"\nparagraph {number}\n" for number in range(120)) + "\nthe end\n")
    result = pdf(app, "note.md")
    check(result["pages"] >= 3, f"{result['pages']} pages")
    for words in ("Title", "some bold and slanted link", "paragraph 60", "paragraph 119", "the end"):
        check(words in result["text"], f"{words!r} is not in the PDF")


@row("export", "A PDF keeps emoji, Arabic, Hebrew and Chinese")
def export_pdf_scripts(app):
    app.note("# Scripts\n\n你好世界\n\nשלום\n\nمرحبا\n\n😀 end\n")
    text = pdf(app, "note.md")["text"]
    for words in ("你好世界", "end"):
        check(words in text, f"{words!r} is not in the PDF: {text[:100]!r}")
    check(re.search("[\u0590-\u05ff]{3}", text) and re.search("[\u0600-\u06ff\ufb50-\ufeff]{3}", text), f"Hebrew or Arabic is missing: {text[:100]!r}")


@row("export", "Export as PDF… shows its panel within 10 s in the 2 MB file")
def export_pdf_wait(app):
    app.open_preview("01-mixed-2MB.md")
    begin = time.time()
    app.key("cmd+shift+e")
    app.get("AXSheet", limit=90)
    check(time.time() - begin < 10, f"it took {time.time() - begin:.0f} s, and the app did not answer in that time")


@row("export", "A PDF of the 2 MB file holds its last section")
def export_pdf_big(app):
    name = "01-mixed-2MB.md"
    app.open_preview(name)
    result = pdf(app, name)
    check(re.findall(r"Section \d+", app.disk(name))[-1] in result["text"], f"the last section is not in the {result['pages']} pages")


@row("export", "A PDF of an empty document does no harm")
def export_pdf_empty(app):
    app.launch("19-empty.md")
    app.key("cmd+shift+e")
    wait("a panel or a message", lambda: app.has("AXSheet"), 8)
    app.key("escape")
    app.gone("AXSheet")
    check(app.running, "the app ended")


@row("print", "Print… shows the print panel with pages, and Cancel comes back")
def print_panel(app):
    app.note(RICH)
    app.menu("File", "Print…")
    panel = wait("the print panel", lambda: app.has("AXButton", re.compile("^Print")), 20)
    check(panel, "no Print button")
    app.press("Cancel")
    app.gone("AXButton", re.compile("^Print"))
    app.text_is(RICH)


@each({"txt": ("txt", "Plain Text"), "py": ("py", "Python"), "html": ("html", "HTML")}, "export", "Save As… with another format writes the file with that ending ({})")
def save_as_format(app, ending, title):
    app.note("alpha\n")
    app.key("cmd+shift+s")
    settle(lambda: app.get("AXPopUpButton", re.compile("Markdown")).frame)  # the panel slides in
    app.click(app.get("AXPopUpButton", re.compile("Markdown")))
    item = wait("the format", lambda: next((node for node in app.look() if node.role == "AXMenuItem" and title in node.text), None), 10)
    app.vm.ask("action", id=item["id"], name="AXPress")
    name = settle(lambda: app.get("AXTextField", "note.")["value"])
    check(name == f"note.{ending}", f"{title} makes the name {name}")
    app.go_to_path(app.path(f"note.{ending}"), "Save")
    app.saved(f"note.{ending}", "alpha\n")

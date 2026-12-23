"""One row for every file of the test set: what the preview shows, what the source shows, and what a save writes."""

import codecs
import functools
import json
import os
import re
import time

from kit import Fault, check, shorten, wait
from . import ALL, Row

MAPPED = 50 << 20  # larger files are read-only, and only a part of them is in the editor
NO_PREVIEW = 10 << 20
CODECS = {"windows-31j": "cp932", "macintosh": "mac_roman", "windows-874": "cp874"}
MARKS = ((codecs.BOM_UTF32_LE, "utf-32le"), (codecs.BOM_UTF32_BE, "utf-32be"), (codecs.BOM_UTF16_LE, "utf-16le"),
         (codecs.BOM_UTF16_BE, "utf-16be"), (codecs.BOM_UTF8, "utf-8"))


def add(folder):
    """Makes the rows from the manifest in the folder of test files."""
    with open(os.path.join(folder, "manifest.json")) as file:
        files = json.load(file)["files"]
    names = set()
    for item in files:
        path = item["path"]
        base = re.sub(r"[^A-Za-z0-9.]+", "-", re.sub(r"\.md$", "", path)).strip("-")[:48]
        name = next(name for name in (base, *(f"{base}-{number}" for number in range(2, 999))) if name not in names)
        names.add(name)
        if os.path.islink(os.path.join(folder, path)):  # the system may open the file behind the link, under its own name
            item["title"] = os.path.basename(os.path.realpath(os.path.join(folder, path)))

        text = item["opens"] != "refused"
        must = "opens, shows a finished preview within 30 s and all of its text in the source, and one typed letter and ⌘S change that letter only" \
            if text else "is no text: the app does not open it, and says why"
        ALL.append(Row(f"file-{name}", "each file", f"`{json.dumps(path, ensure_ascii=False)[1:-1]}` {must}",
                       functools.partial(opened if text else refused, item=item)))


def opened(app, item):
    """All three parts run, so that a fault of the preview does not hide one of the save."""
    app.launch(item["path"], title=item.get("title"))
    faults = []
    for part in (preview, source, save):
        try:
            part(app, item)
        except Fault as fault:
            faults.append(f"{part.__name__}: {fault}")
    check(not faults, "; ".join(faults))


def codec(item):
    return CODECS.get(item["charset"], item["charset"])


def plain(text):
    """The text without what an editor may show in its own way: line endings, the mark at the start, characters that cannot be shown."""
    text = text.replace("\r\n", "\n").replace("\r", "\n").lstrip("\ufeff")
    return re.sub("[\0\u2400\ufffd]+", "?", text)


def straight(text):
    """The preview shows typographic marks for the plain ones."""
    return text.translate({0x2018: "'", 0x2019: "'", 0x201C: '"', 0x201D: '"', 0x2026: "..."})


def content(app, item):
    return plain(app.bytes(item["path"]).decode(codec(item), "replace"))


def same(seen, expected):
    at = len(os.path.commonprefix([seen, expected]))
    check(seen == expected, f"the editor holds {len(seen)} characters, the file {len(expected)}; at {at} it shows {seen[at:at + 30]!r}, "
                            f"not {expected[at:at + 30]!r}")


def refused(app, item):
    app.launch(item["path"], wait_window=False)
    app.alert(os.path.splitext(os.path.basename(item["path"]))[0])
    check(app.running, "the app ended")


def source(app, item):
    if not app.pane(True):
        app.key("cmd+u")
    area = app.source()
    if item["bytes"] == 0:
        return check(area.read() == "", "the empty file has text")
    if item["opens"] == "damaged":
        check(area.read(0, 200).strip(), "the editor is empty")
    elif item["bytes"] > MAPPED:
        same(plain(area.read(0, 200))[:190], content(app, item)[:190])
    else:
        same(plain(area.read()), content(app, item))
    if area.read(0, 200).strip():
        if app.vm.pictures:
            wait("text on the screen", lambda: area.ink() > 0, 10)


def preview(app, item):
    if item["bytes"] > NO_PREVIEW or not re.search(r"\.(md|markdown|mdown)$", item["path"], re.I):  # plain text opens in the source
        return
    text = content(app, item)
    if not text.strip():
        app.gone("AXBusyIndicator", limit=10)
    else:
        area = app.preview(30)
        if app.vm.pictures:
            wait("text on the screen", lambda: area.ink() > 0, 10)
        if item["opens"] == "text" and item["path"].startswith(("writing-systems", "encodings", "real-life")):
            shown, text = straight(plain(area.read())), straight(text)
            lines = [line for line in text.split("\n") if not re.search(r"[<>()\[\]`*_|&\\:~={}#$-]", line)]
            lost = [word for line in lines for word in line.split() if word not in shown and "?" not in word]
            check(not lost, f"{len(lost)} words of the text are not in the preview: {lost[:4]}")
    begin = time.time()
    app.look()
    check(time.time() - begin < 2, f"the app needed {time.time() - begin:.1f} s for an answer")


def save(app, item):
    name = item["path"]
    if "read-only" in name:
        return
    before = app.bytes(name)
    area = app.source()
    app.click(area)
    app.key("cmd+up")
    app.type("Q")
    if item["bytes"] > MAPPED:  # read-only: neither the letter nor ⌘S may reach the disk
        app.key("cmd+s")
        time.sleep(2)
        after = app.bytes(name)
        return check(after == before, f"the read-only file changed: {shorten(after, before)}")
    wait("the letter", lambda: area.read(0, 4).lstrip("\ufeff")[:1] == "Q", 20)  # one line of 5 MB takes 4 to 8 s
    mark, charset = next(((mark, charset) for mark, charset in MARKS if before.startswith(mark)), (b"", codec(item)))
    app.save(name, mark + "Q".encode(charset) + before[len(mark):], 20)

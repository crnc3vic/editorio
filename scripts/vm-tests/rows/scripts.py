"""Every script a user may write in: input, the caret, selection and delete."""

import time
import unicodedata

from kit import Broken, Fault, Skip, check, units, wait
from . import each, row

SCRIPTS = {
    "german": "Größe, Übermaß, Straße, ẞ", "croatian": "Čovjek žvače đumbir, šećer, ljiljan", "french": "L’été, où, cœur, « naïf »",
    "vietnamese": "Tiếng Việt: đường, nghỉ, ước", "cyrillic": "Съешь ещё этих мягких булок", "greek": "Ξεσκεπάζω τὴν ψυχοφθόρα",
    "arabic": "مرحبا بالعالم، كيف حالك؟", "arabic-marks": "بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ", "hebrew": "שלום עולם, מה שלומך?",
    "mixed-direction": "abc שלום 123 مرحبا xyz", "hindi": "नमस्ते दुनिया, क्षत्रिय", "thai": "สวัสดีชาวโลก ภาษาไทยที่นี่", "tamil": "வணக்கம் உலகம்",
    "chinese": "你好，世界。漢字與汉字", "japanese": "こんにちは世界、カタカナ ﾊﾝｶｸ", "korean": "안녕하세요 세계", "korean-jamo": "한글",
    "emoji": "😀 🎉 🚀 ❤️ ☺︎", "emoji-joined": "👩‍👩‍👧‍👦 👩🏽‍🚀 🏳️‍🌈 👨‍💻", "flags": "🇭🇷 🇩🇪 🏴󠁧󠁢󠁳󠁣󠁴󠁿", "stacked-marks": "Z͑ͫ̓a̎̍l̀́g̃o e\u0301\u0302\u0303",
    "rare-planes": "𝒳𝔘 𠮷野家 𐍈 🜁", "no-width": "a\u200bb\u200dc\u2060d", "wide-spaces": "a\u00a0b\u2003c\u3000d",
}


@each(SCRIPTS, "scripts", "{}: paste, undo, redo and save keep every character")
def paste(app, text):
    app.note("")
    app.paste(text)
    app.text_is(text)
    app.key("cmd+z")
    app.text_is("")
    app.key("cmd+shift+z")
    app.text_is(text)
    app.save("note.md", text)


@each(SCRIPTS, "scripts", "{}: typed characters arrive in the right order")
def type(app, text):
    app.note("")
    app.type(text, delay=0.02)
    app.text_is(text)


CLUSTERS = {"family": "👩‍👩‍👧‍👦", "skin-tone": "👍🏽", "astronaut": "👩🏽‍🚀", "rainbow-flag": "🏳️‍🌈", "flag": "🇭🇷", "two-flags": ("🇭🇷", "🇩🇪"),
            "heart": "❤️", "keycap": "1️⃣", "scotland": "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "stacked": "e\u0301\u0302\u0303", "zalgo": "Z\u0351\u036b\u0343", "hangul-jamo": "\u1112\u1161\u11ab",
            "rare-han": "𠮷", "hebrew-points": "שָּׁ", "crlf-free-tab": "\t"}


@each(CLUSTERS, "caret", "{}: the caret steps over it in one move, and one Delete removes what it should")
def caret(app, *parts):
    text = "a" + "".join(parts) + "b"
    area = app.note(text)
    app.key("cmd+up")
    stops = [0]
    for part in ("a", *parts, "b"):
        stops.append(stops[-1] + units(part))
        app.key("right")
        wait(f"the caret at {stops[-1]}", lambda: area.selection == (stops[-1], 0), 4)
    for stop in reversed(stops[:-1]):
        app.key("left")
        wait(f"the caret back at {stop}", lambda: area.selection == (stop, 0), 4)
    app.key("right")
    app.key("shift+right")
    wait("the whole character selected", lambda: area.selection == (1, units(parts[0])), 4)
    app.key("delete")
    app.text_is("a" + "".join(parts[1:]) + "b")
    app.key("cmd+z")
    app.text_is(text)
    app.key("cmd+down", "left")
    app.key("delete")
    left = wait("one Delete", lambda: (lambda now: now if now != text else None)(area.read()), 4)
    try:
        left.encode("utf-8")
    except UnicodeEncodeError:
        check(False, f"half a character is left: {left!r}")
    marks_only = all(unicodedata.combining(char) or char in "\u1161\u11ab" for char in parts[-1][1:]) and len(parts[-1]) > 1
    allowed = ["a" + "".join(parts[:-1]) + "b"] + (["a" + parts[-1][:-1] + "b"] if marks_only else [])
    check(left in allowed, f"Delete left {left!r}")


RARE = {"han": "𠮷", "mathematics": "𝒜", "gothic": "𐌰", "cuneiform": "𒀀", "adlam": "𞤀", "music": "𝄞", "emoji": "😀"}


@each(RARE, "scripts", "A character outside the first 65,536 of Unicode shows in the source ({})")
def rare(app, char):
    area = app.note(f"a{char}b\n")
    start, end = area.bounds(0, 1), area.bounds(1 + units(char), 1)
    gap = end[0] - start[0] - start[2] if char != RARE["adlam"] else abs(end[0] - start[0])
    check(gap > 2, f"there is no room for {char} between a and b: {start}, {end}")


@row("caret", "A click behind an emoji puts the caret behind it, never inside")
def caret_click_emoji(app):
    text = "👩‍👩‍👧‍👦🇭🇷👍🏽e\u0301x"
    area = app.note(text)
    edges = {0}
    for part in ("👩‍👩‍👧‍👦", "🇭🇷", "👍🏽", "e\u0301", "x"):
        edges.add(max(edges) + units(part))
    box = area.bounds(0, units(text))
    for step in range(12):
        app.click((box[0] + 2 + (box[2] - 4) * step / 11, box[1] + box[3] / 2))
        place = area.selection
        check(place[0] in edges and place[1] == 0, f"the caret is at {place}, inside a character; the edges are {sorted(edges)}")


@row("caret", "In right-to-left text the caret walks through every place and Home and End work")
def caret_rtl(app):
    text = "שלום עולם"
    area = app.note(text)
    app.key("cmd+up")
    seen = set()
    for _ in range(len(text) + 1):
        seen.add(area.selection[0])
        app.key("left")
        wait("a move", lambda: area.selection[0] not in seen or area.selection[0] == len(text), 3)
    check(len(seen) == len(text) + 1, f"the caret stopped at {sorted(seen)}")
    app.key("cmd+up")
    app.type("א")
    app.text_is("א" + text)


@row("caret", "Delete at the end removes Hebrew and Arabic letters one by one")
def caret_rtl_delete(app):
    app.note("abc שלום")
    app.key("cmd+down", "delete", "delete")
    app.text_is("abc של")


@row("scripts", "Dead keys write accents: ⌥e e, ⌥u u, ⌥n n")
def dead_keys(app):
    app.note("")
    for dead, letter in (("e", "e"), ("u", "u"), ("n", "n")):
        app.key(f"opt+{dead}", letter)
    app.text_is("éüñ")


def input_method(app, ident):
    """Selects an input method, and gives the keyboard back to the app when the method writes.

    macOS starts the program of a method when a text with the keyboard needs it, and the first keys are lost meanwhile.
    The preview is no such text, and Finder has none. So the method starts in TextEdit, before the app's own turn."""
    state = app.vm.ask("input", select=ident)
    if not state.get("ok") or state["current"] != ident:
        raise Skip(f"the VM has no input source {ident}")
    app.vm.shell(": > /tmp/vm-tests-input.txt")

    def writes():
        node = area()
        if node and node.get("count") and not (app.vm.ask("text", id=node["id"], location=0, length=node["count"])["value"] or "").isascii():
            return True
        app.type("ka \n", delay=0.08)  # か in Japanese, 卡 in Chinese
        return False
    try:
        area = app.textedit("/tmp/vm-tests-input.txt")
        wait("the input method writes in TextEdit", writes, 20, every=1)
    except Fault as fault:
        raise Broken(f"{ident} does not start in the VM: {fault}") from None
    app.front()  # a program takes a new input source when it comes to the front
    time.sleep(0.5)


@row("scripts", "The Japanese input method writes 日本語 in the source")
def input_japanese(app):
    area = app.note("")
    input_method(app, "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese")
    app.type("nihongo", delay=0.08)
    wait("the kana", lambda: "にほんご" in area.read() or "日本語" in area.read(), 8)
    app.key("space")
    wait("the kanji", lambda: "日本語" in area.read(), 8)
    app.key("return")
    app.type("desu", delay=0.08)
    app.key("return")
    app.vm.ask("input", select="com.apple.keylayout.US")
    app.text_is("日本語です")
    app.key("cmd+s")
    app.saved("note.md", "日本語です")


@row("scripts", "The Chinese input method writes 你好 in the source")
def input_chinese(app):
    area = app.note("")
    input_method(app, "com.apple.inputmethod.SCIM.ITABC")
    app.type("nihao", delay=0.08)
    app.key("space")
    wait("the characters", lambda: area.read() == "你好", 8)
    app.vm.ask("input", select="com.apple.keylayout.US")


@row("scripts", "The Japanese input method can start in the preview")
def input_japanese_preview(app):
    app.write("note.md", "alpha\n")
    area = app.open_preview("note.md")
    input_method(app, "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese")
    box = area.bounds(0, 1)
    app.click((box[0] + 1, box[1] + box[3] / 2))
    app.type("nihongo", delay=0.15)
    app.key("space")
    source = app.source()
    wait("the kanji", lambda: "日本語" in source.read(), 8)
    app.key("return")
    app.vm.ask("input", select="com.apple.keylayout.US")
    app.text_is("日本語alpha\n")

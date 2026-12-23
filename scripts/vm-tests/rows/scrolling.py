"""Scrolling to every place of large files, with the wheel and the keys."""

import time

from kit import Fault, check, settle, wait
from . import each, row

BIG = {"2MB": "01-mixed-2MB.md", "15MB": "02-mixed-15MB.md", "60MB": "03-mixed-60MB.md"}
PLACES = {**{f"{size}-source": (name, True) for size, name in BIG.items()}, "2MB-preview": (BIG["2MB"], False)}


def open_area(app, name, source):
    return app.open_source(name) if source else app.open_preview(name)


def last_words(app, name):
    lines = [line for line in app.vm.shell(f"tail -c 2000 '{app.path(name)}'").split("\n") if line.strip()]
    return lines[-1].strip("#> |-*`").split("|")[-1].strip()[-20:]


def at_end(app, area, words):
    """The last words of the file are on the screen."""
    def probe():
        start, length = area.visible
        try:
            return words in area.read(start, length)
        except Fault:  # the editor of a large file changed its part of the text just now
            return False
    return probe


@each(PLACES, "scroll", "{}: ⌘↓ goes to the last line, and ⌘↑ back to the first")
def scroll_keys(app, name, source):
    area = open_area(app, name, source)
    words = last_words(app, name)
    app.click(area)
    app.key("cmd+down")
    wait(f"the last words {words!r} in sight", at_end(app, area, words), 15)
    app.key("cmd+up")
    wait("the first line in sight", lambda: area.visible[0] == 0, 15)
    wait("text on the screen", lambda: area.ink() > 0.01, 5)


@each(PLACES, "scroll", "{}: the wheel reaches the last line, and the text is drawn on the way")
def scroll_wheel(app, name, source):
    area = open_area(app, name, source)
    words = last_words(app, name)
    app.wheel(area, 5, times=20)
    wait("text on the screen after the first turns", lambda: area.ink() > 0.01, 3)
    end = time.time() + 75
    probe = at_end(app, area, words)
    while not probe() and time.time() < end:
        app.wheel(area, 20000, times=40, gap=0.004)
        check(wait("text on the screen", lambda: area.ink() > 0.002, 6), "")
    check(probe(), f"after 75 s of wheel the window shows characters {area.visible}")


@each(PLACES, "scroll", "{}: Page Down shows the next page without a gap, and Page Up comes back")
def scroll_pages(app, name, source):
    area = open_area(app, name, source)
    app.click(area)
    first = settle(lambda: area.visible)
    app.key("pagedown")
    wait("the next page", lambda: area.visible[0] > first[0], 5)
    second = settle(lambda: area.visible)
    check(second[0] <= first[0] + first[1] + 2, f"a gap: {first}, then {second}")
    app.key("pagedown", times=5)
    settle(lambda: area.visible)
    app.key("pageup", times=6)
    wait("the first page", lambda: area.visible[0] <= 5, 5)


@row("scroll", "Lines of more than 1 MB: the end of the line can be reached and is drawn")
def scroll_long_line(app):
    name = "04-long-lines-no-newlines.md"
    area = app.open_source(name)
    words = last_words(app, name)
    app.click(area)
    app.key("cmd+down")
    wait("the last words in sight", at_end(app, area, words), 20)
    wait("text on the screen", lambda: area.ink() > 0.002, 6)


@row("scroll", "The caret keys scroll the caret into view after a wheel turn")
def scroll_caret_back(app):
    area = app.open_source(BIG["2MB"])
    app.click(area)
    place = area.selection[0]
    app.wheel(area, 5, times=200)
    away = settle(lambda: area.visible)
    check(away[0] > place, "the wheel did not move the text")
    app.key("right")
    wait("the caret in sight", lambda: area.visible[0] <= area.selection[0] <= sum(area.visible), 5)

"""The minimap: its picture, its box, and going to a place with it. The rules are in docs/design/minimap.md."""

from kit import check, settle, wait
from . import each, row
from .scrolling import BIG, PLACES, at_end, last_words, open_area


def strip_of(app, area):
    """From the text to the right edge of the window: its width follows from the pane."""
    x, y, width, height = area.frame
    window_x, _, window_width, _ = app.window().frame
    return [x + width, y, window_x + window_width - x - width, height]


def column(app, strip):
    """The pixels near the right edge of the strip, where a row seldom has text."""
    x, y, width, height = strip
    return app.vm.ask("column", x=x + width - 18, y=y, h=height)["values"]


def box(app, area):
    """Top and height of the box. It shows only under the pointer: the pointer goes there, and leaves first."""
    strip = strip_of(app, area)
    x, y, width, height = strip
    app.move((x - 200, y + height / 2))
    plain = settle(lambda: column(app, strip), quiet=0.4)
    app.move((x + width / 2, y + height - 3))
    settle(lambda: column(app, strip), quiet=0.3)
    seen = column(app, strip)
    rows = [index for index, (before, after) in enumerate(zip(plain, seen)) if abs(before - after) > 6]
    check(rows, "the minimap shows no box under the pointer")
    return rows[0], rows[-1] - rows[0] + 1


@each(PLACES, "minimap", "{}: a drag of the minimap box to the bottom shows the last line, and back to the top the first")
def minimap_drag(app, name, source):
    area = open_area(app, name, source)
    words = last_words(app, name)
    x, y, width, height = strip_of(app, area)
    top, size = wait("the box", lambda: box(app, area), 30)
    grip = (x + width / 2, y + top + size / 2)
    app.drag(grip, (grip[0], y + height + 40), seconds=1.2, steps=60, rest=0.3)
    wait(f"the last words {words!r} in sight", at_end(app, area, words), 10)
    wait("text on the screen", lambda: area.ink() > 0.005, 6)
    top, size = box(app, area)
    grip = (x + width / 2, y + top + size / 2)
    app.drag(grip, (grip[0], y - 40), seconds=1.2, steps=60, rest=0.3)
    wait("the first line in sight", lambda: area.visible[0] < 80, 10)


@each(PLACES, "minimap", "{}: the box keeps its height and only moves down while you scroll")
def minimap_steady(app, name, source):
    area = open_area(app, name, source)
    seen = [wait("the box", lambda: box(app, area), 30)]
    for _ in range(12):
        app.wheel(area, 40, times=12)
        seen.append(box(app, area))
    heights = [size for _, size in seen]
    check(max(heights) - min(heights) <= 1, f"the heights are {heights}")
    tops = [top for top, _ in seen]
    check(all(after >= before for before, after in zip(tops, tops[1:])), f"the box jumped: {tops}")


@each(PLACES, "minimap", "{}: a click in the minimap brings that part to the middle of the window, under the box")
def minimap_click(app, name, source):
    area = open_area(app, name, source)
    x, y, width, height = strip_of(app, area)
    wait("the box", lambda: box(app, area), 30)
    app.click((x + width / 2, y + height * 0.75))
    start = settle(lambda: area.visible)
    check(start[0] > 0, "the document did not move")
    wait("text on the screen", lambda: area.ink() > 0.01, 5)


@row("minimap", "The minimap draws the shape of the text for its full height in the 2 MB file")
def minimap_drawn(app):
    area = app.open_source(BIG["2MB"])
    strip = strip_of(app, area)
    wait("the drawing in every part", lambda: min(app.pixels(strip, bands=8)["bands"]) > 0.02, 15)


@row("minimap", "The box of the minimap shows only while the pointer is over it")
def minimap_box(app):
    area = app.open_source(BIG["2MB"])
    strip = strip_of(app, area)
    x, y, width, height = strip
    wait("the box", lambda: box(app, area), 30)
    away, over = (x - 200, y + height / 2), (x + width / 2, y + height - 3)
    app.move(away)
    before = settle(lambda: column(app, strip), quiet=0.6)
    app.move(over)
    shown = settle(lambda: column(app, strip), quiet=0.6)
    app.move(away)
    after = settle(lambda: column(app, strip), quiet=0.6)
    differ = lambda one, other: sum(abs(a - b) > 6 for a, b in zip(one, other))
    check(differ(before, shown) > 20, "no box under the pointer")
    check(differ(before, after) == 0, "the box stays when the pointer has left")


@row("minimap", "Hide Minimap hides it, and the app remembers that")
def minimap_hide(app):
    app.launch("14-bom.md")
    width = app.preview().frame[2]
    app.menu("View", "Hide Minimap")
    wait("the wider text", lambda: app.preview().frame[2] >= width + 20, 5)
    app.quit()
    app.launch("14-bom.md")
    wait("no minimap after a new start", lambda: app.preview().frame[2] >= width + 20, 5)
    app.menu("View", "Show Minimap")
    wait("the minimap", lambda: app.preview().frame[2] <= width + 5, 5)

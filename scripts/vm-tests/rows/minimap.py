"""The minimap: its picture, its slider, and going to a place with it."""

from kit import check, settle, wait
from . import each, row
from .scrolling import BIG, PLACES, at_end, last_words, open_area


def thumb(app, area):
    return app.slider([*minimap_of(app, area)])


def minimap_of(app, area):
    x, y, width, height = area.frame
    return [x + width, y, 100, height]


@each(PLACES, "minimap", "{}: a drag of the minimap slider to the bottom shows the last line, and back to the top the first")
def minimap_drag(app, name, source):
    area = open_area(app, name, source)
    words = last_words(app, name)
    x, y, width, height = minimap_of(app, area)
    top, size = wait("the slider", lambda: thumb(app, area), 15)
    grip = (x + width / 2, y + top + size / 2)
    app.drag(grip, (grip[0], y + height + 40), seconds=1.2, steps=60, rest=0.3)
    wait(f"the last words {words!r} in sight", at_end(app, area, words), 10)
    wait("text on the screen", lambda: area.ink() > 0.005, 6)
    top, size = thumb(app, area)
    grip = (x + width / 2, y + top + size / 2)
    app.drag(grip, (grip[0], y - 40), seconds=1.2, steps=60, rest=0.3)
    wait("the first line in sight", lambda: area.visible[0] < 80, 10)


@each(PLACES, "minimap", "{}: the slider keeps its height and only moves down while you scroll")
def minimap_steady(app, name, source):
    area = open_area(app, name, source)
    wait("the slider", lambda: thumb(app, area), 15)
    seen = [settle(lambda: thumb(app, area))]
    for _ in range(12):
        app.wheel(area, 40, times=12)
        seen.append(settle(lambda: thumb(app, area), quiet=0.4))
    heights = [size for _, size in seen]
    check(max(heights) - min(heights) <= max(3, 0.05 * max(heights)), f"the heights are {heights}")
    tops = [top for top, _ in seen]
    check(all(after >= before - 2 for before, after in zip(tops, tops[1:])), f"the slider jumped: {tops}")


@each(PLACES, "minimap", "{}: a click in the middle of the minimap goes to a place there and shows text")
def minimap_click(app, name, source):
    area = open_area(app, name, source)
    x, y, width, height = minimap_of(app, area)
    wait("the slider", lambda: thumb(app, area), 15)
    app.click((x + 40, y + height * 0.75))
    start = settle(lambda: area.visible)
    check(start[0] > 0, "the document did not move")
    wait("text on the screen", lambda: area.ink() > 0.01, 5)
    top, size = thumb(app, area)
    check(top <= height * 0.75 + 5, f"the slider went past the pointer (top {top})")


@row("minimap", "The minimap draws the shape of the text for its full height in the 2 MB file")
def minimap_drawn(app):
    area = app.open_source(BIG["2MB"])
    strip = minimap_of(app, area)
    wait("the drawing in every part", lambda: min(app.pixels(strip, bands=8)["bands"]) > 0.02, 15)


@row("minimap", "Hide Minimap hides it, and the app remembers that")
def minimap_hide(app):
    app.launch("14-bom.md")
    width = app.preview().frame[2]
    app.menu("View", "Hide Minimap")
    wait("the wider text", lambda: app.preview().frame[2] >= width + 60, 5)
    app.quit()
    app.launch("14-bom.md")
    wait("no minimap after a new start", lambda: app.preview().frame[2] >= width + 60, 5)
    app.menu("View", "Show Minimap")
    wait("the minimap", lambda: app.preview().frame[2] <= width + 5, 5)

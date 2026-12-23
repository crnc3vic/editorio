"""Tabs and windows."""

import re

from kit import check, settle, wait
from . import row


def three(app):
    for name in "abc":
        app.write(f"{name}.md", f"# Page {name}\n\ntext of {name}\n")
    app.launch("a.md")
    app.launch("b.md")
    app.launch("c.md")
    wait("three tabs", lambda: app.tab_names() == ["a.md", "b.md", "c.md"], 10)


def front(app, name):
    wait(f"{name} in front", lambda: f"Page {name}" in app.preview().read(), 10)


@row("tabs", "A click on a tab shows its document")
def tab_click(app):
    three(app)
    app.click(app.pill("a.md"))
    front(app, "a")


@row("tabs", "⌘1 to ⌘3, Next Tab and Previous Tab change the tab")
def tab_keys(app):
    three(app)
    app.key("cmd+1")
    front(app, "a")
    app.key("cmd+shift+]")
    front(app, "b")
    app.key("cmd+shift+[", "cmd+shift+[")
    front(app, "c")
    app.key("cmd+2")
    front(app, "b")


@row("tabs", "⌘T makes a new empty tab in the same window, ready to type")
def tab_new(app):
    three(app)
    app.key("cmd+t")
    wait("four tabs", lambda: len(app.tab_names()) == 4, 10)
    app.type("hello")
    app.text_is("hello")
    check(len(app.windows()) == 1, "a second window came")


@row("tabs", "⌘N makes a new document, ready to type")
def window_new(app):
    three(app)
    app.key("cmd+n")
    app.source()
    app.type("hello")
    app.text_is("hello")


@row("tabs", "⌘W closes only the tab in front")
def tab_close(app):
    three(app)
    app.key("cmd+2")
    front(app, "b")
    app.key("cmd+w")
    wait("two tabs", lambda: app.tab_names() == ["a.md", "c.md"], 10)
    check(app.running, "the app ended")


@row("tabs", "The close button on a tab closes that tab")
def tab_close_button(app):
    three(app)
    tab = app.pill("b.md")
    app.move(tab)
    row_y = tab.center[1]

    def button():
        return next((node for node in app.look() if node.role == "AXButton" and node.frame and abs(node.center[1] - row_y) < 8
                     and tab.frame[0] - 60 < node.center[0] < tab.frame[0] + tab.frame[2] + 70), None)
    app.click(wait("the close button under the pointer", button, 5))
    wait("two tabs", lambda: app.tab_names() == ["a.md", "c.md"], 10)


@row("tabs", "A tab dragged past its neighbour changes the order")
def tab_reorder(app):
    three(app)
    start, end = app.pill("a.md").center, app.pill("c.md").center
    app.drag(start, (end[0] + 20, end[1]), seconds=0.8, steps=40)
    wait("the new order", lambda: app.tab_names()[-1] == "a.md", 8)


@row("tabs", "A tab dragged out of the bar becomes a window of its own")
def tab_tear_off(app):
    three(app)
    start = app.pill("b.md").center
    app.drag(start, (start[0], start[1] + 60), (start[0] + 80, start[1] + 400), seconds=0.6)
    wait("two windows", lambda: len([node for node in app.windows() if ".md" in node.text]) == 2, 8)


@row("tabs", "The menu on a tab closes the other tabs")
def tab_menu(app):
    three(app)
    app.context_menu(app.pill("b.md"), "Close Other Tabs")
    wait("one tab", lambda: app.tab_names() == ["b.md"], 10)


@row("tabs", "The menu on a tab closes the tabs to its right")
def tab_menu_right(app):
    three(app)
    app.context_menu(app.pill("b.md"), "Close Tabs to the Right")
    wait("two tabs", lambda: app.tab_names() == ["a.md", "b.md"], 10)


@row("tabs", "The menu on a tab copies the path of its file")
def tab_menu_path(app):
    three(app)
    app.context_menu(app.pill("b.md"), "Copy Path")
    wait("the path on the pasteboard", lambda: app.vm.ask("pasteboard")["text"] == app.path("b.md"), 5)


@row("tabs", "Each tab keeps its own view, caret and place")
def tab_state(app):
    app.write("long.md", "".join(f"line {number}\n\n" for number in range(400)))
    app.write("b.md", "# Page b\n")
    area = app.open_source("long.md")
    area.click("line 150")
    place = area.selection
    app.launch("b.md")
    front(app, "b")
    app.key("cmd+1")
    area = app.source()
    wait("the caret where it was", lambda: area.selection == place, 5)
    top = settle(lambda: area.visible)
    check(top[0] <= place[0] <= top[0] + top[1], f"the caret at {place[0]} is out of sight ({top})")


@row("tabs", "With twenty tabs each one can still be reached")
def tab_many(app):
    names = [f"n{number:02}.md" for number in range(20)]
    for name in names:
        app.write(name, f"# Page {name[:-3]}\n")
    app.launch(*names)
    wait("twenty tabs", lambda: len(app.tab_names()) == 20, 20)
    seen = [app.window().get("title")]
    for _ in range(20):
        app.key("cmd+shift+]")
        seen.append(wait("the next tab", lambda: (lambda title: title if title != seen[-1] else None)(app.window().get("title")), 5))
    check(set(seen) == set(names) and seen[0] == seen[-1], f"twenty steps went to {seen}")
    app.key("cmd+1")
    wait("the first tab", lambda: app.window().get("title") == names[0], 10)
    window = app.window().frame
    pill = app.pill(names[0]).frame
    check(window[0] <= pill[0] and pill[0] + pill[2] <= window[0] + window[2] - 200, "the active tab is out of sight")


@row("tabs", "Close Window closes all tabs, and the app can open a file again")
def window_close(app):
    three(app)
    app.key("cmd+shift+w")
    wait("no window", lambda: not app.running or not app.windows(), 10)  # the app ends with its last window
    app.launch("a.md")
    front(app, "a")


@row("tabs", "An edited tab shows a mark until it is saved")
def tab_edited_mark(app):
    app.note("alpha\n")
    tab = app.pill("note.md").frame
    area = [tab[0] - 24, tab[1], 22, tab[3]]
    app.pixels(area, keep="clean")
    app.type("x")
    wait("the mark", lambda: app.pixels(area, compare="clean")["changed"] > 0.02, 5)
    app.key("cmd+s")
    wait("the mark gone", lambda: app.pixels(area, compare="clean")["changed"] < 0.005, 10)


@row("tabs", "The Window menu lists the open documents")
def window_menu(app):
    three(app)
    app.click(app.menu_item("Window", bar=True))
    app.menu_item("Next Tab")
    names = [node.get("title", "") for node in app.menu_nodes() if node.role == "AXMenuItem"]
    app.key("escape", "escape")
    check(any(re.search(r"c\.md", name) for name in names), "the document in front is not in the Window menu")

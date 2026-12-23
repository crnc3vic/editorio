"""How fast the app is, and what it takes from the Mac."""

import time

from kit import check, wait
from . import row
from .scrolling import BIG


@row("performance", "Scrolling the 2 MB source does not block the app for more than a second")
def scroll_quick(app):
    area = app.open_source(BIG["2MB"])
    slowest = 0
    for _ in range(30):
        app.wheel(area, 200, times=10, gap=0.002)
        begin = time.time()
        area.visible
        slowest = max(slowest, time.time() - begin)
    check(slowest < 1.0, f"one answer took {slowest:.2f} s")


@row("performance", "With the 2 MB file open and no input, the app rests")
def idle(app):
    app.open_preview("01-mixed-2MB.md")
    time.sleep(6)
    first = app.vm.shell(f"ps -o cputime= -p {app.pid}").strip()
    time.sleep(10)
    second = app.vm.shell(f"ps -o cputime= -p {app.pid}").strip()

    def seconds(text):
        minutes, rest = text.rsplit(":", 1)
        return int(minutes.split(":")[-1]) * 60 + float(rest)
    used = seconds(second) - seconds(first)
    check(used < 1.0, f"the app used {used:.1f} s of processor time in 10 s")


@row("performance", "The 60 MB file opens within 5 s and with less than 1 GB of memory")
def memory(app):
    begin = time.time()
    app.launch("03-mixed-60MB.md")
    app.source()
    took = time.time() - begin
    check(took < 5, f"it took {took:.1f} s")
    used = int(app.vm.shell(f"ps -o rss= -p {app.pid}")) / 1024
    check(used < 1024, f"the app uses {used:.0f} MB")


@row("performance", "Ten large files, one after the other, do not fill the memory")
def memory_many(app):
    for _ in range(5):
        for name in ("01-mixed-2MB.md", "02-mixed-15MB.md"):
            app.launch(name)
            app.wait_tab(name)
            app.key("cmd+w")
            time.sleep(0.5)
    app.launch("14-bom.md")
    used = wait("less than 1.5 GB", lambda: int(app.vm.shell(f"ps -o rss= -p {app.pid}")) / 1024 < 1500, 20)
    check(used, "")

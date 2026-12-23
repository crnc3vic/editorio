"""The VM, and what a user does in it: the vocabulary that the rows are written in."""

import json
import os
import re
import shlex
import shutil
import subprocess
import threading
import time
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
SHARE = "/Volumes/My Shared Files/vmtests"
BUNDLE = "com.editorio.app"


TART = ["arch", "-arm64", "tart"]  # a Python for Intel would start tart as an Intel program too, and that refuses to work


class Fault(AssertionError):
    """The app is not in the state that the row wants."""


class Final(Fault):
    """A fault that more waiting does not change."""


class Skip(Exception):
    """The VM cannot run this row; the text says what it lacks."""


class Broken(RuntimeError):
    """The test tool or the VM failed, so the row says nothing about the app."""


def check(condition, text):
    if not condition:
        raise Fault(text)


def wait(what, probe, limit=15, every=0.15):
    """Asks `probe` until it answers with something true, and returns that. The only way a row waits."""
    end = time.time() + limit
    last = None
    while True:
        try:
            last = probe()
            if last:
                return last
        except Final:
            raise
        except Fault as fault:
            last = str(fault)
        if time.time() > end:
            raise Fault(f"not within {limit} s: {what}" + (f" (last: {str(last)[:200]})" if last else ""))
        time.sleep(every)


def settle(probe, quiet=0.6, limit=20):
    """Asks `probe` until its answer stays the same for `quiet` seconds, and returns it."""
    end = time.time() + limit
    last, since = probe(), time.time()
    while time.time() < end:
        time.sleep(0.12)
        now = probe()
        if now != last:
            last, since = now, time.time()
        elif time.time() - since >= quiet:
            return now
    raise Fault(f"the state never came to rest within {limit} s (last: {str(last)[:200]})")


class VM:
    """One clone, and the driver that runs in it."""

    def __init__(self, name, share):
        self.name, self.share = name, share
        self.pictures = True
        self.process = None
        self.lock = threading.Lock()
        self.count = int(time.time() * 1000)

    def fresh(self, ending):
        """A name for the shared folder that was never used: the VM keeps the old bytes of a file that is written again."""
        self.count += 1
        return f"x{self.count}{ending}"

    @staticmethod
    def clone(image, name, share, log):
        subprocess.run([*TART, "clone", image, name], check=True)
        vm = VM(name, share)
        try:
            vm.start(log)
        except BaseException:  # Ctrl-C too: the clone is ours, and it is large
            vm.delete()
            raise
        return vm

    def start(self, log):
        output = open(log, "w")
        subprocess.Popen([*TART, "run", "--no-graphics", "--no-clipboard", f"--dir=vmtests:{self.share}", self.name],
                         stdin=subprocess.DEVNULL, stdout=output, stderr=output, start_new_session=True)
        end = time.time() + 180
        while time.time() < end:
            ready = subprocess.run([*TART, "exec", self.name, "sh", "-c", f"test -d '{SHARE}' && pgrep -x Finder"],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if ready.returncode == 0:
                return
            time.sleep(2)
        raise Broken(f"the VM did not start: see {log}. macOS runs two macOS VMs at a time.")

    def delete(self):
        self.close()
        subprocess.run([*TART, "stop", self.name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run([*TART, "delete", self.name], check=True)

    def open(self):
        name = self.fresh(".driver")
        shutil.copy(os.path.join(self.share, "driver"), os.path.join(self.share, name))
        subprocess.run([*TART, "exec", self.name, "sh", "-c", "pkill -x vm-tests-driver; rm -f /tmp/vm-tests-driver; "
                        f"cp '{SHARE}/{name}' /tmp/vm-tests-driver && chmod +x /tmp/vm-tests-driver"], check=True)
        os.remove(os.path.join(self.share, name))
        self.process = subprocess.Popen([*TART, "exec", "-i", self.name, "/tmp/vm-tests-driver"], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    def close(self):
        if self.process:
            self.process.stdin.close()
            self.process.kill()
            self.process = None

    def ask(self, op, limit=90, **request):
        """One request to the driver, and its answer."""
        if not self.pictures and op in ("shot", "pixels", "column", "read"):
            raise Skip("needs a picture of the screen")
        if not self.process:
            self.open()
        request["op"] = op
        spill = self.fresh(".json")
        request["spill"] = f"{SHARE}/{spill}"
        with self.lock:
            timer = threading.Timer(limit, self.process.kill)
            timer.start()
            try:
                self.process.stdin.write(json.dumps(request).encode() + b"\n")
                self.process.stdin.flush()
                line = self.process.stdout.readline()
            except (BrokenPipeError, OSError):
                line = b""
            finally:
                timer.cancel()
        if not line:
            self.process = None
            raise Broken(f"the driver gave no answer to '{op}' within {limit} s")
        try:
            answer = json.loads(line)
        except ValueError:
            self.close()
            raise Broken(f"the driver's answer to '{op}' is damaged") from None
        if answer.get("spilled"):
            with open(os.path.join(self.share, spill), "rb") as file:
                answer = json.loads(file.read())
            os.remove(os.path.join(self.share, spill))
        if "error" in answer:
            raise Fault(f"{op}: {answer['error']}")
        return answer

    def shell(self, command, limit=60, ok=True):
        answer = self.ask("shell", command=command, timeout=limit, limit=limit + 20)
        if ok and answer["code"] != 0:
            raise Broken(f"`{command[:120]}` failed with {answer['code']}: {answer['out'][-300:]}")
        return answer["out"]

    def tree(self, **request):
        """The accessibility tree of a program, as nodes."""
        return [Node(node) for node in self.ask("tree", **request)["nodes"]]


class Node(dict):
    """One element of the accessibility tree. Any attribute can be missing, the role too: only `id`, `parent` and `depth` are always there."""

    @property
    def role(self):
        return self.get("role", "")

    @property
    def text(self):
        parts = [self.get(key) for key in ("title", "label", "value", "ident", "help")]
        return " | ".join(str(part) for part in parts if part not in (None, ""))

    @property
    def is_message(self):
        """A message box, and not a document whose name holds the word."""
        return "alert" in self.text.split(" | ")

    @property
    def frame(self):
        if "pos" not in self or "size" not in self:
            return None
        return self["pos"] + self["size"]

    @property
    def center(self):
        x, y, width, height = self.frame
        return x + width / 2, y + height / 2

    @property
    def on(self):
        return self.get("value") in (1, True, "1")

    def __hash__(self):
        return id(self)


class Text:
    """A text area of the app: the source editor or the preview."""

    def __init__(self, app, node):
        self.app, self.vm, self.node, self.id = app, app.vm, node, node["id"]

    def get(self, name):
        return self.vm.ask("get", id=self.id, name=name)["value"]

    @property
    def length(self):
        return self.get("AXNumberOfCharacters") or 0

    @property
    def selection(self):
        """(start, length), in UTF-16 units."""
        return tuple(self.get("AXSelectedTextRange") or (0, 0))

    @property
    def selected(self):
        return self.get("AXSelectedText") or ""

    @property
    def visible(self):
        return tuple(self.get("AXVisibleCharacterRange") or (0, 0))

    @property
    def frame(self):
        """The part of the text that shows: the scroll area around it."""
        parent = self.app.nodes_by_id.get(self.node["parent"])
        inner = self.node.frame
        while parent is not None and parent.role != "AXScrollArea":
            parent = self.app.nodes_by_id.get(parent["parent"])
        outer = parent.frame if parent is not None else inner
        x, y = max(inner[0], outer[0]), max(inner[1], outer[1])
        return [x, y, min(inner[0] + inner[2], outer[0] + outer[2]) - x, min(inner[1] + inner[3], outer[1] + outer[3]) - y]

    @property
    def center(self):
        x, y, width, height = self.frame
        return x + width / 2, y + height / 2

    def read(self, start=0, length=None):
        length = self.length - start if length is None else min(length, self.length - start)
        return self.vm.ask("text", id=self.id, location=start, length=length)["value"] or "" if length > 0 else ""

    def find(self, text, start=0):
        """The UTF-16 place of `text`, or a Fault."""
        whole = self.read(start)
        index = whole.find(text)
        check(index >= 0, f"the text area does not hold {text!r}")
        return start + units(whole[:index])

    def bounds(self, start, length=1):
        return self.vm.ask("bounds", id=self.id, location=start, length=length)["value"]

    def spot(self, text, start=0):
        """The middle of `text` on the screen, scrolled into view first."""
        place = self.find(text, start)
        return self.place(place, units(text))

    def place(self, start, length=1):
        x, y, width, height = self.frame
        for _ in range(60):
            box = self.bounds(start, length)
            if y + 4 <= box[1] + box[3] / 2 <= y + height - 4:
                return box[0] + box[2] / 2, box[1] + box[3] / 2
            lines = max(1, min(40, abs(box[1] - y - height / 2) / 40))
            self.app.wheel(self.center, lines if box[1] > y else -lines)
            time.sleep(0.05)
        raise Fault(f"the text at {start} does not scroll into view")

    def click(self, text=None, count=1, **more):
        self.app.click(self.spot(text) if text else self.center, count=count, **more)

    def caret(self, place):
        """Puts the caret somewhere through accessibility, for rows whose subject is not the click."""
        self.vm.ask("select", id=self.id, location=place, length=0)
        wait(f"the caret at {place}", lambda: self.selection == (place, 0))

    def ink(self):
        return self.app.pixels(self.frame)["ink"]


def units(text):
    return len(text.encode("utf-16-le", "surrogatepass")) // 2


class App:
    """Editorio in the VM, driven as a user does."""

    def __init__(self, vm, folder, home="/tmp"):
        self.vm, self.folder = vm, folder
        self.pid = None
        self.nodes, self.nodes_by_id = [], {}

    # Life

    def find_pid(self):
        out = self.vm.shell("pgrep -x Editorio || true").split()
        self.pid = int(out[0]) if out else None
        return self.pid

    @property
    def running(self):
        return self.find_pid() is not None

    def launch(self, *files, wait_window=True, title=None, limit=40):
        """Starts the app, or hands it files, the way Finder does."""
        names = " ".join(shlex.quote(self.path(file)) for file in files)
        self.vm.shell(f"open -a \"$HOME/Applications/Editorio.app\" {names} </dev/null >/dev/null 2>&1")
        wait("the app runs", self.find_pid, limit)
        if wait_window:
            wait("a window", lambda: self.windows(), limit)
            self.front()
            for file in files[-1:]:
                self.wait_tab(title or os.path.basename(file), limit)
        return self

    def front(self):
        self.vm.ask("apps", activate=self.pid)
        wait("Editorio in front", lambda: self.vm.ask("apps")["front"] == BUNDLE, 10)

    def kill(self):
        self.vm.shell("pkill -9 -x Editorio; for i in $(seq 100); do pgrep -x Editorio >/dev/null || exit 0; sleep 0.05; done; exit 1")
        self.pid = None

    def quit(self, limit=15):
        self.key("cmd+q")
        wait("the app ends", lambda: not self.running, limit)

    def path(self, name):
        return name if name.startswith("/") else f"{self.folder}/{name}"

    # Files

    def bytes(self, name):
        """The bytes of a file on the VM's disk."""
        shared = self.vm.fresh(".out")
        self.vm.shell(f"cp {shlex.quote(self.path(name))} '{SHARE}/{shared}'")
        target = os.path.join(self.vm.share, shared)
        with open(target, "rb") as file:
            content = file.read()
        os.remove(target)
        return content

    def disk(self, name):
        return self.bytes(name).decode("utf-8", "replace")

    def write(self, name, content, append=False):
        """Changes a file from outside the app, as another program does."""
        content = content.encode() if isinstance(content, str) else content
        shared = self.vm.fresh(".in")
        with open(os.path.join(self.vm.share, shared), "wb") as file:
            file.write(content)
        self.vm.shell(f"mkdir -p \"$(dirname {shlex.quote(self.path(name))})\" && cat '{SHARE}/{shared}' {'>>' if append else '>'} {shlex.quote(self.path(name))}")
        os.remove(os.path.join(self.vm.share, shared))
        return name

    def exists(self, name):
        return self.vm.ask("shell", command=f"test -e {shlex.quote(self.path(name))}")["code"] == 0

    def textedit(self, path):
        """Opens a file of the VM in TextEdit, with the keyboard in its text, and gives a probe for its text area."""
        self.vm.shell(f"open -F -a TextEdit {shlex.quote(path)} </dev/null >/dev/null 2>&1")  # -F: without the windows of an earlier row
        pid = int(wait("TextEdit", lambda: self.vm.shell("pgrep -x TextEdit || true").strip(), 15))

        def area():
            return next((node for node in self.vm.tree(pid=pid, skip=["AXMenuBar"]) if node.role == "AXTextArea"), None)
        wait("TextEdit in front", lambda: self.vm.ask("apps")["front"] == "com.apple.TextEdit" and area(), 15)
        return area

    # The accessibility tree

    def look(self, skip=(), **more):
        """Reads the tree again."""
        if not self.pid:
            self.find_pid()
        if not self.pid:
            raise Fault("the app does not run")
        self.nodes = self.vm.tree(pid=self.pid, skip=["AXMenuBar", *skip], **more)
        self.nodes_by_id.update({node["id"]: node for node in self.nodes})  # an area from an older look still finds its parents
        return self.nodes

    def inside(self, node, root):
        while node is not None:
            if node is root or node.role == root.role and node.frame == root.frame:  # the tree is new at each look
                return True
            node = self.nodes_by_id.get(node["parent"])
        return False

    def all(self, role=None, text=None, within=None, fresh=True, **exact):
        """Every element with this role, whose words hold `text` (a word or a compiled pattern)."""
        if fresh:
            self.look()
        found = []
        for node in self.nodes:
            if role and node.role != role:
                continue
            if text is not None and not (text.search(node.text) if hasattr(text, "search") else text in node.text):
                continue
            if any(node.get(key) != value for key, value in exact.items()):
                continue
            if within is not None and not self.inside(node, within):
                continue
            found.append(node)
        return found

    def has(self, role=None, text=None, **more):
        found = self.all(role, text, **more)
        return found[0] if found else None

    def get(self, role=None, text=None, limit=15, **more):
        words = " ".join(str(part) for part in (role, getattr(text, "pattern", text), more or None) if part)
        return wait(f"{words} on the screen", lambda: self.has(role, text, **more), limit)

    def gone(self, role=None, text=None, limit=15, **more):
        wait(f"{role} {text} gone", lambda: not self.has(role, text, **more), limit)

    def windows(self):
        return [node for node in self.look() if node.role == "AXWindow"]

    def window(self):
        """The front document window."""
        windows = self.windows()
        check(windows, "the app has no window")
        for node in windows:
            if node.get("main"):
                return node
        return windows[0]

    def dump(self):
        return "\n".join(f"{'  ' * node['depth']}{node.role} {node.text[:120]!r} {node.frame} "
                         f"{'' if node.get('enabled', True) else 'off'}{' focused' if node.get('focused') else ''}" for node in self.look())

    # Input

    def click(self, where, count=1, right=False, mods=()):
        x, y = where.center if hasattr(where, "center") else where
        self.vm.ask("click", x=x, y=y, count=count, right=right, mods=list(mods))

    def move(self, where):
        x, y = where.center if hasattr(where, "center") else where
        self.vm.ask("move", x=x, y=y)

    def drag(self, *points, **more):
        self.vm.ask("drag", points=[list(point) for point in points], **more)

    def wheel(self, where, lines, times=1, **more):
        """Turns the wheel; a positive number goes down."""
        x, y = where.center if hasattr(where, "center") else where
        self.vm.ask("wheel", x=x, y=y, lines=int(lines), times=times, **more)

    def key(self, *chords, times=1):
        """`app.key("cmd+shift+p", "return")`"""
        for chord in chords:
            *mods, key = chord.split("+") if chord != "+" else ["+"]
            self.vm.ask("key", key=key, mods=mods, times=times)
            time.sleep(0.03)

    def type(self, text, **more):
        self.vm.ask("type", text=text, limit=90 + len(text) / 20, **more)

    def paste(self, text):
        self.vm.ask("pasteboard", set=text)
        self.key("cmd+v")

    def copied(self):
        """What ⌘C puts on the pasteboard."""
        before = self.vm.ask("pasteboard", max=0)["change"]
        self.key("cmd+c")

        wait("something on the pasteboard", lambda: self.vm.ask("pasteboard", max=0)["change"] != before, 10)
        settle(lambda: self.vm.ask("pasteboard", max=0)["types"])  # an app clears it first, and then writes one kind after another
        return self.vm.ask("pasteboard", max=5_000_000)

    # Menus

    def menu(self, *path, limit=8):
        """Opens a menu with the mouse and clicks down to the item."""
        item = self.open_menu(*path, limit=limit)
        if not item.get("enabled", True):
            self.key("escape", "escape")
            raise Fault(f"the menu item {' > '.join(path)} is off")
        self.click(item)

    def open_menu(self, *path, limit=8):
        """Opens the menus above the last name, points at its item and gives it back."""
        last = self.menu_item(path[0], bar=True, limit=limit)
        self.click(last)
        for depth, step in enumerate(path[1:]):
            try:
                item = self.menu_item(step, limit=limit / 2)
            except Fault:  # a click on a slow menu bar is sometimes lost: close what is open and click once more
                if depth:
                    raise
                self.key("escape")
                self.click(last)
                item = self.menu_item(step, limit=limit)
            # Straight down from the bar, or straight across into a submenu: the way there must not cross another menu.
            self.move((last.center[0], item.center[1]) if depth == 0 else (item.center[0], last.center[1]))
            self.move(item)
            if depth < len(path) - 2:
                self.click(item)
            last = item
        return last

    def menu_item(self, name, bar=False, limit=8):
        role = "AXMenuBarItem" if bar else "AXMenuItem"

        def probe():
            for node in self.menu_nodes():
                if node.role == role and re.match(re.escape(name) + "( Typing| .*)?$" if name in ("Undo", "Redo") else re.escape(name) + "$", node.get("title", "")) and node.frame and node.frame[2] > 0 and node.frame[3] > 0:
                    return node
            return None
        return wait(f"the menu item {name}", probe, limit)

    def context_menu(self, where, name):
        """Right-clicks and chooses from the menu that comes."""
        self.click(where, right=True)
        self.click(wait(f"{name} in the menu", lambda: self.has("AXMenuItem", re.compile("^" + re.escape(name))), 5))

    def menu_nodes(self):
        return self.vm.tree(pid=self.pid, max=4000, skip=["AXWindow"])

    # Pictures

    def shot(self, name):
        """A picture of the whole screen, in the shared folder."""
        self.vm.ask("shot", path=f"{SHARE}/{name}.jpg")
        return os.path.join(self.vm.share, f"{name}.jpg")

    def pixels(self, rect, **more):
        return self.vm.ask("pixels", rect=[round(part) for part in rect], **more)

    def read_screen(self, rect=None, **more):
        """The words in the picture, for text that accessibility does not carry."""
        area = {"rect": [round(part) for part in rect]} if rect else {}
        return self.vm.ask("read", **area, **more)["lines"]

    def screen_text(self, rect=None, **more):
        return "\n".join(line["text"] for line in self.read_screen(rect, **more))

    # Editorio

    def wait_tab(self, name, limit=40):
        stem = unicodedata.normalize("NFC", os.path.splitext(name)[0])  # a disk may keep letters and their marks apart

        def probe():
            nodes = self.look()
            for node in nodes:
                if node.role == "AXWindow" and node.is_message and "Recovered" not in str(nodes):
                    words = " ".join(str(item["value"]) for item in nodes if item.role == "AXStaticText" and self.inside(item, node) and item.get("value"))
                    if stem in words:
                        raise Final(f"a message came instead of {name}: {words}")
            return any(stem in unicodedata.normalize("NFC", node.text) for node in nodes)
        return wait(f"a tab or window for {name}", probe, limit)

    def status(self):
        window = self.window()
        bottom = window.frame[1] + window.frame[3]
        return [str(node.get("value")) for node in self.all("AXStaticText", fresh=False)
                if node.frame and node.frame[1] > bottom - 32 and node.get("value")]

    def texts(self):
        self.look()
        window = self.window_of(self.nodes)
        return [Text(self, node) for node in self.nodes if node.role == "AXTextArea" and self.inside(node, window)]

    def window_of(self, nodes):
        windows = [node for node in nodes if node.role == "AXWindow" and "Preferences" not in node.text]
        check(windows, "the app has no document window")
        return next((node for node in windows if node.get("main")), windows[0])

    def is_source(self, area):
        """The editor has a label in small files. In large ones only its line numbers tell it from the preview."""
        return area.node.get("label") == "Source Editor" or area.node.frame[0] - self.nodes_by_id[area.node["parent"]].frame[0] > 20

    def pane(self, source):
        return next((area for area in self.texts() if self.is_source(area) == source), None)

    def source(self, limit=20):
        return wait("the source editor", lambda: self.pane(True), limit)

    def preview(self, limit=30):
        def probe():
            area = self.pane(False)
            return area if area and not self.has("AXBusyIndicator", fresh=False) and area.length else None
        return wait("the finished preview", probe, limit)

    def open_source(self, *files):
        """Opens files and goes to the source of the last one, with the keyboard in it."""
        self.launch(*files)
        time.sleep(0.3)
        if not self.pane(True):
            self.key("cmd+u")
        area = self.source()
        area.length
        return area

    def open_preview(self, *files):
        self.launch(*files)
        return self.preview()

    def note(self, text, name="note.md"):
        """A small document of the row's own, open in the source editor."""
        self.write(name, text)
        return self.open_source(name)

    def save(self, name, expected, limit=10):
        self.key("cmd+s")
        self.saved(name, expected, limit)

    def saved(self, name, expected, limit=10):
        expected = expected.encode() if isinstance(expected, str) else expected
        seen = []

        def probe():
            seen[:] = [self.bytes(name) if self.exists(name) else b"(no file)"]
            return seen[0] == expected
        try:
            wait("the file on disk", probe, limit)
        except Fault:
            raise Fault(f"{name} on disk is {shorten(seen[0])}, expected {shorten(expected, seen[0])}") from None

    def text_is(self, expected, area=None, limit=8):
        """The editor holds exactly this text."""
        area = area or self.source()
        try:
            wait("the text", lambda: area.read() == expected, limit)
        except Fault:
            raise Fault(f"the text is {area.read()[:200]!r}, expected {expected[:200]!r}") from None

    def alert(self, text=None, limit=10):
        """The question or message that is open."""
        def probe():
            for node in self.look():
                if node.role in ("AXSheet", "AXWindow") and (node.role == "AXSheet" or node.is_message):
                    words = " ".join(item.text for item in self.nodes if self.inside(item, node))
                    if text is None or text in words:
                        return node
            return None
        return wait(f"a message{' with ' + repr(text) if text else ''}", probe, limit)

    def press(self, title, limit=10):
        """Clicks the button with this title."""
        def probe():
            return next((node for node in self.look() if node.role in ("AXButton", "AXCheckBox", "AXRadioButton")
                         and title in (node.get("title"), node.get("label")) and node.get("enabled", True)), None)
        button = wait(f"the button {title}", probe, limit)
        self.click(button)
        return button

    def go_to_path(self, path, button):
        """Types a path in the open or save panel, as after ⇧⌘G."""
        self.key("cmd+shift+g")
        field = wait("the path field", lambda: next((node for node in self.look() if node.role == "AXTextField" and node.get("focused")
                                                     and "PathTextField" in node.text or node.role == "AXTextField"
                                                     and node.get("ident") == "PathTextField"), None), 10)
        self.key("cmd+a")
        self.type(path)
        wait("the typed path", lambda: self.vm.ask("get", id=field["id"], name="AXValue")["value"] == path, 5)
        self.key("return")
        wait("the path field gone", lambda: not any(node.get("ident") == "PathTextField" for node in self.look()), 10)
        self.press(button)

    def minimap(self):
        """The strip of the pane that is in front: [x, y, width, height]."""
        window = self.window_of(self.look())
        x, y, width, height = window.frame
        return [x + width - 100, y + 58, 100, height - 80]

    def slider(self, strip=None):
        """Top and height of the minimap's slider, in points from the top of the strip."""
        x, y, width, height = strip or self.minimap()
        values = self.vm.ask("column", x=x + width - 2, y=y, h=height)["values"]
        base = max(set(values), key=values.count) if values.count(max(values)) < 20 else max(values)
        dark = [index for index, value in enumerate(values) if value < base - 8]
        check(dark, "the minimap shows no slider")
        return dark[0], dark[-1] - dark[0] + 1

    def pill(self, name):
        """A tab, or the Source or Preview switch, by its words."""
        return self.get("AXRadioButton", re.compile(r"\b(?:Tab|Display mode), " + re.escape(name) + ", "))

    def tab_names(self):
        """The titles of the document tabs, from left to right."""
        window = self.window_of(self.look())
        found = [(node.frame[0], re.search(r"\bTab, (.+?)(?:, dirty)?, (?:in)?active", node.text)) for node in self.nodes
                 if node.role == "AXRadioButton" and self.inside(node, window)]
        return [name[1] for _, name in sorted(found, key=lambda pair: pair[0]) if name]


def shorten(data, against=None):
    """The part of the bytes that matters: the start, or the place where they differ."""
    start = 0
    if against is not None:
        start = next((index for index, pair in enumerate(zip(data, against)) if pair[0] != pair[1]), min(len(data), len(against)))
        start = max(0, start - 20)
    return f"{len(data)} bytes, from {start}: {data[start:start + 80]!r}"

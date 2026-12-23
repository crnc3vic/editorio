#!/usr/bin/env python3
"""Drives a built Editorio.app in a macOS VM as a user does. See README.md."""

import argparse
import fnmatch
import html
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import traceback

sys.dont_write_bytecode = True
import kit  # noqa: E402
import rows  # noqa: E402

HOME = "$HOME/vm-tests"


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", help="the built Editorio.app")
    parser.add_argument("--files", default=os.path.join(kit.HERE, "..", "..", "test-files"),
                        help="the folder of Markdown test files with its manifest.json (default: test-files in the repository)")
    parser.add_argument("--rows", nargs="*", default=["*"], metavar="PATTERN",
                        help="rows to run, by id or area, with * as a wildcard (default: all)")
    parser.add_argument("--skip", nargs="*", default=[], metavar="PATTERN", help="rows to leave out, by id or area")
    parser.add_argument("--image", default=os.environ.get("VM_TEST_IMAGE"), help="the Tart image to clone (or VM_TEST_IMAGE)")
    parser.add_argument("--out", default="build/vm-tests", help="where the results go (default: build/vm-tests)")
    parser.add_argument("--list", action="store_true", help="show the rows and stop")
    parser.add_argument("--keep", action="store_true", help="leave the VM running at the end, for --vm")
    parser.add_argument("--no-pictures", action="store_true", help="skip what needs a picture of the screen, for an image without that right")
    parser.add_argument("--vm", metavar="NAME", help="use a VM that --keep left running; it is not deleted")
    return parser.parse_args()


def matches(row, patterns):
    return any(fnmatch.fnmatch(row.id, pattern) or fnmatch.fnmatch(row.area, pattern) for pattern in patterns)


def chosen(patterns, skipped):
    for pattern in patterns + skipped:
        if not any(matches(row, [pattern]) for row in rows.ALL):
            sys.exit(f"no row is called {pattern}; see --list")
    return [row for row in rows.ALL if matches(row, patterns) and not matches(row, skipped)]


def build_driver(target):
    subprocess.run(["swiftc", "-O", "-target", "arm64-apple-macos13.0", os.path.join(kit.HERE, "driver.swift"), "-o", target], check=True)


def install(vm, app, files):
    """Puts the app and the files on the VM's own disk. Each row then works on a copy of the files."""
    stamp = str(int(time.time()))
    subprocess.run(["ditto", "-c", "-k", "--keepParent", app, os.path.join(vm.share, f"app-{stamp}.zip")], check=True)
    # An archive, because a shared folder does not carry every file name.
    subprocess.run(["tar", "-c", "-f", os.path.join(vm.share, f"files-{stamp}.tar"), "--exclude", "*.py", "--exclude", "generator", "--exclude", "__pycache__",
                    "-C", files, "."], check=True, env={**os.environ, "COPYFILE_DISABLE": "1"})
    vm.shell(f"pkill -9 -x Editorio; rm -rf {HOME} && mkdir -p {HOME}/master \"$HOME/Applications\" && rm -rf \"$HOME/Applications/Editorio.app\" && "
             f"ditto -x -k '{kit.SHARE}/app-{stamp}.zip' \"$HOME/Applications\" && tar -x -f '{kit.SHARE}/files-{stamp}.tar' -C {HOME}/master", limit=300)
    os.remove(os.path.join(vm.share, f"app-{stamp}.zip"))
    os.remove(os.path.join(vm.share, f"files-{stamp}.tar"))
    vm.shell("defaults write -g AppleShowScrollBars Always; defaults write com.apple.dock autohide -bool true; killall Dock")


def check_screen(vm, picture):
    """macOS may ask again whether the guest agent may take pictures. The box covers the app and takes the clicks, and the
    answer belongs to a person: the tool never gives it."""
    vm.ask("shot", path=f"{kit.SHARE}/{vm.fresh('.jpg')}")
    end = time.time() + 4
    while time.time() < end:
        if any(window["owner"] == "UserNotificationCenter" for window in vm.ask("windows")["windows"]):
            name = vm.fresh(".jpg")
            vm.ask("shot", path=f"{kit.SHARE}/{name}")
            shutil.copy(os.path.join(vm.share, name), picture)
            raise kit.Broken(f"a message of macOS covers the screen of the VM: see {picture}. Answer it in the image, not in the "
                             "clone: README.md, \"You need\"")
        time.sleep(0.5)


def fresh_start(vm, app):
    """A Mac on which Editorio never ran, and the test files as they were."""
    vm.shell("pkill -9 -x Editorio; pkill -x TextEdit; pkill -x Safari; pkill -x Preview; "
             "rm -rf \"$HOME/Library/Containers/com.editorio.app\" \"$HOME/Library/Saved Application State/com.editorio.app.savedState\"; "
             f"killall cfprefsd sharedfilelistd; chmod -R u+w {HOME}/work; rm -rf {HOME}/work; cp -Rc {HOME}/master {HOME}/work; "
             "rm -f \"$HOME/Library/Logs/DiagnosticReports/\"Editorio*; true", limit=120)
    vm.ask("input", select="com.apple.keylayout.US")
    vm.ask("appearance", dark=False)
    vm.ask("pasteboard", clear=True)
    app.pid = None


def crashes(vm):
    names = vm.shell("ls \"$HOME/Library/Logs/DiagnosticReports\" | grep '^Editorio.*ips' || true").split("\n")
    return [name for name in names if name]


def attempt(vm, row, folder, picture):
    """Runs one row once: (result, note, seconds)."""
    app = kit.App(vm, folder)
    begin = time.time()
    result, note = "PASS", ""
    try:
        fresh_start(vm, app)
        row.run(app)
    except kit.Skip as skip:
        result, note = "SKIP", str(skip)
    except kit.Fault as fault:
        result, note = "FAIL", str(fault)
        if app.pid and not app.running:
            note += " [Editorio does not run any more]"
    except kit.Broken as broken:
        result, note = "ERROR", str(broken)
    except Exception:  # a fault of the row itself; the run goes on
        result, note = "ERROR", traceback.format_exc(limit=-3)
    try:
        if crashes(vm):
            result, note = "FAIL", f"Editorio crashed ({', '.join(crashes(vm))}). {note}"
        if vm.pictures:
            shutil.move(app.shot(vm.fresh("")), picture)
    except (kit.Broken, kit.Fault, OSError) as problem:
        note += f" [no picture: {problem}]"
    return result, note, time.time() - begin


def run_row(vm, row, folder, pictures):
    first = attempt(vm, row, folder, os.path.join(pictures, f"{row.id}.jpg"))
    tries = [first]
    if first[0] in ("FAIL", "ERROR"):
        tries.append(attempt(vm, row, folder, os.path.join(pictures, f"{row.id}.2.jpg")))
    results = {result for result, _, _ in tries}
    result = first[0] if len(results) == 1 else "FAIL" if results == {"FAIL", "ERROR"} else "FLAKY"
    return {"id": row.id, "area": row.area, "must": row.must, "result": result, "seconds": round(sum(item[2] for item in tries), 1),
            "note": next((note for name, note, _ in tries if name in ("FAIL", "ERROR", "SKIP")), ""),
            "tries": [item[0] for item in tries]}


def write_report(out, results):
    with open(os.path.join(out, "results.json"), "w") as file:
        json.dump(results, file, indent=1, ensure_ascii=False)
    passed = sum(item["result"] == "PASS" for item in results)
    lines = [f"# PASS {passed}/{len(results)}", "", "| Row | Area | Result | What must be true | What was seen | Picture |", "|---|---|---|---|---|---|"]
    for item in results:
        note = html.escape(" ".join(item["note"].split()), quote=False).replace("|", "\\|")
        lines.append(f"| {item['id']} | {item['area']} | {item['result']} | {item['must']} | {note[:500]} | [picture](pictures/{item['id']}.jpg) |")
    with open(os.path.join(out, "results.md"), "w") as file:
        file.write("\n".join(lines) + "\n")
    return passed


def main():
    options = arguments()
    rows.files.add(options.files)
    plan = chosen(options.rows, options.skip)
    if options.list:
        for row in plan:
            print(f"{row.id:34} {row.area:12} {row.must}")
        return 0
    if not options.vm and not options.image:
        sys.exit("name the Tart image to clone with --image or VM_TEST_IMAGE")
    if not options.vm and not options.app:
        sys.exit("--app is needed for a new VM")

    out = os.path.abspath(options.out)
    pictures = os.path.join(out, "pictures")
    os.makedirs(pictures, exist_ok=True)
    name = options.vm or f"editorio-vm-tests-{os.getpid()}"
    share = os.path.join(tempfile.gettempdir(), name)
    os.makedirs(share, exist_ok=True)
    build_driver(os.path.join(share, "driver"))
    try:
        vm = kit.VM(name, share) if options.vm else kit.VM.clone(options.image, name, share, os.path.join(out, "vm.log"))
    except BaseException:
        shutil.rmtree(share, ignore_errors=True)
        raise
    results = []
    try:
        rights = vm.ask("status")
        vm.pictures = not options.no_pictures
        if not (rights["trusted"] and (rights["screen"] or options.no_pictures)):
            raise kit.Broken("the VM's guest agent needs the Accessibility and Screen Recording rights: see README.md")
        if vm.pictures:
            check_screen(vm, os.path.join(out, "message.jpg"))
        if options.app:
            install(vm, options.app, options.files)
        folder = vm.shell(f"echo {HOME}/work").strip()
        for number, row in enumerate(plan, 1):
            results.append(run_row(vm, row, folder, pictures))
            last = results[-1]
            print(f"{number:3}/{len(plan)} {last['result']:5} {last['seconds']:6} s  {row.id}  {last['note'][:160]!r}" if last["note"]
                  else f"{number:3}/{len(plan)} {last['result']:5} {last['seconds']:6} s  {row.id}", flush=True)
            write_report(out, results)
    finally:
        if options.keep or options.vm:
            vm.close()
            print(f"The VM runs on: use --vm {name}, and delete it with: tart stop {name}; tart delete {name}; rm -r {share}")
        else:
            vm.delete()
            shutil.rmtree(share, ignore_errors=True)
    passed = write_report(out, results) if results else 0
    print(f"PASS {passed}/{len(results)}  {out}/results.md")
    return 0 if passed == len(results) else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except kit.Broken as problem:
        sys.exit(str(problem))

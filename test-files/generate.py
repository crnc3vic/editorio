#!/usr/bin/env python3
"""Make the Markdown test files. The same files come out on each run.

    python3 test-files/generate.py               write every file, the README table, the manifest and the .gitignore
    python3 test-files/generate.py --small       write only the files that are in git
    python3 test-files/generate.py NAME...       write only these files, for example limits/one-line-60mb.md
    python3 test-files/generate.py --check       write nothing; fail when a file in git is not what the generator makes
    python3 test-files/generate.py --list        show the names

A file whose content is not what the generator makes stays as it is, because a person may have changed it.
--force writes it again. The generator never deletes a file.

Python 3.8 or later, no packages.
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
from generator.core import ENTRIES, FEATURES, GROUPS  # noqa: E402
from generator import stress, writing_systems, unicode_set, markdown_set, encodings, limits, real_life, file_names  # noqa: E402,F401

HERE = os.path.dirname(os.path.abspath(__file__))
IN_GIT_BYTES = 200 * 1024
TABLE_START, TABLE_END = "<!-- table: written by generate.py -->", "<!-- end of the table -->"
SHORT = dict(zip(FEATURES, ["source", "preview", "split", "minimap", "outline", "find", "go to line", "copy", "export", "autosave",
                            "live reload", "word count"]))


def full(path):
    return os.path.join(HERE, *path.split("/"))


def human(size):
    if size < 1024:
        return f"{size} B"
    return f"{size / 1024:.1f} KB" if size < 1 << 20 else f"{size / (1 << 20):.1f} MB"


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except (FileNotFoundError, IsADirectoryError):
        return None


def save(path, data=b"", make=None):
    """Puts the file in its place in one step: a link there is replaced, not followed, and no folder may lead out of the set."""
    folder = os.path.dirname(path)
    root = os.path.realpath(HERE)
    if os.path.commonpath([root, os.path.realpath(folder)]) != root:
        sys.exit(f"{folder!r} is a link to a folder outside of the set. Nothing is written there.")
    os.makedirs(folder, exist_ok=True)
    new = os.path.join(folder, f".generating-{os.getpid()}")
    if make:
        make(new)
    else:
        with open(new, "wb") as f:
            f.write(data)
    os.replace(new, path)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def write(entry, data, force):
    """Returns what happened, or None when the file is there already."""
    path = full(entry.path)
    if os.path.lexists(path):
        if read(path) == data and (entry.make or not os.path.islink(path)):
            return None
        if not force:
            return "kept, its content is not the generated one (--force writes it again)"
    save(path, data, entry.make)
    return "written"


def in_git(entry, size):
    return size <= IN_GIT_BYTES if entry.in_git is None else entry.in_git


def text_file(name, text, check, changed):
    """The README, the manifest and the .gitignore."""
    data = text.encode("utf-8")
    if read(full(name)) != data:
        changed.append(name)
        if not check:
            save(full(name), data)


def code(name):
    name = name.replace("\n", "\\n").replace("|", "\\|")
    return f"`` {name} ``" if "`" in name else f"`{name}`"


def table(rows):
    lines = [TABLE_START, "", f"{len(rows)} files, {human(sum(r['bytes'] for r in rows if r['git']))} in git, "
             f"{human(sum(r['bytes'] for r in rows))} in all.", ""]
    for folder, title, what in GROUPS:
        group = [r for r in rows if (r["path"].split("/")[0] if "/" in r["path"] else "") == folder]
        lines += [f"### {title}", "", what, "", "| File | Size | In git | What it tests | Features |", "|:--|--:|:-:|:--|:--|"]
        for r in group:
            features = "all" if r["features"] == FEATURES else ", ".join(SHORT[f] for f in FEATURES if f in r["features"])
            lines.append(f"| {code(r['path'][len(folder) + 1 if folder else 0:])} | {human(r['bytes'])} | {'yes' if r['git'] else 'no'} "
                         f"| {r['stresses']} | {features} |")
        lines.append("")
    return "\n".join(lines + [TABLE_END])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", metavar="NAME")
    for flag in ("small", "check", "list", "force"):
        parser.add_argument("--" + flag, action="store_true")
    options = parser.parse_args()
    unknown = set(options.names) - {e.path for e in ENTRIES}
    if unknown:
        parser.error("no such file: " + ", ".join(sorted(unknown)))
    if options.list:
        return print("\n".join(e.path for e in ENTRIES))

    if options.names or options.small:
        known = {r["path"]: r for r in json.loads(read(full("manifest.json")) or b'{"files": []}')["files"]}
        for entry in ENTRIES:
            if entry.path in options.names or (options.small and known.get(entry.path, {}).get("git")):
                result = write(entry, entry.data(), options.force)
                if result:
                    print(f"{entry.path!r}: {result}")
        return None

    rows, changed = [], []
    for entry in ENTRIES:
        data = entry.data()
        row = {"path": entry.path, "bytes": len(data), "sha256": digest(data), "git": in_git(entry, len(data)), "charset": entry.charset,
               "opens": entry.opens, "stresses": entry.stresses, "features": [f for f in FEATURES if f in entry.features]}
        rows.append(row)
        if options.check:
            if row["git"] and read(full(entry.path)) != data:
                changed.append(entry.path)
        else:
            result = write(entry, data, options.force)
            if result:
                print(f"{entry.path!r}: {result}")
    listed = [r for r in rows if not r["git"] and not r["path"].startswith(file_names.MADE)]
    text_file(".gitignore", "# Written by generate.py: files over 200 KB, and names that git cannot keep.\n__pycache__/\n"
              + "/" + file_names.MADE + "\n" + "".join("/" + r["path"] + "\n" for r in listed), options.check, changed)
    text_file("manifest.json", "{\"files\": [\n" + ",\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n]}\n", options.check, changed)
    readme = read(full("README.md")).decode("utf-8")
    before, after = readme.split(TABLE_START)[0], readme.split(TABLE_END)[1]
    text_file("README.md", before + table(rows) + after, options.check, changed)
    if options.check and changed:
        sys.exit("Not what the generator makes:\n  " + "\n  ".join(map(repr, changed)) + "\nRun: python3 test-files/generate.py")
    return None


if __name__ == "__main__":
    main()

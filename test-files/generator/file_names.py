"""Small files whose name or attributes are the test."""
import os
import unicodedata

from .core import add

NAME = ["source view", "preview", "autosave", "live reload", "export"]


def text(what):
    return f"# {what}\n\nThe name of this file is the test: tab, window title, recent files, save, export.\n\n![small](../images/small.png)\n"


for _name, _what in [
        ("name with spaces.md", "Spaces"), ("  two spaces at the start.md", "Spaces at the start"), ("emoji 🎉👩‍💻🇭🇷.md", "Emoji"),
        ("日本語の文書.md", "Japanese"), ("مستند.md", "Arabic"), ("מסמך.md", "Hebrew"), ("документ.md", "Russian"), ("เอกสาร.md", "Thai"),
        ("Čćžšđ ľščť ñ ß.md", "Latin letters with marks"), ("dots.in.the.name.v1.2.md", "Dots"), ("UPPER CASE.MD", "A capital extension"),
        ("percent%20sign.md", "A percent sign, not a space"), ("hash#mark & more;$(x) `y`.md", "Marks with a meaning in links and shells"),
        ("it's (a) [name] {here}.md", "Quote and brackets"), ("-starts-with-a-dash.md", "A dash at the start"), (".hidden.md", "A hidden file"),
        ("notes.markdown", "The extension .markdown"), ("notes.mdown", "The extension .mdown"), ("notes.txt", "Plain text"),
        ("no extension", "No extension"), ("folder.md/inside a folder.md", "In a folder whose name ends in .md")]:
    add(f"file-names/{_name}", text(_what), _what + ".", NAME)

# These need the generator: git, other systems or both change them.
MADE = "file-names/made/"


def made(what):
    return text(what).replace("../images", "../../images")


def read_only(path):
    with open(path, "wb") as f:
        f.write(made("Read-only").encode())
    os.chmod(path, 0o444)


for _name, _what in [
        (unicodedata.normalize("NFD", "décomposé が 한글") + ".md", "A name with split marks (NFD)"),
        ("long " + "name " * 49 + "x.md", "254 characters, one less than a Mac allows"), ("長" * 84 + ".md", "84 Chinese characters, 255 bytes"),
        ("new\nline.md", "A newline in the name"), ("back\\slash.md", "A backslash"), ("colon:slash.md", "A colon, which the Finder shows as a slash"),
        ("quote\"mark.md", "A double quote")]:
    add(MADE + _name, made(_what), _what + ".", NAME, in_git=False)
add(MADE + "read-only.md", made("Read-only"), "Read-only (mode 444): an edit must not get lost without a word.", NAME, in_git=False, make=read_only)
add(MADE + "link.md", text("Spaces"), "A symbolic link to `name with spaces.md`: a save must keep the link.", NAME, in_git=False,
    make=lambda path: os.symlink("../name with spaces.md", path))

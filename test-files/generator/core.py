"""The register of test files, and the words and values that the file modules share."""
import random

FEATURES = ["source view", "preview", "split", "minimap", "outline", "find", "go to line", "copy",
            "export", "autosave", "live reload", "word count"]

# The features that a kind of file touches.
READ = ["source view", "preview", "split", "outline", "find", "copy", "export", "word count"]
BLOCKS = ["source view", "preview", "split", "copy", "export"]
LARGE = ["source view", "minimap", "find", "go to line", "autosave", "live reload"]
BYTES = ["source view", "find", "copy", "autosave", "live reload"]
ALL = FEATURES

GROUPS = [
    ("", "Stress files", "The first set. Scripts and people use these names, so they stay as they are."),
    ("writing-systems", "Writing systems",
     "One file per language or script. Each has headings, lists, a table, code, links and emphasis in that script."),
    ("unicode", "Unicode", "One Unicode subject per file."),
    ("markdown", "Markdown", "One part of the Markdown syntax per file."),
    ("encodings", "Encodings and bytes", "Files that are not plain UTF-8, or that are damaged."),
    ("limits", "Line and size limits", "Files at, just below and just above a limit in the code."),
    ("real-life", "Files as people write them", "Invented documents of the kinds that people open each day."),
    ("file-names", "File names", "Small files whose name or file attributes are the test."),
]


class Entry:
    """One test file.

    opens: what the app must do with it.
        "text"     it opens, and the text is the file's bytes read as `charset`, without the byte-order mark
        "damaged"  the bytes are valid in no encoding: it opens, and a save writes the same bytes
        "refused"  it does not open, because it holds NUL bytes or binary data
    in_git: None lets the size decide.
    make: called with the target path in place of writing `build()`, for a link or a read-only file.
    """

    def __init__(self, path, build, stresses, features, charset, opens, in_git, make):
        self.path, self.build, self.stresses, self.features = path, build, stresses, features
        self.charset, self.opens, self.in_git, self.make = charset, opens, in_git, make

    def data(self):
        content = self.build()
        return content if isinstance(content, bytes) else content.encode("utf-8")


ENTRIES = []


def add(path, build, stresses, features=READ, charset="utf-8", opens="text", in_git=None, make=None):
    if not callable(build):
        content = build
        build = lambda: content  # noqa: E731
    assert all(f in FEATURES for f in features), path
    assert path not in {e.path for e in ENTRIES}, path
    ENTRIES.append(Entry(path, build, stresses, features, charset, opens, in_git, make))


WORDS = ("lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor "
         "incididunt ut labore et dolore magna aliqua editorio rust swift appkit").split()


class Rand(random.Random):
    """Random numbers that depend on the file name alone, so one file can be made without the others."""

    def __init__(self, name):
        super().__init__("editorio " + name)

    def words(self, n):
        return " ".join(self.choice(WORDS) for _ in range(n))

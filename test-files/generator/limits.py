"""Files at, just below and just above the limits in the code."""
from .core import ALL, BLOCKS, BYTES, LARGE, READ, Rand, add
from .encodings import encode, over_the_border
from .writing_systems import TEXTS, article_file

MB = 1 << 20
EDIT = ["source view", "go to line", "autosave", "live reload"]


def sized(total, name="sized"):
    """Markdown of exactly `total` bytes: a heading for each 40 lines of text."""
    def build():
        r = Rand(name)
        block = "".join((f"\n## Part {i}\n\n" if i % 40 == 0 else "") + r.words(9) + "  \n" for i in range(4000))
        text = "# A file of an exact size\n" + block * (total // len(block) + 1)
        return text[:total - 1].encode("ascii") + b"\n"
    return build


# Small files
add("limits/one-character.md", "x", "One letter, no newline.", ALL)
add("limits/one-emoji.md", "👩‍👩‍👧‍👦", "One emoji of 25 bytes, no newline.", ALL)
add("limits/one-newline.md", "\n", "One newline and nothing else.", EDIT + ["preview", "minimap"])
add("limits/only-newlines.md", "\n" * 1000, "1000 newlines.", EDIT + ["preview", "minimap"])
add("limits/no-final-newline.md", "# Title\n\nThe last line has no newline.\n\n- last item", "No newline at the end.", EDIT + ["preview"])
SHORT = "# Title\n\nOne line.\nTwo lines.\n\n- a\n- b\n\n```text\ncode\n\nmore\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n## End\n"
add("limits/lf-only.md", SHORT, "Every line ends in LF.", EDIT + ["preview", "copy"])
add("limits/crlf-only.md", SHORT.replace("\n", "\r\n"), "Every line ends in CRLF.", EDIT + ["preview", "outline", "copy"])
add("limits/cr-only.md", SHORT.replace("\n", "\r"), "Every line ends in CR, as on an old Mac.", EDIT + ["preview", "outline", "copy"])
add("limits/mixed-line-ends.md", "# LF\n\nCRLF\r\n\r\nCR\r\rLF CR\n\rCR CR LF\r\r\nend", "LF, CRLF, CR, LF CR and CR CR LF in one small file.",
    EDIT + ["preview", "copy"])
add("limits/line-end-changes-at-64k.md", lambda: "short line\n" * 6000 + "\r\n" + "short line\r\n" * 12000,
    "LF in the first 64 KB, where the app looks for the kind of line end, and CRLF in the larger rest.", EDIT)

# Exact sizes
for _path, _size, _what in [
        ("size-4mb", 4 * MB, "Exactly 4 MB: the last size with a word count and with results in the project search."),
        ("size-4mb-plus-1", 4 * MB + 1, "One byte over 4 MB: no word count."),
        ("size-10mb", 10 * MB, "Exactly 10 MB: the last size with a preview."),
        ("size-10mb-plus-1", 10 * MB + 1, "One byte over 10 MB: source only."),
        ("size-50mb", 50 * MB, "Exactly 50 MB: the last size that the app loads and edits."),
        ("size-50mb-plus-1", 50 * MB + 1, "One byte over 50 MB: read-only and mapped into memory.")]:
    add(f"limits/{_path}.md", sized(_size), _what, LARGE + ["word count", "preview"])


def characters(n):
    return lambda: ("# Characters\n\n" + "word **bold** `code` 編 " * (n // 20))[:n - 1] + "\n"


for _n, _what in [(100_000, "100,000 characters: the last size that is parsed and coloured at once."),
                  (100_001, "100,001 characters: parsed in the background, coloured part by part."),
                  (200_001, "200,001 characters: over the limit for a copy with styles.")]:
    add(f"limits/characters-{_n}.md", characters(_n), _what, BLOCKS + ["find", "autosave"])


def front_matter(total):
    line = "key: some value\n"
    head = "---\ntitle: long\n"
    count = (total - len(head) - 4) // len(line)
    rest = total - len(head) - 4 - count * len(line)
    return head + line * count + "#" * (rest - 1) + "\n" * (rest > 0) + "---\n"


add("limits/front-matter-64kb.md", lambda: front_matter(65536) + "\n# Heading\n\nText.\n",
    "Front matter of exactly 64 KB, the longest that the app reads.", READ)
add("limits/front-matter-over-64kb.md", lambda: front_matter(65552) + "\n# Heading\n\nText.\n",
    "Front matter of just over 64 KB: shown as text.", READ)

# Lines and paragraphs


def paragraphs():
    parts = ["# Long paragraphs\n"]
    for n in (16_383, 16_384, 16_385):
        parts.append(f"## {n} characters with spaces\n\n" + ("word " * (n // 5 + 1))[:n - 1] + "x\n")
        parts.append(f"## {n} characters without a space\n\n" + "x" * n + "\n")
    parts.append("## An emoji on the border\n\n" + "x" * 16_383 + "😀" * 40 + "\n")
    return "\n".join(parts)


add("limits/paragraphs-16384.md", paragraphs, "Paragraphs of 16,383, 16,384 and 16,385 characters: longer ones are cut for display.", BLOCKS)
add("limits/one-line-60mb.md", lambda: b"# One line " + b"word 1234 **bold** `code`, " * (60 * MB // 27) + b"end",
    "One line of 60 MB without a newline.", LARGE)
add("limits/one-million-empty-lines.md", b"\n" * 1_000_000, "One million empty lines.", LARGE + ["preview"])
add("limits/one-million-paragraphs.md", lambda: b"a\n\n" * 1_000_001, "1,000,001 paragraphs, one more than the app takes from the Rust parser.",
    LARGE + ["preview"])
for _n in (150_000, 150_001):
    add(f"limits/lines-{_n}.md", (lambda n: lambda: "".join(f"line {i}\n" for i in range(1, n + 1)))(_n),
        f"{_n:,} numbered lines: the minimap changes its drawing here.",
        ["source view", "minimap", "go to line", "find"])


# Counts and depth
def table(columns, rows):
    return ("|" + "|".join(f" h{i} " for i in range(columns)) + "|\n" + "|---" * columns + "|\n"
            + "".join("|" + "|".join(f" {r}.{i} " for i in range(columns)) + "|\n" for r in range(1, rows)))


add("limits/table-64-columns.md", lambda: "# 64 and 65 columns\n\n" + table(64, 5) + "\n" + table(65, 5),
    "A table of 64 columns, the last that is drawn as a grid, and one of 65.", BLOCKS)
add("limits/table-20000-cells.md", lambda: "# 20,000 cells\n\n" + table(20, 1000) + "\n# 20,020 cells\n\n" + table(20, 1001),
    "A table of 20,000 cells, the last that is drawn as a grid, and one with a row more.", BLOCKS)
add("limits/nesting-60.md", lambda: "# Nesting\n\n" + "\n\n".join(
    [f"{'> ' * n}quote of {n} levels" for n in (10, 58, 59, 60, 61, 62, 100)]
    + ["".join("  " * d + f"- item {d}\n" for d in range(64))]
    + ["*" + "**a *b ".join([""] * 40) + "end" + "* **" * 40, "<div>" * 70 + "seventy divs" + "</div>" * 70,
       "text " + "<b><i>" * 35 + "seventy tags" + "</i></b>" * 35]) + "\n",
    "Quotes, lists, emphasis and HTML nested just below and above 60 levels.", BLOCKS)
add("limits/find-5001-matches.md", lambda: "# Matches\n\n" + "".join("needle " + ("\n" if i % 20 == 19 else "") for i in range(5001)) + "\n",
    "5001 matches for `needle`: the app paints 5000.", ["find", "source view", "preview"])
add("limits/brackets-32768.md", lambda: "(" + "x" * 32_700 + ")\n\n(" + "x" * 33_000 + ")\n",
    "Two pairs of brackets: one inside the search distance of 32,768 characters, one outside.", ["source view"])
add("limits/code-block-200001-bytes.md", lambda: "```swift\n" + "let a = \"text\" // note\n" * 8696 + "/" * 1 + "\n```\n",
    "A code block just over 200,000 bytes: too long for colours in the exported page.", BLOCKS)
add("limits/list-numbers.md", "0. zero\n\n---\n\n999999998. nearly the largest number\n1. next\n2. and one more\n\n---\n\n1234567890. ten digits: text\n\n---\n\n"
    + "".join(f"{i}. item\n" for i in range(98, 103)), "Lists that start at 0 and at the largest number, and ten digits.", BLOCKS)
add("limits/many-links.md", lambda: "# Links\n\n" + "".join(f"[link {i}](https://example.com/{i}) " + ("\n\n" if i % 10 == 9 else "") for i in range(50_000)),
    "50,000 links.", BLOCKS + ["minimap", "find"])
add("limits/many-references.md", lambda: "# References\n\n" + "".join(f"[text][ref {i}] [ref {i * 7 % 20_000}] [none {i}]\n" for i in range(20_000))
    + "\n" + "".join(f"[ref {i}]: https://example.com/{i} \"Title {i}\"\n" for i in range(20_000)),
    "20,000 definitions at the end, with 40,000 uses and 20,000 names without a definition.", BLOCKS)
add("limits/many-footnotes.md", lambda: "# Notes\n\n" + "".join(f"Text {i}.[^{i}]\n\n" for i in range(10_000))
    + "".join(f"[^{i}]: Note {i}.\n" for i in range(10_000)), "10,000 footnotes.", BLOCKS)
add("limits/many-code-blocks.md", lambda: "# Code\n\n" + "".join(f"```swift\nlet x{i} = {i}\n```\n\n" for i in range(20_000)),
    "20,000 code blocks.", BLOCKS + ["minimap", "outline"])


def pathological():
    n = 2000
    cases = [("open emphasis", "*a " * n), ("closed emphasis", "a* " * n), ("strong in emphasis", "*a **a " * n), ("open links", "[a](" * n),
             ("open brackets", "[" * n), ("images", "![a](" * n), ("links in links", "[a](<b" * n), ("underscores", "a_b" * n),
             ("backticks", "".join("a" + "`" * (i % 60 + 1) for i in range(n))), ("quotes", "> " * n + "a"), ("tildes", "~~a ~a " * n),
             ("open tags", "<a " * n), ("comments", "<!-- a " * n), ("declarations", "<!A " * n), ("processing", "<? a " * n),
             ("entities", "&a" * n + ";"), ("backslashes", "\\" * n), ("dollars", "$a$$" * n), ("footnotes", "[^a" * n),
             ("rows", "|a" * n + "\n" + "|-" * n), ("stars", "*" * n), ("mixed", "*_**__" * n), ("references", "[a][b" * n), ("dots", "a.b:/w@" * n)]
    return "# Hard cases\n\n" + "\n".join(f"## {name}\n\n{text}\n" for name, text in cases)


add("limits/pathological.md", pathological, "24 inputs that make a careless parser slow: thousands of open marks of each kind.", BLOCKS)


# Mapped files that are not plain UTF-8 with LF
def repeated(language, change=lambda t: t):
    text = change(article_file(TEXTS[language]))
    return text * (51 * MB // len(text.encode("utf-8")) + 1)


def one_byte(language, charset):
    r = encode(article_file(TEXTS[language]), charset)
    return r * (51 * MB // len(r) + 1)


add("limits/mapped-russian.md", lambda: over_the_border(repeated("russian"), 8192),
    "51 MB of Russian, mapped into memory, with a character over the 8192nd byte.", LARGE)
add("limits/mapped-crlf.md", lambda: repeated("english", lambda t: t.replace("\n", "\r\n")), "51 MB with CRLF, mapped into memory.", LARGE + ["copy"])
add("limits/mapped-cr.md", lambda: repeated("english", lambda t: t.replace("\n", "\r")), "51 MB with CR alone, mapped into memory.", LARGE + ["copy"])
add("limits/mapped-long-then-short.md", lambda: "".join(
    f"line {i} " + ("word " * 420 if i <= 26_000 else "short") + "\n" for i in range(1, 90_001)),
    "26,000 lines of 2,100 characters, then 64,000 short ones, mapped into memory: the real height is far from an estimate.",
    LARGE)
add("limits/mapped-50001-lines.md", lambda: "".join(f"line {i} ".ljust(1070, "x") + "\n" for i in range(1, 50_002)),
    "50,001 numbered lines in 51 MB, mapped into memory: one line more than the app loads at once.", LARGE)
add("limits/mapped-latin-1.md", lambda: one_byte("french", "iso-8859-1"), "51 MB of Latin-1, mapped into memory.", BYTES + LARGE[1:4],
    charset="iso-8859-1")
add("limits/mapped-utf-16.md", lambda: b"\xff\xfe" + one_byte("german", "utf-16le"), "51 MB of UTF-16 LE, mapped into memory.", BYTES + LARGE[1:4],
    charset="utf-16le")
add("limits/mapped-damaged.md", lambda: repeated("english").encode("utf-8") + b"one damaged byte: \xe9\n",
    "51 MB of UTF-8 with one damaged byte at the end, mapped into memory.", BYTES + LARGE[1:4], opens="damaged")

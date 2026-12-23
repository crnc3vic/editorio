"""The first set of files: large, broken and mixed Markdown."""
from .core import ALL, BLOCKS, BYTES, LARGE, READ, Rand, add

CODE = {
    "python": "def f(x):\n    return [i * i for i in range(x) if i % 2]\n",
    "rust": "fn main() {\n    let v: Vec<u32> = (0..10).map(|x| x * 2).collect();\n    println!(\"{:?}\", v);\n}\n",
    "swift": "let x = [1, 2, 3].map { $0 * 2 }\nprint(x)\n",
    "javascript": "const f = (a) => a.reduce((s, x) => s + x, 0);\nconsole.log(`sum ${f([1,2])}`);\n",
    "json": "{\"a\": [1, 2, {\"b\": null}], \"c\": \"\\u00e9\"}\n",
    "bash": "for f in *.md; do echo \"$f\"; done | sort -u\n",
    "sql": "SELECT id, name FROM users WHERE id IN (1, 2) ORDER BY name;\n",
    "": "plain fence with no language\n",
}


def mixed_section(r, i):
    lang = r.choice(list(CODE))
    return "".join([
        f"{'#' * r.randint(1, 6)} Section {i}: {r.words(4)}\n\n",
        r.words(60) + f" [link {i}](https://example.com/{i}) and `inline code` **bold** *em* ~~strike~~.\n\n",
        f"- item {r.words(3)}\n  - nested {r.words(2)}\n    1. ordered {r.words(2)}\n- [ ] task\n- [x] done\n\n",
        f"```{lang}\n{CODE[lang]}```\n\n",
        "| Col A | Col B | Col C |\n|:--|:-:|--:|\n" + "".join(
            f"| {r.words(2)} | {r.randint(0, 9999)} | {r.words(1)} |\n" for _ in range(r.randint(2, 6))) + "\n",
        f"![missing image {i}](missing/does-not-exist-{i}.png)\n\n",
        f"> quote {r.words(12)}\n> > nested quote {r.words(5)}\n\n",
        "---\n\n" if i % 7 == 0 else "",
    ])


def mixed(name, target_bytes):
    def build():
        r = Rand(name)
        chunks, size, i = ["# Mixed document\n\n"], 0, 0
        while size < target_bytes:
            section = mixed_section(r, i)
            chunks.append(section)
            size += len(section)
            i += 1
        return "".join(chunks)
    return build


MIXED = ("Mixed document: headings, lists, tasks, code fences in 7 languages, tables, links, missing images, "
         "nested quotes, rules. ")
for _name, _mb, _note, _features in [
        ("01-mixed-2MB.md", 2, "The normal large file: preview and editing work.", ALL),
        ("02-mixed-15MB.md", 15, "Over the 10 MB preview limit: source only.", LARGE),
        ("03-mixed-60MB.md", 60, "Over 50 MB: read-only and mapped into memory.", LARGE)]:
    add(_name, mixed(_name, _mb << 20), MIXED + _note, _features)


def long_line():
    r = Rand("04")
    return ("# " + "A" * 1_500_000 + " " + r.words(300_000) + " " + "**bold** `code` [l](u) " * 60_000)


add("04-long-lines-no-newlines.md", long_line,
    "No newline at all: a run of 1.5 million letters, then 2 MB of words and inline marks on the same line.", LARGE + ["preview"])
add("05-long-lines-several.md",
    lambda: "".join(f"Line {k}: " + "x" * (1_048_576 + k) + "\n" for k in range(4)) + "| " + "c | " * 200_000 + "\n",
    "Four lines over 1 MB each, and one table row with 200,000 cells.", LARGE + ["preview"])


def broken_tables():
    r = Rand("06")
    return ("# Broken tables\n\n"
            "| a | b | c |\n|---|---|---|\n| 1 | 2 |\n| 1 | 2 | 3 | 4 | 5 |\n|\n\n"
            "a | b\n---|---\nno | leading pipes\nonly one cell\n\n"
            "| header | only |\n|---|---|\n\n"
            "| header without separator |\n| row |\n\n"
            "| a | b |\n|---|\n| mismatched separator | x |\n\n"
            "| esc \\| pipe | `code | pipe` | **bold | split** |\n|---|---|---|\n| 1 | 2 | 3 |\n\n"
            + "| " + " | ".join(f"h{i}" for i in range(500)) + " |\n|" + "---|" * 500 + "\n"
            + "".join("| " + " | ".join(str(r.randint(0, 9)) for _ in range(r.randint(1, 600))) + " |\n"
                      for _ in range(2000)))


add("06-broken-tables.md", broken_tables,
    "Ragged rows, missing pipes, header only, no separator, wrong separator, escaped pipes, and a table of 500 columns "
    "with 2000 ragged rows.", BLOCKS + ["minimap"])
add("07-fences-unclosed-nested.md",
    lambda: ("# Fences\n\n```python\ndef open_fence():\n    pass\n\n"
             "````markdown\n```js\ninner\n```\n````\n\n"
             "~~~rust\nfn tilde() {}\n```\nmismatched closer above\n~~~~\n\n"
             "   ```indented 3\n   x\n   ```\n\n    ```indented 4 = code block\n\n"
             + "```\n" * 5000 + "\n# Heading after 5000 bare fences\n\n```never-closed\n" + CODE["rust"] * 20000),
    "An unclosed fence at the top, a nested fence of 4 backticks, a tilde fence closed by backticks, indented fences, "
    "5000 bare fences, and a last fence that never closes.", BLOCKS + ["minimap", "outline"])


def mixed_line_endings():
    r = Rand("08")
    return ("# CRLF LF CR\r\n" + "".join(f"line {i} {r.words(8)}" + r.choice(["\r\n", "\n", "\r"]) for i in range(60_000))
            + "trailing CR only\r")


add("08-mixed-line-endings.md", mixed_line_endings,
    "60,000 lines that end in CRLF, LF or CR at random.", LARGE + ["preview", "split", "copy"])

UNICODE_PART = [
    "# Unicode 統一碼 العربية עברית\n\n",
    "中文段落：编辑器应当正确处理宽字符。日本語のテキスト、한국어 텍스트.\n\n",
    "العربية: هذا نص من اليمين إلى اليسار مع أرقام 123 و English mixed.\n\n",
    "עברית: זה טקסט מימין לשמאל (עם סוגריים) ו־מקף.\n\n",
    "Combining: e\u0301 a\u0300\u0301\u0302\u0303 Z\u0335\u0321\u0322\u0327\u0328 "
    "z\u0336\u0337" + "\u0300" * 200 + " (200 marks on one letter)\n\n",
    "Emoji ZWJ: 👨‍👩‍👧‍👦 🏳️‍🌈 🧑🏽‍💻 👩🏿‍🔬 ❤️‍🔥 🫱🏻‍🫲🏿 flags 🇭🇷🇩🇪🇺🇸\n\n",
    "Zero-width: a\u200bb\u200cc\u200dd\u2060e\ufeffmid-BOM \u200e LRM \u200f RLM "
    "\u202e RLO override text \u202c PDF\n\n",
    "# H\u200beading with ZWSP\n\n| 表 | جدول |\n|---|---|\n| 👨‍👩‍👧 | ע |\n\n",
    "Surrogate-adjacent: 𝔘𝔫𝔦𝔠𝔬𝔡𝔢 𝟘𝟙𝟚 \U0010FFFD private-use \ue000\n\n",
]
add("09-unicode-heavy.md", lambda: "".join(UNICODE_PART) * 3000,
    "CJK, Arabic, Hebrew, bidi overrides, stacked marks, joined emoji, zero-width characters and characters outside the "
    "basic plane, 3000 times.", ALL)
add("10-deep-nesting.md",
    lambda: ("# Deep\n\n" + "".join("  " * d + f"- level {d}\n" for d in range(200)) + "\n"
             + "".join(">" * d + f" quote level {d}\n" for d in range(1, 201)) + "\n"
             + "".join("> " * (d // 2) + "  " * d + f"{d}. mixed {d}\n" for d in range(200)) + "\n"
             + "[" * 5000 + "link" + "]" * 5000 + "(x)\n" + "*" * 10000 + "\n"),
    "Lists and quotes nested 200 levels deep, quotes and lists mixed, 5000 nested brackets, 10,000 asterisks.", BLOCKS)


def html_soup():
    r = Rand("11")
    return ("# HTML soup\n\n<div>\n"
            + "".join(f"<div class='c{i}'><span style='color:red'>{r.words(5)}</span><b><i>unclosed\n" for i in range(20000))
            + "</div>\n\n<table>" + "<tr><td>cell</td>" * 3000 + "</table>\n\n"
            + "Inline soup: " + "<b>b <i>i <u>u</b> mis</i>matched</u> <br> <img src=x onerror=alert(1)> " * 2000 + "\n\n"
            + "<script>while(true){}</script>\n<style>body{display:none}</style>\n"
            "<iframe src='https://example.com'></iframe>\n<!-- unclosed comment " + "x" * 100000 + "\n")


add("11-html-soup.md", html_soup,
    "20,000 unclosed nested `div`s, a table without closing tags, crossed inline tags, script, style, iframe, and a comment "
    "that never closes.", BLOCKS + ["minimap"])
add("12-frontmatter-malformed.md",
    lambda: ("---\ntitle: \"unterminated\ntags: [a, b\n  bad: indent: here\n: no key\n---- \n"
             "---\n# Second front matter opener\n+++\ntoml = 'mixed'\n---\n\nBody " + Rand("12").words(50) + "\n"),
    "Front matter with an open string, an open list, wrong indents, a closing line of 4 dashes and a TOML mark.", READ)
add("13-frontmatter-never-closed.md",
    lambda: "---\ntitle: never closed\n" + "key: value\n" * 50000 + "# Not a heading?\n",
    "Front matter that opens and never closes, with 50,000 keys.", READ)
add("14-bom.md", lambda: b"\xef\xbb\xbf# File with UTF-8 BOM\n\n" + b"text " * 20000 + b"\n",
    "UTF-8 with a byte-order mark, 100 KB in one line.", BYTES + ["preview"])
add("15-invalid-utf8.md",
    lambda: (b"# Invalid UTF-8\n\nvalid start\n" + b"\xff\xfe\xc3\x28 \xa0\xa1 \xe2\x82 \xf0\x28\x8c\xbc \xc0\xaf "
             + b"\xed\xa0\x80 surrogate\n" + b"ok \x80\x81 " * 50000 + b"\n\xe2\x82\xac euro ok\n"),
    "Invalid UTF-8: lone continuation bytes, overlong forms, cut sequences, encoded surrogates.", BYTES + ["preview"],
    opens="damaged")
add("16-utf16le.md", lambda: "\ufeff# UTF-16 LE with BOM\n\nHallo Ünïcödé 中文\n".encode("utf-16-le"),
    "UTF-16 LE with a byte-order mark.", BYTES + ["preview"], charset="utf-16le")


def many_headings():
    r = Rand("17")
    return "".join(f"{'#' * (i % 6 + 1)} Heading {i} {r.words(3)}\n" for i in range(100_000))


add("17-100k-headings.md", many_headings, "100,000 headings, levels 1 to 6.", LARGE + ["preview", "outline"])
IMAGES = ["small.png", "wide.png", "photo.png", "tall-800x20000.png", "corrupt.png", "missing.png"]
add("18-thousands-of-images.md",
    lambda: ("# Images\n\n![tall](images/tall-800x20000.png)\n\n"
             + "".join(f"![img {i}](images/{IMAGES[i % 6]}) " + ("\n\n" if i % 10 == 9 else "") for i in range(5000))),
    "5000 images from `images/`: small, 4000 px wide, 20,000 px tall, a corrupt PNG and a missing file.",
    ["preview", "split", "copy", "export"])
add("19-empty.md", b"", "0 bytes.", ALL)
add("20-whitespace-only.md", " \t\n" * 1000 + "\u00a0\u2003\u3000\n\r\n",
    "Only spaces, tabs, line ends, and no-break, em and ideographic spaces.", READ)
add("21-null-bytes.md", b"# Null bytes\n\nbefore\x00after\n" + b"\x00" * 10000 + b"\nend\n",
    "NUL bytes near the start: the app refuses the file and says why.", BYTES, opens="refused")

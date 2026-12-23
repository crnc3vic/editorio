"""Files that are not plain UTF-8, or that are damaged."""
from .core import BYTES, add
from .writing_systems import TEXTS, article_file

SHOWN = BYTES + ["preview"]
PYTHON_NAMES = {"windows-874": "cp874", "macintosh": "mac_roman", "windows-31j": "cp932", "utf-32le": "utf-32-le",
                "utf-32be": "utf-32-be", "utf-16le": "utf-16-le", "utf-16be": "utf-16-be"}


def plain(name, extra=""):
    """The text of a language with few signs of its own, so that an old encoding can hold it."""
    text = TEXTS[name]
    lines = [f"# {text['title']}", ""]
    for _, title, paragraphs in text["articles"]:
        lines += [f"## {title}", "", *(p + "\n" for p in paragraphs), f"- **{title}**", "- `code` 123", ""]
    return "\n".join(lines) + extra


PLAIN_MARKS = {"\u2019": "'", "\u2018": "'", "\u201c": '"', "\u201d": '"', "\u201e": '"', "\u2013": "-", "\u2014": "-", "\u2026": "...", "\u00a0": " "}


def encode(text, charset):
    """`text` in `charset`, with plain marks for the curly ones that an old encoding does not have."""
    codec = PYTHON_NAMES.get(charset, charset)
    letters = []
    for c in text:
        try:
            c.encode(codec)
            letters.append(c)
        except UnicodeEncodeError:
            letters.append(PLAIN_MARKS[c])
    return "".join(letters).encode(codec)


def encoded(text, charset, mark=b""):
    return lambda: mark + encode(text(), charset)


for _name, _language, _charset, _extra, _what in [
        ("latin-1-french", "french", "iso-8859-1", "", "ISO 8859-1 (Latin-1), French."),
        ("windows-1252-german", "german", "windows-1252", "\n„Anführung“ – 100 € … ‰\n", "Windows-1252, German, with euro sign and curly quotes."),
        ("windows-1250-croatian", "croatian", "windows-1250", "", "Windows-1250, Croatian."),
        ("iso-8859-2-polish", "polish", "iso-8859-2", "", "ISO 8859-2 (Latin-2), Polish."),
        ("windows-1251-russian", "russian", "windows-1251", "", "Windows-1251, Russian."),
        ("koi8-r-russian", "russian", "koi8-r", "", "KOI8-R, Russian."),
        ("windows-1253-greek", "greek", "windows-1253", "", "Windows-1253, Greek."),
        ("windows-1254-turkish", "turkish", "windows-1254", "\nIğdır, İzmir, ışık, şeker, ağaç\n", "Windows-1254, Turkish."),
        ("windows-1255-hebrew", "hebrew", "windows-1255", "", "Windows-1255, Hebrew."),
        ("windows-1256-arabic", "arabic", "windows-1256", "", "Windows-1256, Arabic."),
        ("windows-874-thai", "thai", "windows-874", "", "Windows-874, Thai."),
        ("mac-roman-french", "french", "macintosh", "\n«Guillemets» œuvre ƒ ∞\n", "Mac OS Roman, French, from an old Mac."),
        ("shift-jis-japanese", "japanese", "windows-31j", "\n表示 ソース 能力 ﾊﾝｶｸ ～\n", "Shift-JIS (Windows-31J), Japanese, with letters whose second byte is a backslash."),
        ("euc-jp-japanese", "japanese", "euc-jp", "", "EUC-JP, Japanese."),
        ("iso-2022-jp-japanese", "japanese", "iso-2022-jp", "", "ISO-2022-JP, Japanese, as in old mail: 7-bit text with escape codes."),
        ("gb18030-chinese", "chinese-simplified", "gb18030", "\n龦 𠮷 € 😀\n", "GB18030, Chinese, with four-byte characters."),
        ("gbk-chinese", "chinese-simplified", "gbk", "", "GBK, Chinese."),
        ("big5-chinese", "chinese-traditional", "big5", "\n功能 許可 蓋\n", "Big5, Chinese, with letters whose second byte is a backslash."),
        ("euc-kr-korean", "korean", "euc-kr", "", "EUC-KR, Korean.")]:
    add(f"encodings/{_name}.md", encoded((lambda a, b: lambda: plain(a, b))(_language, _extra), _charset), _what, SHOWN, charset=_charset)


def sample():
    return "# Encoded 編碼 😀\n\nHallo Ünïcödé, Привет, שלום.\n\n- one\n- two\n\n```text\ncode 𠮷\n```\n"


for _name, _charset, _mark, _what in [
        ("utf-8-bom-japanese", "utf-8", b"\xef\xbb\xbf", "UTF-8 with a byte-order mark. A save must keep the mark."),
        ("utf-16-be-bom", "utf-16be", b"\xfe\xff", "UTF-16 BE with a byte-order mark."),
        ("utf-16-le-bom", "utf-16le", b"\xff\xfe", "UTF-16 LE with a byte-order mark and characters outside the basic plane."),
        ("utf-32-le-bom", "utf-32le", b"\xff\xfe\0\0", "UTF-32 LE with a byte-order mark, which starts like the one of UTF-16 LE."),
        ("utf-32-be-bom", "utf-32be", b"\0\0\xfe\xff", "UTF-32 BE with a byte-order mark.")]:
    add(f"encodings/{_name}.md", encoded(sample, _charset, _mark), _what, SHOWN, charset=_charset)
add("encodings/utf-8-bom-front-matter.md", b"\xef\xbb\xbf---\r\ntitle: Mark\r\n---\r\n\r\n# Heading\r\n\r\nText.\r\n",
    "A byte-order mark in front of front matter, with CRLF, as Windows tools write it.", SHOWN)
add("encodings/utf-8-two-boms.md", b"\xef\xbb\xbf\xef\xbb\xbf# Heading after two marks\n\nText.\n",
    "Two byte-order marks. The second one is part of the text.", SHOWN)
add("encodings/utf-16-le-crlf.md", encoded(lambda: sample().replace("\n", "\r\n"), "utf-16le", b"\xff\xfe"),
    "UTF-16 LE with CRLF, as Windows Notepad writes it.", SHOWN, charset="utf-16le")
add("encodings/utf-16-le-no-bom.md", encoded(sample, "utf-16le"),
    "UTF-16 LE without a mark: full of NUL bytes, so the app refuses it.", BYTES, opens="refused")
add("encodings/utf-16-be-no-bom.md", encoded(sample, "utf-16be"),
    "UTF-16 BE without a mark: full of NUL bytes, so the app refuses it.", BYTES, opens="refused")
add("encodings/utf-16-lone-surrogate.md", "\ufeff# Half a character\n\nbefore ".encode("utf-16-le") + b"\x3d\xd8" + " after\n".encode("utf-16-le"),
    "UTF-16 LE with half of a surrogate pair.", BYTES, opens="damaged")
add("encodings/utf-16-odd-length.md", "\ufeff# Cut in the middle\n\ntext\n".encode("utf-16-le") + b"x",
    "UTF-16 LE with one byte too many at the end.", BYTES, opens="damaged")

JAPANESE = article_file(TEXTS["japanese"]).encode("utf-8")
add("encodings/utf-8-cut-at-the-end.md", lambda: JAPANESE.rstrip()[:-1], "UTF-8 that stops in the middle of the last character.",
    SHOWN, opens="damaged")
add("encodings/utf-8-one-latin-1-byte.md", lambda: JAPANESE + b"\ncaf\xe9 au lait\n", "Japanese UTF-8 with one Latin-1 letter in it.",
    SHOWN, opens="damaged")
add("encodings/utf-8-then-windows-1252.md",
    lambda: article_file(TEXTS["german"]).encode("utf-8") + b"\n## Second half\n\n" + plain("german").encode("windows-1252"),
    "Two files joined: the first half is UTF-8, the second half is Windows-1252.", SHOWN, opens="damaged")
add("encodings/utf-8-damaged-with-private-use.md", "# Private use\n\nA valid private use character: \uf7e9. A damaged byte: ".encode("utf-8")
    + b"\xe9" + ". 日本語\n".encode("utf-8"),
    "A damaged byte next to a valid character from the range that the app uses to mark damaged bytes.", BYTES, opens="damaged")
add("encodings/cesu-8.md", "# Emoji as two surrogates\n\n".encode() + b"\xed\xa0\xbd\xed\xb8\x80" + " and a correct one: 😀\n".encode("utf-8"),
    "CESU-8, which old Java and MySQL write: an emoji as two encoded surrogates.", BYTES, opens="damaged")
add("encodings/double-encoded.md", lambda: plain("german").encode("utf-8").decode("latin-1"),
    "UTF-8 that a tool read as Latin-1 and saved as UTF-8 again. The app shows it as it is.", BYTES)


def over_the_border(text, border):
    """`text` as UTF-8, moved by letters at the start until a character lies over the byte `border`."""
    for pad in range(4):
        data = ("x" * pad + "\n\n" + text).encode("utf-8")
        if data[border] & 0xC0 == 0x80:
            return data
    raise AssertionError("no character over the border")


add("encodings/character-over-8-kb.md", lambda: over_the_border(article_file(TEXTS["russian"]) * 6, 8192),
    "A character that lies over the 8192nd byte, where the checks for encoding and binary data stop.", BYTES)
add("encodings/nul-after-8-kb.md", lambda: b"# NUL far from the start\n\n" + b"word " * 2000 + b"\n\nbefore\0after\n\n## Heading after the NUL\n\nend\n",
    "A NUL byte behind the first 8 KB, where the check for binary data does not look.", SHOWN)
add("encodings/binary-image.md", lambda: b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\x01\0\0\0\x01\x08\x02\0\0\0" + bytes(range(256)) * 4,
    "Binary data with the name of a Markdown file: the app refuses it.", BYTES, opens="refused")
add("encodings/binary-without-nul.md", lambda: bytes(range(1, 256)) * 8,
    "Binary data without NUL bytes: the app refuses it because of the control characters.", BYTES, opens="refused")

"""One Unicode subject per file."""
import os
import unicodedata

from .core import BLOCKS, READ, add
from .writing_systems import slug

HERE = os.path.dirname(os.path.abspath(__file__))
FIND = ["source view", "preview", "find", "copy", "word count"]
TONES = "🏻🏼🏽🏾🏿"
ZWJ, TEXT, EMOJI, KEYCAP = "\u200d", "\ufe0e", "\ufe0f", "\u20e3"
REGIONS = ("AC AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ "
           "CA CC CD CF CG CH CI CK CL CM CN CO CP CR CU CV CW CX CY CZ DE DG DJ DK DM DO DZ EA EC EE EG EH ER ES ET EU FI FJ "
           "FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU IC ID IE IL IM IN IO IQ IR "
           "IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM "
           "MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT "
           "PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TA TC TD TF TG TH TJ TK TL "
           "TM TN TO TR TT TV TW TZ UA UG UM UN US UY UZ VA VC VE VG VI VN VU WF WS XK YE YT ZA ZM ZW").split()


def flag(code):
    return "".join(chr(0x1F1E6 + ord(c) - 65) for c in code)


def tag_flag(code):
    return "🏴" + "".join(chr(0xE0000 + ord(c)) for c in code) + "\U000E007F"


def emoji():
    hands = "👋🤚🖐✋🖖👌🤌🤏✌🤞🤟🤘🤙👈👉👆🖕👇☝👍👎✊👊🤛🤜👏🙌👐🤲🙏✍💅🤳💪"
    jobs = "⚕ ⚖ ✈ 🌾 🍳 🎓 🎤 🎨 🏫 🏭 💻 💼 🔧 🔬 🚀 🚒 🦯 🦼 🦽".split()

    def job(person, tone, sign):
        return person + tone + ZWJ + sign + (EMOJI if sign in "⚕⚖✈" else "")
    couples = [a + ZWJ + "❤" + EMOJI + ZWJ + kiss + b for a in "👩👨" for b in "👩👨" for kiss in ("", "💋" + ZWJ)]
    families = [ZWJ.join(f) for f in ("👨👩👦", "👨👩👧👦", "👩👩👧👧", "👨👨👦👦", "👩👦", "👨👧👧", "🧑🧑🧒🧒", "🧑🧒")]
    mixed = ["🧑" + a + ZWJ + "🤝" + ZWJ + "🧑" + b for a in TONES for b in TONES]
    return "\n".join([
        "# 😀 Emoji", "", "## Faces and things 🐶", "", "😀 😃 😄 😁 😆 😅 🤣 😂 🙂 🙃 🫠 😉 😊 😇 🥰 🐶 🐱 🦊 🍎 🚀 🏠 ⌚ 📱 🫨 🩷 🪿 🫩 🪾", "",
        "## Skin tones", "", *("- " + " ".join(h + t for t in ("",) + tuple(TONES)) for h in hands), "",
        "## Joined: jobs", "", *("- " + " ".join(job(p, t, s) for s in jobs) for p in "👩👨🧑" for t in ("", "🏽")), "",
        "## Joined: families and couples", "", "- " + " ".join(families), "- " + " ".join(couples), "- " + " ".join(mixed), "",
        "## Joined: the rest", "",
        "🏳️‍🌈 🏳️‍⚧️ 🏴‍☠️ 🐕‍🦺 🐈‍⬛ 🐻‍❄️ 🐦‍🔥 🍋‍🟩 🍄‍🟫 ⛓️‍💥 ❤️‍🔥 ❤️‍🩹 👁️‍🗨️ 😶‍🌫️ 😮‍💨 😵‍💫 🙂‍↔️ 🙂‍↕️ 🧔‍♂️ 🧔‍♀️ 👩‍🦰 👨‍🦱 👩‍🦳 👨‍🦲 🏃🏽‍♀️‍➡️ 🫱🏻‍🫲🏿", "",
        "## Flags of regions", "", " ".join(map(flag, REGIONS)), "",
        "## Flags without spaces", "", "".join(map(flag, REGIONS[:40])), "",
        "## Flags made with tags", "", " ".join(map(tag_flag, ("gbeng", "gbsct", "gbwls", "ustx"))), "",
        "## Keycaps", "", " ".join(c + EMOJI + KEYCAP for c in "0123456789#*") + " without selector: "
        + " ".join(c + KEYCAP for c in "0123456789#*"), "",
        "## Text and emoji style", "", "| Text | Emoji | None |", "|:-:|:-:|:-:|",
        *(f"| {c}{TEXT} | {c}{EMOJI} | {c} |" for c in "☺❤☀☎✂✈✉✔✖❄➡⬅©®™‼⁉ℹ↔▶♀♂♠♥♾⚠⌚⏰"), "",
        "## In marks", "", "**👩🏽‍🚀** *🇭🇷* ~~👍🏿~~ `👨‍👩‍👧‍👦` [👉 link 🔗](https://example.com/🎉) **bold👍**text", "",
        "> 💡 quote", "", "1. 1️⃣ one", "2. 2️⃣ two", "", "- [ ] ⬜ task", "- [x] ✅ done", "", "```text", "👨‍👩‍👧‍👦 🇺🇳 1️⃣", "```", "",
        "## Short codes", "", ":smile: :+1: :rocket: :flag-hr: :not_a_code:", "",
        "## Broken sequences", "", "- One half of a flag: 🇭 and three halves: 🇭🇷🇩", "- A joiner at the end: 👩‍",
        "- A joiner between letters: a‍b", "- A tone alone: 🏽 and after a letter: x🏽", "- A keycap alone: ⃣",
        "- A tag flag that never ends: 🏴\U000E0067\U000E0062", "- 60 people joined: " + ZWJ.join("👩" * 60), ""])


add("unicode/emoji.md", emoji,
    "Every emoji form: skin tones, joined families and jobs, all region flags, tag flags, keycaps, text and emoji style, broken "
    "sequences.", READ + ["minimap"])

add("unicode/bidi.md", """# Mixed directions كتابة מעורבת

## English first

The word שלום means peace, and سلام means the same. (שלום) [سلام] {שלום} <سلام>

The price is 100 ₪, 50% خصم, version 2.0-בטא, C++ و C#, 12:30–14:00 ب.ظ.

## عربي أولا (then English)

افتح الملف README.md ثم اضغط ⌘S. رقم الهاتف +1 (555) 010-0199.

הקובץ `index.html` נמצא ב־`/usr/local/` (ראו [example.com](https://example.com/עמוד?q=1)).

- עברית
  - English
    - العربية 1, 2, 3
- [x] **מודגש** and *مائل* and ~~נמחק~~

1. ראשון
2. second
3. ثالث

| English | עברית | العربية |
|:--|--:|:-:|
| left | ימין | وسط |
| 1,234.5 | 1,234.5 | ١٬٢٣٤٫٥ |

> ציטוט with English and عربي.

```python
שם = "שלום"  # הערה
print(שם, "مرحبا")
```

## Controls

| Name | Code | Text |
|:--|:--|:--|
| LRM | U+200E | abc\u200e(אבג)\u200e |
| RLM | U+200F | אבג\u200f(abc)\u200f! |
| ALM | U+061C | 1\u061c-2 |
| LRE | U+202A | \u202aאבג abc\u202c |
| RLE | U+202B | \u202babc אבג\u202c |
| LRO | U+202D | \u202dאבג\u202c |
| RLO | U+202E | \u202eabc\u202c |
| LRI | U+2066 | \u2066אבג abc\u2069 |
| RLI | U+2067 | \u2067abc אבג\u2069 |
| FSI | U+2068 | \u2068אבג\u2069 |

A control that never ends: \u202ethis line runs from right to left.

The next line is normal again.

A comment that hides code: `if (admin) { \u202e} \u2066// check\u2069 \u2066 begin` (Trojan Source).
""", "Hebrew, Arabic and English in one line, in lists, tables and code, and every bidi control character.", READ)


def normal_forms():
    words = ["café", "Ångström", "naïve", "Crnčević", "Tiếng Việt", "한국어", "がぎぐげご", "Ἀχιλῆος", "ñandú", "क़लम", "שָׁלוֹם"]
    nfc = [unicodedata.normalize("NFC", w) for w in words]
    nfd = [unicodedata.normalize("NFD", w) for w in words]
    return "\n".join([
        "# Composed and decomposed", "", "Both columns look the same. A search for one must say what it finds in the other.", "",
        "| NFC | NFD | Code points |", "|:--|:--|--:|", *(f"| {c} | {d} | {len(c)} / {len(d)} |" for c, d in zip(nfc, nfd)), "",
        f"## {nfc[0]} composed", "", f"[to composed](#{slug(nfc[0] + ' composed')})", "",
        f"## {nfd[0]} decomposed", "", f"[to decomposed](#{slug(nfd[0] + ' decomposed')})", "",
        f"[link in NFC to a heading in NFD](#{slug(nfc[0] + ' decomposed')})", "",
        "## Same shape, other code points", "", "Å (U+00C5), Å (U+212B), A\u030a. Ω (U+03A9), Ω (U+2126). K (U+004B), K (U+212A).", "",
        "Marks in two orders: q\u0307\u0323 and q\u0323\u0307. Compatibility: ﬁ, ², ½, ㎏, Ⅳ, ｶﾞ.", "",
        *(f"{i}. {d} {c}" for i, (c, d) in enumerate(zip(nfc, nfd), 1)), ""])


add("unicode/nfc-and-nfd.md", normal_forms, "The same words with composed and with split marks, as text, headings and link targets.",
    READ)


def marks():
    above = [chr(c) for c in range(0x300, 0x315)]
    below = [chr(c) for c in range(0x316, 0x334)]
    zalgo = "".join(c + "".join((above + below)[(i * 7 + k * 5) % 51] for k in range(12)) for i, c in enumerate("He comes to edit your text"))
    return "\n".join([
        "# Marks on letters a\u0301", "", "## One mark each", "", " ".join("a" + m for m in above), "", " ".join("a" + m for m in below), "",
        "## Many marks", "", *(f"- {n} marks: o" + "\u0301" * n + " end" for n in (1, 2, 5, 10, 20, 50, 100, 500)), "", zalgo, "",
        "## Marks with no letter", "", "\u0301 at the start of a line, after a space \u0301, and after **bold**\u0301 marks.", "",
        "`code\u0301` *em*\u0301 [link\u0301](https://example.com/\u0301)\u0301", "", "# \u0301Heading that starts with a mark", "",
        "| a\u0301 | \u0301 |", "|---|---|", "| \u0301x | o" + "\u0308" * 30 + " |", "",
        "## Marks around letters", "", "A\u20dd B\u20de C\u20df 1\u20e3 a\u0361b o\u035co x\u0338 ⃝ ⃠", ""])


add("unicode/combining-marks.md", marks, "Marks on letters, up to 500 on one, marks with no letter, and marks next to Markdown marks.", READ)

SPACES = [("no-break space", 0xA0), ("ogham space", 0x1680), ("en quad", 0x2000), ("em quad", 0x2001), ("en space", 0x2002),
          ("em space", 0x2003), ("three-per-em space", 0x2004), ("four-per-em space", 0x2005), ("six-per-em space", 0x2006),
          ("figure space", 0x2007), ("punctuation space", 0x2008), ("thin space", 0x2009), ("hair space", 0x200A),
          ("narrow no-break space", 0x202F), ("mathematical space", 0x205F), ("ideographic space", 0x3000)]
INVISIBLE = [("soft hyphen", 0xAD), ("grapheme joiner", 0x34F), ("Hangul filler", 0x3164), ("zero-width space", 0x200B),
             ("non-joiner", 0x200C), ("joiner", 0x200D), ("word joiner", 0x2060), ("function application", 0x2061),
             ("invisible times", 0x2062), ("invisible separator", 0x2063), ("invisible plus", 0x2064),
             ("byte-order mark", 0xFEFF), ("interlinear anchor", 0xFFF9), ("object replacement", 0xFFFC),
             ("Mongolian vowel separator", 0x180E), ("Khmer inherent vowel", 0x17B4), ("language tag", 0xE0001)]


def spaces():
    return "\n".join([
        "# Spaces and invisible characters", "", "| Name | Code | Between bars |", "|:--|:--|:--|",
        *(f"| {name} | U+{c:04X} | \\|{chr(c)}\\| |" for name, c in SPACES + INVISIBLE), "",
        "#\u00a0Not a heading: a no-break space follows the mark", "", "-\u00a0Not a list: a no-break space follows the mark", "",
        "\u3000\u3000A paragraph that starts with two ideographic spaces.", "",
        "*\u00a0not emphasis\u00a0* and **\u200bzero width\u200b** and **bold\u200b**text.", "",
        "One\u00a0long\u00a0line\u00a0of\u00a0words\u00a0that\u00a0must\u00a0not\u00a0break" * 4, "",
        "Long word with soft hyphens: " + "\u00ad".join(["Donau", "dampf", "schiff", "fahrts", "gesell", "schafts", "kapitän"]), "",
        "\u200b", "", "The line above holds one zero-width space.", "", "[li\u200bnk](https://exa\u200bmple.com) `co\u200bde`", ""])


add("unicode/spaces-and-invisible.md", spaces, "33 kinds of spaces and invisible characters, in text and next to Markdown marks.", FIND)

add("unicode/variation-sequences.md", lambda: "\n".join([
    "# Variation sequences", "", "## Han ideographs", "", "| Base | Selector 17 | Selector 18 | Selector 19 |", "|:-:|:-:|:-:|:-:|",
    *(f"| {c} | {c}\U000E0100 | {c}\U000E0101 | {c}\U000E0102 |" for c in "葛辻邊邉榊祇逢飴"), "",
    "葛\U000E0100城市 and 葛\U000E0101飾区 are two places with two shapes of one character.", "",
    "## Standardised", "", "0 and 0\ufe00 · ≨ and ≨\ufe00 · ∩ and ∩\ufe00 · ㊗\ufe0e and ㊗\ufe0f", "",
    "CJK punctuation: 、\ufe00 、\ufe01 ！\ufe00 ！\ufe01", "", "Compatibility: 舘 and 舘, 神 and 神, 羽 and 羽\ufe00", "",
    "## Mongolian", "", "ᠠ ᠠ\u180b ᠠ\u180c ᠠ\u180d ᠠ\u180f", "", "## No base", "", "\ufe0f at the start, x\ufe0f after a letter, "
    "\U000E0100 alone.", ""]), "Ideographic, standard and Mongolian variation selectors, also without a base.", FIND)


def alphabets():
    text = "Editorio reads 0123456789"

    def style(upper, lower, digit, holes=()):
        out = []
        for c in text:
            base = upper if c.isupper() else lower if c.islower() else digit if c.isdigit() else None
            start = ord("A" if c.isupper() else "a" if c.islower() else "0")
            out.append(chr(base + ord(c) - start) if base else c)
        return "".join(out)
    bold = style(0x1D400, 0x1D41A, 0x1D7CE)
    return "\n".join([
        "# Ligatures and maths letters", "", "## Ligatures", "",
        "ﬀ ﬁ ﬂ ﬃ ﬄ ﬅ ﬆ ŉ Ǆ ǅ ǆ Ĳ ĳ Œ œ Æ æ ﬓ ﬗ ﬡ ﭏ ﷲ ﷺ ﷽", "", "With letters that fonts join: office affluent fjord fluffy -> => != === <!-- |> ://", "",
        "## Maths letters", "", f"- Bold: {bold}", f"- Double-struck digits: {style(0x1D5A0, 0x1D5BA, 0x1D7D8)}",
        f"- Monospace: {style(0x1D670, 0x1D68A, 0x1D7F6)}", f"- Fraktur bold: {style(0x1D56C, 0x1D586, 0)}",
        f"- Script bold: {style(0x1D4D0, 0x1D4EA, 0)}", "- With holes: ℬ ℰ ℱ ℋ ℐ ℒ ℳ ℛ ℯ ℊ ℴ ℭ ℌ ℑ ℜ ℨ ℂ ℍ ℕ ℙ ℚ ℝ ℤ ℎ",
        "- Greek: 𝚨 𝛂 𝜶 𝝰 𝞪 ∇ 𝛁 𝜕", "- Arabic: 𞸀 𞸁 𞸂 𞸡 𞸢", "", f"## {bold}", "", "A fake heading in bold maths letters: search for *Editorio* must not find it.", "",
        "## Symbols", "", "∑ ∫ ∮ √ ∞ ≠ ≤ ≥ ∈ ∉ ⊂ ⊃ ∧ ∨ ¬ ∀ ∃ ∅ ℵ → ⇒ ⇔ ⟨x⟩ ⎧⎨⎩ ½ ⅓ ⅞ ↉ x² H₂O ① ⓐ ㉑ Ⅻ ♩ ♪ 𝄞 𝄢 🄰 🅱 🆗 ㋿", "",
        "Box: ┌─┬─┐ │ ├ ┼ ┤ └ ┴ ┘ ▀ ▄ █ ░ ▒ ▓ ⠿ ⣿", ""])


add("unicode/ligatures-and-maths.md", alphabets, "Ligatures, maths alphabets, fractions, circled numbers, music, boxes.", FIND)
add("unicode/private-use-and-noncharacters.md", lambda: "\n".join([
    "# Private use and noncharacters", "", "| Kind | Text |", "|:--|:--|",
    "| Private use, plane 0 | \ue000 \ue001 \uf000 \uf8ff |",
    "| Private use, the range that marks damaged bytes in the app | \uf780 \uf7a0 \uf7e9 \uf7ff |",
    "| Private use, planes 15 and 16 | \U000F0000 \U000FFFFD \U00100000 \U0010FFFD |",
    "| Function keys on a Mac | \uf700 \uf701 \uf702 \uf703 \uf704 |",
    "| Icon fonts | \ue0a0 \ue0b0 \uf015 \uf09b |",
    "| Noncharacters | \ufdd0 \ufdef \ufffe \uffff \U0001FFFE \U0001FFFF \U0010FFFE \U0010FFFF |",
    "| Not assigned | \u0378 \u05ff \U0001FC00 \U000E0FFF \U00050000 |", "| Replacement | \ufffd\ufffd\ufffd |", "",
    "The text goes on after \uffff each of them: \ufffe end.", ""]),
    "Private use characters, noncharacters and code points that are not assigned.", ["source view", "preview", "find", "copy", "autosave"])
add("unicode/line-separators.md",
    "# Line separators\n\nLine separator U+2028:\u2028next part.\n\nParagraph separator U+2029:\u2029next part.\n\n"
    "Next line U+0085:\u0085next part.\n\nVertical tab U+000B:\u000bnext part.\n\nForm feed U+000C:\u000cnext part.\n\n"
    "File separators U+001C to U+001F:\u001ca\u001db\u001ec\u001fd.\n\n## Heading with\u2028a separator\n\n"
    "- item\u2028- not an item\n- item\u2029- not an item\n\n| a\u2028b | c |\n|---|---|\n| d\u2029e | f\u0085g |\n\n"
    "```text\ncode\u2028code\u2029code\n```\n\nThe file has 28 lines that end in LF. The last one is this one.\n",
    "U+2028, U+2029, U+0085, vertical tab and form feed. The app and other tools count such lines in different ways.",
    ["source view", "preview", "split", "minimap", "go to line", "find", "copy"])
add("unicode/look-alikes.md", """# Look-alike letters

| Latin | Cyrillic | Greek | Other |
|:-:|:-:|:-:|:-:|
| a | а | α | ɑ ａ 𝚊 |
| c | с | ϲ | ⅽ ｃ |
| e | е | ε | ℮ ｅ |
| o | о | ο | ० ௦ օ ᴏ |
| p | р | ρ | ⍴ ｐ |
| x | х | χ | × ⅹ |
| A | А | Α | Ꭺ ᗅ |
| B | В | Β | Ᏼ ᗷ |
| H | Н | Η | Ꮋ |
| I | І | Ι | l ӏ ǀ |

A search for `paypal` must find 1 of these: paypal, раураl, pаypal, ρaypal.

## Мarkdown and Markdown

[to the first](#мarkdown-and-markdown) · [example.com](https://xn--80ak6aa92e.example) · [ехаmрlе.com](https://ехаmрlе.example)

Marks that are not Markdown: ∗not em∗ ⁎⁎not bold⁎⁎ ＿no＿ ‐ ‑ ‒ – — ― − ﹣ － ˋcodeˋ ′code′ ❘ ｜ ＃ ♯ ⟦link⟧⟨url⟩

- item with a hyphen
– not an item, an en dash
• not an item, a bullet
· not an item, a middle dot

１. not a list, a full-width digit

Quotes: 'a' ‘a’ ‚a‘ ′a′ `a` ´a´ "a" “a” „a“ «a» ‹a› 「a」 ″a″
""", "Letters and marks of other scripts that look like Latin letters and Markdown marks.", FIND)
add("unicode/fullwidth-markdown.md", """# 全角の記号

People who type with a CJK keyboard get these marks. They are text, not Markdown.

＃　見出しではない

＊＊太字ではない＊＊　＿斜体ではない＿　｀コードではない｀　～～取り消しではない～～

－　リストではない
１．番号ではない
＞　引用ではない

［リンクではない］（https://example.com）　！［画像ではない］（images/small.png）

｜表｜ではない｜
｜－－｜－－｜
｜一｜二｜

・中黒の項目
・二つ目

## 半角の記号と全角の文字

# 　見出し（全角の空白）

- 　項目
- [　] 課題ではない
- [x] 課題

[リンク](https://example.com)、[括弧（全角）](https://example.com/（全角）)。

|　左　|　右　|
|:-----|-----:|
|　１　|　２　|
""", "Full-width marks that look like Markdown and are not, next to the real marks.", READ)


def anchors():
    titles = ["Überblick", "Čišćenje i održavanje", "Установка и настройка", "Εγκατάσταση", "التثبيت والإعداد", "התקנה", "स्थापना और सेटअप",
              "การติดตั้ง", "安装说明", "インストール方法", "설치 방법", "Հայերեն", "დაყენება", "የመጫኛ መመሪያ", "İstanbul", "Straße", "🚀 Quick start",
              "C++ & C#: what's new?", "1.2.3 (2026-01-01)", "`code` in **bold**", "Usage", "Usage", "Usage"]
    seen, links = {}, []
    for t in titles:
        name = slug(t.replace("`", "").replace("*", ""))
        n = seen[name] = seen.get(name, -1) + 1
        links.append((t, name + (f"-{n}" if n else "")))
    from urllib.parse import quote
    return "\n".join(["# Links to headings", "", *(f"- [{t.replace('`', '')}](#{a})" for t, a in links), "", "Percent-encoded:", "",
                      *(f"- [{t}](#{quote(a)})" for t, a in links[2:12]), "", "No such heading: [none](#keine) [empty](#)", "",
                      *(f"## {t}\n\nText under {t}.\n" for t in titles)])


add("unicode/anchors.md", anchors, "Links to headings in 14 scripts, plain and percent-encoded, and three headings with one name.",
    ["preview", "outline", "export"])


def every_block():
    lines = ["# The first characters of every Unicode block", ""]
    with open(os.path.join(HERE, "blocks.txt"), encoding="ascii") as f:
        for line in f:
            span, name = line.strip().split("; ")
            first, last = (int(x, 16) for x in span.split(".."))
            chars = [chr(c) for c in range(max(first, 0xA1 if first <= 0x80 else 0), min(last, first + 31) + 1) if c & 0xFFFE != 0xFFFE]
            if first == 0:
                chars = [chr(c) for c in range(0x21, 0x7F)]
            lines += [f"## {name}", "", f"U+{first:04X}", "", "```text", "".join(chars), "```", ""]
    return "\n".join(lines)


add("unicode/every-block.md", every_block,
    "Up to 32 characters of each Unicode block. Boxes for missing fonts are right; missing or moved text is not.",
    ["source view", "preview", "outline", "find", "copy"])
add("unicode/control-characters.md", lambda: "\n".join([
    "# Control characters", "", "Plain text goes first, so that the file does not look like binary data. " * 12, "",
    "| Code | Text |", "|:--|:--|",
    *(f"| U+{c:04X} | a{chr(c)}b |" for c in [1, 2, 3, 4, 5, 6, 7, 8, *range(0x0E, 0x1C), 0x7F, *range(0x80, 0xA0)] if c != 0x85), "",
    "Terminal colours: \u001b[1;31mred\u001b[0m and \u001b]8;;https://example.com\u0007link\u001b]8;;\u0007.", "",
    "A line that a terminal\bl\bl\bl writes over.", ""]), "Control characters except NUL, and terminal colour codes.",
    ["source view", "preview", "find", "copy", "autosave"])
add("unicode/case-and-search.md", """# Case and search

Search for each word of the first column. The second column holds what a reader expects to find too.

| Search | Text |
|:--|:--|
| strasse | Straße STRASSE STRAẞE |
| istanbul | İstanbul ISTANBUL ıstanbul i̇stanbul |
| σοφος | ΣΟΦΟΣ σοφός σοφος |
| cafe | café CAFÉ cafe\u0301 |
| ffi | oﬃce office |
| 1 | １ ¹ ① ١ १ |
| が | が か\u3099 ガ ｶﾞ |
| 각 | 각 \u1100\u1161\u11a8 |
| क्षि | क्षि क\u094d\u200dषि |
| å | å a\u030a Å Å |

An offset check: 😀😀😀 needle 👩‍👩‍👧‍👧 needle é\u0301\u0301 needle 𠮷野家 needle.

A long line with 200 matches: """ + "x😀y " * 200 + "\n", "Words whose capital, folded or composed form differs in length. For find and replace.",
    ["source view", "find", "word count"])

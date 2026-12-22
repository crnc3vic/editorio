"""One readable file per language or script.

The texts are Articles 1 to 6, 9, 19 and 24 of the Universal Declaration of Human Rights (United Nations, 1948), in the
transcriptions of the "UDHR in XML" project (https://efele.net/udhr). A script that has no translation shows the days and
months of the Unicode CLDR, or its letters.
"""
import json
import os
import unicodedata

from .core import READ, add

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "udhr.json"), encoding="utf-8") as _f:
    TEXTS = json.load(_f)

SCRIPT_NAMES = {
    "Latn": "Latin", "Grek": "Greek", "Cyrl": "Cyrillic", "Geor": "Georgian", "Armn": "Armenian", "Arab": "Arabic",
    "Hebr": "Hebrew", "Syrc": "Syriac", "Thaa": "Thaana", "Adlm": "Adlam", "Deva": "Devanagari", "Beng": "Bengali",
    "Guru": "Gurmukhi", "Gujr": "Gujarati", "Orya": "Odia", "Taml": "Tamil", "Telu": "Telugu", "Knda": "Kannada",
    "Mlym": "Malayalam", "Sinh": "Sinhala", "Gran": "Grantha", "Cakm": "Chakma", "Thai": "Thai", "Laoo": "Lao",
    "Khmr": "Khmer", "Mymr": "Myanmar", "Tavt": "Tai Viet", "Lana": "Tai Tham", "Tibt": "Tibetan", "Java": "Javanese",
    "Bali": "Balinese", "Hans": "Simplified Han", "Hant": "Traditional Han", "Hani": "Han", "Jpan": "Japanese",
    "Hang": "Hangul", "Yiii": "Yi", "Mong": "traditional Mongolian", "Tglg": "Baybayin",
    "Ethi": "Ethiopic", "Tfng": "Tifinagh", "Vaii": "Vai", "Cher": "Cherokee", "Cans": "Canadian syllabics",
    "Mtei": "Meetei Mayek",
}
RIGHT_TO_LEFT = {"Arab", "Hebr", "Syrc", "Thaa", "Adlm"}


def slug(title):
    """The name that GitHub gives a heading."""
    kept = (c for c in title.lower() if c in " -_" or unicodedata.category(c)[0] in "LMN")
    return "".join(kept).replace(" ", "-")


def article_file(text):
    articles = {number: (title, paragraphs) for number, title, paragraphs in text["articles"]}
    name = text["title"] or text["language"]
    first_title, first = articles[1]
    first_title = first_title or name
    lines = [f"# {name}", "", "> " + first[0], ""]
    if len(articles) == 1:
        half = len(first[0]) // 2
        cut = first[0].find(" ", half) if " " in first[0][half:] else half
        parts = [first[0][:cut].strip(), first[0][cut:].strip()]
        lines += [f"## {first_title}", "", f"**{parts[0]}**", "", f"*{parts[1]}*", "",
                  f"1. {parts[0]}", f"2. {parts[1]}", f"   - {name}", "", f"- [x] {parts[0]}", f"- [ ] {parts[1]}", "",
                  f"| {name} | 1 |", "|:--|--:|", f"| {parts[0]} | 123 |", f"| **{parts[1]}** | 4.5 |", "",
                  f"[{name}](#{slug(first_title)}) · `{name}` · ~~{name}~~", "", "```text", parts[0], parts[1], "```", ""]
        return "\n".join(lines)
    rest = [n for n in sorted(articles) if n != 1]
    title = {n: articles[n][0] or f"{name} {n}" for n in articles}
    body = {n: articles[n][1] for n in articles}
    a, b, c, d, e, f = rest[1], rest[2], rest[3], rest[4], rest[5], rest[-1]
    lines += [f"## {first_title}", ""]
    lines += [f"**{first[0]}**", "", *(p + "\n" for p in first[1:])]
    lines += [title[rest[0]], "-" * 20, "", *(p + "\n" for p in body[rest[0]])]
    lines += [f"### {title[a]}", "", f"*{body[a][0]}* `{title[a]}`", "",
              f"1. {body[b][0]}", f"2. {body[c][0]}", f"   - {body[d][0]}", f"   - ~~{title[d]}~~", "3. " + title[e], "",
              f"- [x] {title[b]}", f"- [ ] {title[c]}", "",
              f"| {first_title} | {title[a]} | 123 |", "|:--|:-:|--:|",
              f"| {title[b]} | {body[a][0]} | 1948 |", f"| {title[c]} | **{title[d]}** | 3.14 |", "",
              f"#### {title[e]}", "", *(p + "\n" for p in body[e]),
              f"```text\n{body[e][0]}\n```", "",
              f"##### {title[f]}", "", *(p + "\n" for p in body[f]),
              f"[{first_title}](#{slug(first_title)}) · [{title[f]}](https://example.com/{text['code']} \"{title[f]}\") · "
              f"[{title[a]}][1] · Editorio 7.3 (2026) · https://example.com/", "", f"[1]: #{slug(title[a])}", ""]
    return "\n".join(lines)


EXTRA = {
    "german": "## Groß und klein\n\nStraße, STRASSE, STRAẞE. Äpfel, Öl, Übermut. „Anführungszeichen“ und ‚einfache‘.\n",
    "dutch": "## IJ\n\nĳs, IJsland, Ĳsselmeer, geïnd, coöperatie.\n",
    "turkish": "## Noktalı ve noktasız I\n\nIğdır, ığdır, İzmir, izmir, DİYARBAKIR, diyarbakır, ISPARTA, ısparta. "
               "Büyük I ile küçük ı, büyük İ ile küçük i.\n",
    "croatian": "## Dvoslovi\n\nLjubav, NJUŠKA, džep. Isto kao jedan znak: ǈubav, Ǌ, ǆep. Čačkalica, ćup, đak, šuma, žaba.\n",
    "vietnamese": "## Dấu\n\n| a | ă | â | e | ê | o | ô | ơ | u | ư |\n|--|--|--|--|--|--|--|--|--|--|\n"
                  "| á | ắ | ấ | é | ế | ó | ố | ớ | ú | ứ |\n| ạ | ặ | ậ | ẹ | ệ | ọ | ộ | ợ | ụ | ự |\n\n"
                  "The same words with split marks: " + unicodedata.normalize("NFD", "Tiếng Việt, đường phố, nghiêng") + "\n",
    "yoruba": "## Àmì ohùn\n\nẸ̀kọ́, ọ̀rọ̀, ṣẹ́gun, ẹ̀yìn. The marks on ẹ and ọ have no single code point.\n",
    "greek": "## Τελικό σίγμα\n\nΟΔΥΣΣΕΥΣ, Οδυσσεύς, οδυσσεύς, σοφός, ΣΟΦΟΣ.\n",
    "greek-polytonic": "## Τόνοι καὶ πνεύματα\n\nᾌ ᾍ ᾎ ᾏ ᾳ ᾴ ᾷ ῥ Ῥ ῒ ΐ ῢ ΰ ᾽ ῾ · ᾨδή, Ἅιδης, μῆνιν ἄειδε θεὰ Πηληϊάδεω Ἀχιλῆος\n",
    "russian": "## Ударения\n\nЗа́мок и замо́к, всё ещё, ЁЛКА, ёлка. Дореформенное: миръ, Ѳеодоръ, ѣ.\n",
    "georgian": "## მთავრული\n\nᲡᲐᲥᲐᲠᲗᲕᲔᲚᲝ, საქართველო. Old letters: Ⴀ Ⴁ Ⴂ ⴀ ⴁ ⴂ.\n",
    "armenian": "## Կցագրեր\n\nև, եւ, ﬓ ﬔ ﬕ ﬖ ﬗ. Հարց՞, բացականչություն՜\n",
    "arabic": "## العَرَبِيَّةُ المُشَكَّلَةُ\n\nاللُّغَةُ العَرَبِيَّةُ جَمِيلَةٌ. مرحبـــــا. الأرقام: ٠١٢٣٤٥٦٧٨٩ و 0123456789. ﷺ ﷲ ﻻ\n\n"
              "```swift\nlet الاسم = \"مرحبا\" // تعليق\n```\n",
    "persian": "## نیم‌فاصله\n\nمی‌خواهم، کتاب‌ها، خانه‌ای. ارقام: ۰۱۲۳۴۵۶۷۸۹. گ چ پ ژ\n",
    "urdu": "## ہندسے\n\nاردو کے حروف: ٹ ڈ ڑ ں ھ ہ ۃ ے ۓ۔ ہندسے: ۰۱۲۳۴۵۶۷۸۹\n",
    "hebrew": "## ניקוד וטעמים\n\nבְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים אֵ֥ת הַשָּׁמַ֖יִם וְאֵ֥ת הָאָֽרֶץ׃\n\nשָׁלוֹם, צַהַ״ל, ג׳ירפה, בית־ספר. ₪ 1,234.50\n",
    "syriac": "## ܢܩܘܙܐ\n\nܫܠܵܡܵܐ ܐܸܠܘܼܟ݂ ܀ ܣܘܪܝܝܐ\n",
    "hindi": "## संयुक्ताक्षर\n\nक्ष, क्‍ष (ZWJ), क्‌ष (ZWNJ), त्र, ज्ञ, श्री, र्‍य, हिन्दी। अंक: ०१२३४५६७८९\n",
    "bengali": "## যুক্তাক্ষর\n\nক্ষ, জ্ঞ, র‍্যাম, র্য, ৎ। সংখ্যা: ০১২৩৪৫৬৭৮৯\n",
    "malayalam": "## ചില്ല്\n\nൻ ർ ൽ ൾ ൺ, and the older way: ന്‍ ര്‍ ല്‍ ള്‍ ണ്‍\n",
    "tamil": "## எழுத்து\n\nக்ஷ, ஸ்ரீ, கொ, கோ, கௌ. எண்கள்: ௧௨௩௪௫\n",
    "sinhala": "## බැඳි අකුරු\n\nශ්‍රී ලංකා, ක්‍ෂ, ප්‍ර, ර්‍ය\n",
    "thai": "## วรรณยุกต์\n\nที่นี่ ปู่ ป้า น้ำ ผู้ใหญ่ กตัญญู ๐๑๒๓๔๕๖๗๘๙ ฿ ๆ ฯลฯ\n\nZero-width spaces between words: ภาษา\u200bไทย\u200bง่าย\n",
    "burmese": "## ဂဏန်း\n\n၀၁၂၃၄၅၆၇၈၉ ကျွန်ုပ် မြန်မာ သင်္ဘော ယောက်ျား\n",
    "khmer": "## លេខ\n\n០១២៣៤៥៦៧៨៩ ស្ត្រី ក្រុម ខ្ញុំ ភាសា\u200bខ្មែរ\n",
    "tibetan": "## བརྩེགས་ཡིག\n\nཨོཾ་མ་ཎི་པདྨེ་ཧཱུྃ། བསྒྲུབས། རྒྱ། ༠༡༢༣༤༥༦༧༨༩ ༄༅།\n",
    "chinese-simplified": "## 标点与强调\n\n这是**重点。**后面的文字。这是**“引号”**中的文字。《书名》、〈篇名〉……——「引用」\n",
    "chinese-traditional": "## 標點與數字\n\n「引號」、『雙引號』，民國一一五年；壹貳參肆伍陸柒捌玖拾。龍、龜、鬱、籲\n",
    "cantonese": "## 口語\n\n佢哋喺度食緊嘢，唔該晒！我哋搭𨋢上去啦。冇嘢嘅，咗、嚟、啲、𠺢、𡃁、𨶙。\n",
    "japanese": "## ルビと文字の種類\n\n<ruby>漢字<rp>(</rp><rt>かんじ</rt><rp>)</rp></ruby>と<ruby>東<rt>とう</rt>京<rt>きょう</rt></ruby>。"
                "青空文庫：｜漢字《かんじ》。\n\n半角：ﾊﾝｶｸ ｶﾀｶﾅ ﾃﾞｽ｡ ｢ｶｷﾞｶｯｺ｣ 全角：ＡＢＣ１２３！\n\n"
                "人々、〻、〳〵、ゝゞヽヾ、ヶ月、か゚き゚、𛀁、㍿、㌔、①②③、（株）。\n\n縦書きの例：︵縦︶、ー、〜、～。\n",
    "korean": "## 자모\n\n완성형: 한국어 각힣. 조합형: " + unicodedata.normalize("NFD", "한국어 각힣")
              + ". 호환 자모: ㄱㄴㄷㅏㅑㅋㅋㅋ ㅠㅠ. 반각: ﾡﾤﾧﾨ.\n\n옛한글: 나랏〮말〯ᄊᆞ미〮 듀ᇰ귁〮에〮 달아〮\n",
    "mongolian-traditional": "## ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ\n\nᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ ᠢᠶᠠᠷ᠂ ᠠ᠊ ᠊ᠠ᠊ ᠊ᠠ᠃ With variation selectors: ᠠ᠋ ᠠ᠌ ᠠ᠍. With a vowel separator: ᠨᠡᠷ᠎ᠡ\n",
    "cherokee": "## ᏣᎳᎩ ꮳꮃꭹ\n\nᎠᎡᎢᎣᎤᎥ ꭰꭱꭲꭳꭴꭵ ᏸᏹᏺᏻᏼ\n",
    "amharic": "## ቁጥሮች\n\n፩ ፪ ፫ ፬ ፭ ፮ ፯ ፰ ፱ ፲ ፳ ፻ ፼። ሰላም፣ እንዴት ነህ፤ ደህና፡፡\n",
}
NOTES = {
    "turkish": "Dotted and dotless i.", "vietnamese": "Two marks on one letter, also as split marks.",
    "yoruba": "Marks that have no single code point.", "greek": "Final sigma.", "croatian": "Digraphs as one character.",
    "greek-polytonic": "Breathings, accents and iota subscript.", "arabic": "Vowel marks, tatweel, two sets of digits.",
    "persian": "Zero-width non-joiner inside words.", "urdu": "Letters for Nastaliq fonts.",
    "hebrew": "Vowel points and cantillation marks.", "hindi": "Conjuncts with joiner and non-joiner.",
    "thai": "No spaces between words.", "khmer": "Stacked consonants, no spaces between words.",
    "tibetan": "Deep stacks.", "cantonese": "Characters outside the basic plane.",
    "chinese-simplified": "Emphasis next to CJK punctuation.", "japanese": "Ruby, half-width kana, iteration marks.",
    "korean": "Precomposed, conjoining, compatibility and half-width jamo, old Hangul.",
    "vietnamese-han-nom": "Characters outside the basic plane.", "mongolian-traditional": "A vertical script with selectors.",
    "cherokee": "Capital and small letters.", "georgian": "Mtavruli capitals.", "german": "Sharp s, small and capital.",
}


def builder(name):
    return lambda: article_file(TEXTS[name]) + ("\n" + EXTRA[name] if name in EXTRA else "")


for _name, _text in TEXTS.items():
    _script = _text["script"]
    _what = f"{_text['language'].split(',')[0].split(' (')[0]}, {SCRIPT_NAMES[_script]} script"
    _what += ", right to left." if _script in RIGHT_TO_LEFT else "."
    add(f"writing-systems/{_name}.md", builder(_name), " ".join([_what, NOTES.get(_name, "")]).strip(), READ)

# Days and months from the Unicode CLDR.
CALENDARS = {
    "nko": ("N'Ko script, right to left.", "ߒߞߏ",
            "ߞߊ߯ߙߌߟߏ߲,ߞߐ߬ߓߊ߬ߟߏ߲,ߞߐ߬ߟߏ߲,ߞߎߣߎ߲ߟߏ߲,ߓߌߟߏ߲,ߛߌ߬ߣߌ߲߬ߟߏ߲,ߞߍ߲ߘߍߟߏ߲",
            "ߓߌ߲ߠߊߥߎߟߋ߲,ߞߏ߲ߞߏߜߍ,ߕߙߊߓߊ,ߞߏ߲ߞߏߘߌ߬ߓߌ,ߘߓߊ߬ߕߊ,ߥߊ߬ߛߌ߬ߥߙߊ,ߞߊ߬ߙߌߝߐ߭,ߘߓߊ߬ߓߌߟߊ,ߕߎߟߊߝߌ߲,ߞߏ߲ߓߌߕߌ߮,ߣߍߣߍߓߊ,ߞߏߟߌ߲ߞߏߟߌ߲"),
    "osage": ("Osage script, outside the basic plane.", "𐓏𐓘𐓻𐓘𐓻𐓟",
              "𐒹𐓘͘𐓬𐓘 𐓏𐓘𐓤𐓘͘𐓰𐓘𐓤𐓣,𐒹𐓘͘𐓬𐓘 𐓄𐓘𐓡𐓛͘𐓧𐓣,𐒹𐓘͘𐓬𐓘 𐓏𐓟𐓵𐓪͘𐓬𐓘,𐒹𐓘͘𐓬𐓘 𐓏𐓟𐓵𐓘𐓜𐓣,𐒹𐓘͘𐓬𐓘 𐓏𐓟𐓰𐓪𐓬𐓘,𐒹𐓘͘𐓬𐓘 𐓈𐓘 𐓵𐓘𐓲𐓘 𐓻𐓣͘,𐒹𐓘͘𐓬𐓘 𐓂𐓤𐓘𐓸𐓟 𐓣͘𐓤𐓟",
              "𐓀𐓣͘𐓪͘𐓬𐓘 𐓄𐓘𐓡𐓛͘𐓧𐓟,𐓀𐓣͘𐓪͘𐓬𐓘 𐓏𐓟𐓵𐓪͘𐓬𐓘,𐓀𐓣͘𐓪͘𐓬𐓘 𐓏𐓟𐓵𐓘𐓜𐓣,𐓀𐓣͘𐓪͘𐓬𐓘 𐓏𐓟𐓰𐓪𐓬𐓘,𐓀𐓣͘𐓪͘𐓬𐓘 𐓏𐓟𐓮𐓘𐓰𐓘"),
    "santali-ol-chiki": ("Santali, Ol Chiki script.", "ᱥᱟᱱᱛᱟᱲᱤ",
                         "ᱥᱤᱸᱜᱮ,ᱚᱛᱮ,ᱵᱟᱞᱮ,ᱥᱟᱹᱜᱩᱱ,ᱥᱟᱹᱨᱫᱤ,ᱡᱟᱹᱨᱩᱢ,ᱧᱩᱦᱩᱢ",
                         "ᱡᱟᱱᱣᱟᱨᱤ,ᱯᱷᱟᱨᱣᱟᱨᱤ,ᱢᱟᱨᱪ,ᱟᱯᱨᱮᱞ,ᱢᱮ,ᱡᱩᱱ,ᱡᱩᱞᱟᱭ,ᱟᱜᱟᱥᱛ,ᱥᱮᱯᱴᱮᱢᱵᱟᱨ,ᱚᱠᱴᱚᱵᱟᱨ,ᱱᱟᱣᱟᱢᱵᱟᱨ,ᱫᱤᱥᱟᱢᱵᱟᱨ"),
    "kashmiri": ("Kashmiri, Arabic script, right to left.", "کٲشُر",
                 "اَتھوار,ژٔندرٕروار,بۆموار,بودوار,برؠسوار,جُمہ,بٹوار",
                 "جنؤری,فرؤری,مارٕچ,اپریل,مئی,جوٗن,جُلَے,اگست,ستمبر,اکتوٗبر,نومبر,دَسَمبَر"),
    "sindhi-devanagari": ("Sindhi, Devanagari script with implosive letters.", "सिन्धी",
                          "आर्तवार,सूमर,मंगलु,ॿुधर,विस्पत,जुमो,छंछर",
                          "जनवरी,फेबरवरी,मार्चु,अप्रेल,मई,जून,जुलाई,आगस्ट,सप्टेंबर,आक्टोबर,नवंबर,डिसंबर"),
}


def calendar_file(name, days, months):
    days, months = days.split(","), months.split(",")
    return "\n".join(
        [f"# {name}", "", "> " + " ".join(days), "", f"## {days[0]}", "", f"**{days[1]}** *{days[2]}* `{days[3]}` ~~{days[4]}~~ "
         f"[{days[5]}](#{slug(days[0])}) 123", ""]
        + [f"{i}. {day}" for i, day in enumerate(days, 1)] + ["", f"### {months[0]}", ""]
        + [f"- [{'x' if i % 2 else ' '}] {month}" for i, month in enumerate(months)]
        + ["", f"| {name} | 1 |", "|:--|--:|"] + [f"| {month} | {i} |" for i, month in enumerate(months, 1)]
        + ["", "```text", *months, "```", ""])


for _name, (_what, *_parts) in CALENDARS.items():
    add(f"writing-systems/{_name}.md", (lambda parts: lambda: calendar_file(*parts))(_parts), _what, READ)

HANJA = """# 國漢文 混用

> 大韓民國은 民主共和國이다. 大韓民國의 主權은 國民에게 있고, 모든 權力은 國民으로부터 나온다.

## 漢字와 한글

**大韓民國**은 *民主共和國*이다. `主權` ~~權力~~ 國民(국민), 韓國(한국), 漢字(한자).

1. 主權
2. 權力
   - 國民

- [x] 民主
- [ ] 共和

| 漢字 | 한글 |
|:-:|--:|
| 大韓民國 | 대한민국 |
| 國民 | 국민 |

[漢字와 한글](#漢字와-한글)

```text
大韓民國은 民主共和國이다.
```
"""
add("writing-systems/korean-mixed-hanja.md", HANJA, "Korean in Hangul with Hanja: Article 1 of the constitution.", READ)

BOPOMOFO = """# 注音符號

## ㄓㄨˋ ㄧㄣ ㄈㄨˊ ㄏㄠˋ

> ㄖㄣˊ ㄖㄣˊ ㄕㄥ ㄦˊ ㄗˋ ㄧㄡˊ，ㄗㄞˋ ㄗㄨㄣ ㄧㄢˊ ㄏㄜˊ ㄑㄩㄢˊ ㄌㄧˋ ㄕㄤˋ ㄧˊ ㄌㄩˋ ㄆㄧㄥˊ ㄉㄥˇ。

<ruby>人<rt>ㄖㄣˊ</rt></ruby><ruby>人<rt>ㄖㄣˊ</rt></ruby><ruby>生<rt>ㄕㄥ</rt></ruby><ruby>而<rt>ㄦˊ</rt></ruby><ruby>自<rt>ㄗˋ</rt></ruby><ruby>由<rt>ㄧㄡˊ</rt></ruby>

| 字 | 注音 | 聲調 |
|:-:|:--|--:|
| 媽 | ㄇㄚ | 1 |
| 麻 | ㄇㄚˊ | 2 |
| 馬 | ㄇㄚˇ | 3 |
| 罵 | ㄇㄚˋ | 4 |
| 嗎 | ˙ㄇㄚ | 5 |

1. **ㄅㄆㄇㄈ** ㄉㄊㄋㄌ
2. *ㄍㄎㄏ* ㄐㄑㄒ
   - `ㄓㄔㄕㄖ` ㄗㄘㄙ
- [ ] 臺語：ㆠ ㆣ ㆡ ㆬ ㆭ
- [x] [ㄓㄨˋ ㄧㄣ](#注音符號)

```text
ㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦㄧㄨㄩ
```
"""
add("writing-systems/bopomofo.md", BOPOMOFO, "Bopomofo with tone marks, also as ruby text.", READ)


def letters(first, last):
    return " ".join(chr(c) for c in range(first, last + 1))


def signs(prefix, names, glue=""):
    return glue.join(unicodedata.lookup(prefix + n) for n in names.split(","))


GOTHIC = dict(a="AHSA", b="BAIRKAN", g="GIBA", d="DAGS", e="AIHVUS", q="QAIRTHRA", z="IUJA", h="HAGL", þ="THIUTH", i="EIS",
              k="KUSMA", l="LAGUS", m="MANNA", n="NAUTHS", j="JER", u="URUS", p="PAIRTHRA", r="RAIDA", s="SAUIL", t="TEIWS",
              w="WINJA", f="FAIHU", x="IGGWS", o="OTHAL")


def gothic(text):
    return "".join(unicodedata.lookup("GOTHIC LETTER " + GOTHIC[c]) if c in GOTHIC else c for c in text)


def historic():
    line_b = "LINEAR B SYLLABLE B"
    words = [("ti-ri-po", "tripod", "037 TI,053 RI,011 PO"), ("ko-no-so", "Knossos", "070 KO,052 NO,012 SO"),
             ("pa-i-to", "Phaistos", "003 PA,028 I,005 TO"), ("wa-na-ka", "king", "054 WA,006 NA,077 KA")]
    cuneiform = [("lugal", "king", "LUGAL"), ("e₂-gal", "palace", "E2,GAL"), ("dingir", "god", "AN"), ("ki", "earth", "KI")]
    alphabets = [
        ("Phoenician", 0x10900, 0x10915), ("Imperial Aramaic", 0x10840, 0x10855), ("Ugaritic", 0x10380, 0x1039D),
        ("Old Persian", 0x103A0, 0x103C3), ("Avestan", 0x10B00, 0x10B35), ("Old Italic", 0x10300, 0x1031F),
        ("Lycian", 0x10280, 0x1029C), ("Lydian", 0x10920, 0x10939), ("Carian", 0x102A0, 0x102D0),
        ("Old Turkic", 0x10C00, 0x10C48), ("Old Hungarian", 0x10C80, 0x10CB2), ("Glagolitic", 0x2C00, 0x2C2F),
        ("Old Permic", 0x10350, 0x10375), ("Elbasan", 0x10500, 0x10527), ("Caucasian Albanian", 0x10530, 0x10563),
        ("Brahmi", 0x11005, 0x11037), ("Linear A", 0x10600, 0x1061F), ("Anatolian hieroglyphs", 0x14400, 0x1441F),
        ("Cypro-Minoan", 0x12F90, 0x12FAF), ("Meroitic cursive", 0x109A0, 0x109B7), ("Nabataean", 0x10880, 0x1089E),
        ("Palmyrene", 0x10860, 0x10876), ("Manichaean", 0x10AC0, 0x10AE4), ("Sogdian", 0x10F30, 0x10F45),
        ("Old Uyghur", 0x10F70, 0x10F81), ("Samaritan", 0x0800, 0x0815), ("Shavian", 0x10450, 0x1047F),
        ("Deseret", 0x10400, 0x1044F), ("Osmanya", 0x10480, 0x1049D), ("Siddham", 0x11580, 0x115AE),
        ("Phags-pa", 0xA840, 0xA873), ("Tangut", 0x17000, 0x1701F), ("Khitan small script", 0x18B00, 0x18B1F),
        ("Nüshu", 0x1B170, 0x1B18F), ("Duployan", 0x1BC00, 0x1BC1F), ("Sutton SignWriting", 0x1D800, 0x1D81F),
    ]
    egyptian = "EGYPTIAN HIEROGLYPH "
    return "\n".join([
        "# Historic scripts", "",
        "## " + signs("CUNEIFORM SIGN ", "LUGAL,E2,GAL"), "", "| Sumerian | Meaning | Signs |", "|:--|:--|:-:|",
        *(f"| {a} | {b} | {signs('CUNEIFORM SIGN ', c)} |" for a, b, c in cuneiform), "",
        "## " + signs(egyptian, "S034,U028,S029"), "",
        "An offering which the king gives: **" + signs(egyptian, "M023,X001,R004,X008") + "**", "",
        "> " + signs(egyptian, "G001,M017,D036,G043,D058,Q003,I009,G017,N035,D021,O004,V028,AA001,F032,S029,N037,N029,V031,"
                     "W011,X001,V013,D046,I010", " "), "",
        "With format controls: " + chr(0x13000) + chr(0x13430) + chr(0x13001) + chr(0x13431) + chr(0x13002), "",
        "## " + gothic("atta unsar"), "", gothic("atta unsar þu in himinam, weihnai namo þein. *qimai þiudinassus þeins.*"), "",
        "## " + signs(line_b, words[0][2]), "", *(f"1. {signs(line_b, c)} — {a}, {b}" for a, b, c in words), "",
        "## ᚠᚢᚦᚨᚱᚲ", "", "ᚠᛖᚩᚻ ᛒᛦᚦ ᚠᚱᚩᚠᚢᚱ ᚠᛁᚱᚪ ᚷᛖᚻᚹᛦᛚᚳᚢᛗ", "", "```text", "᚛ᚁᚂᚃᚄᚅ ᚆᚇᚈᚉᚊ᚜", "```", "",
        "## Letters", "", *(f"- **{name}:** {letters(a, b)}" for name, a, b in alphabets), ""])


def other_living():
    rows = [
        ("Buginese", 0x1A00, 0x1A16), ("Sundanese", 0x1B83, 0x1BA0), ("Batak", 0x1BC0, 0x1BE5), ("Rejang", 0xA930, 0xA946),
        ("Hanunoo", 0x1720, 0x1731), ("Buhid", 0x1740, 0x1751), ("Tagbanwa", 0x1760, 0x176C), ("Cham", 0xAA00, 0xAA28),
        ("Tai Le", 0x1950, 0x196D), ("New Tai Lue", 0x1980, 0x19AB), ("Kayah Li", 0xA90A, 0xA925), ("Lisu", 0xA4D0, 0xA4F7),
        ("Miao", 0x16F00, 0x16F44), ("Pahawh Hmong", 0x16B00, 0x16B2F), ("Nyiakeng Puachue Hmong", 0x1E100, 0x1E12C),
        ("Lepcha", 0x1C00, 0x1C23), ("Limbu", 0x1900, 0x191E), ("Newa", 0x11400, 0x11434), ("Tirhuta", 0x11480, 0x114AF),
        ("Kaithi", 0x11083, 0x110AF), ("Modi", 0x11600, 0x1162F), ("Sharada", 0x11183, 0x111B2), ("Takri", 0x11680, 0x116AA),
        ("Dogra", 0x11800, 0x1182B), ("Saurashtra", 0xA882, 0xA8B3), ("Syloti Nagri", 0xA80C, 0xA822),
        ("Gunjala Gondi", 0x11D6C, 0x11D89), ("Masaram Gondi", 0x11D0C, 0x11D30), ("Sora Sompeng", 0x110D0, 0x110E8),
        ("Warang Citi", 0x118A0, 0x118DF), ("Mro", 0x16A40, 0x16A5E), ("Wancho", 0x1E2C0, 0x1E2EB), ("Toto", 0x1E290, 0x1E2AD),
        ("Nag Mundari", 0x1E4D0, 0x1E4EB), ("Hanifi Rohingya", 0x10D00, 0x10D23), ("Mandaic", 0x0840, 0x0858),
        ("Coptic", 0x2C80, 0x2CB1), ("Bamum", 0xA6A0, 0xA6E5), ("Bassa Vah", 0x16AD0, 0x16AED),
        ("Mende Kikakui", 0x1E800, 0x1E830), ("Medefaidrin", 0x16E40, 0x16E7F), ("Garay", 0x10D4A, 0x10D65),
        ("Kirat Rai", 0x16D43, 0x16D67), ("Vithkuqi", 0x10570, 0x1057A), ("Braille", 0x2801, 0x283F),
    ]
    return "\n".join(["# Living scripts with few writers", "",
                      *(f"## {name} {chr(a)}{chr(a + 1)}\n\n{letters(a, b)}\n" for name, a, b in rows),
                      "| Script | First letter |", "|:--|:-:|", *(f"| {name} | {chr(a)} |" for name, a, _ in rows), ""])


add("writing-systems/historic-scripts.md", historic,
    "Cuneiform, hieroglyphs, Gothic, Linear B, runes, Ogham, and the letters of 36 more scripts. Most are outside the basic "
    "plane.", READ)
add("writing-systems/other-living-scripts.md", other_living,
    "The letters of 45 living scripts with few writers. Many have no font on a Mac: boxes are right, lost text is not.", READ)

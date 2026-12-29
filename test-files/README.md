# Markdown test files

These files hold every edge case that Editorio must open: all writing systems, all of Unicode, all of Markdown, old
encodings, damaged bytes, huge sizes and strange names. Tests run on all of them, and people pick from them to test a change
by hand.

## Make the files

```bash
python3 test-files/generate.py
```

The files up to 200 KB are in git. The command writes the rest, about 620 MB. It needs Python 3.8 or later. The same files come
out on each run. `python3 test-files/generate.py limits/one-line-60mb.md` writes one file, `--help` shows the rest.

The generator never deletes a file, and it keeps a file whose content you changed. `--force` writes such a file again.

## Pick files for a change

1. Find the feature that your change touches in the last column of the tables.
2. Open each file of that feature. Look at the top, scroll to the end, and use the feature.
3. Always add these: `markdown/commonmark.md`, `01-mixed-2MB.md`, `03-mixed-60MB.md`, `writing-systems/arabic.md`,
   `writing-systems/japanese.md`, `unicode/emoji.md` and `19-empty.md`.

Boxes in place of letters are right for a script without a font on your Mac. Missing, doubled or moved text is a fault.

## Add a file

1. Add it to a module in `generator/`. The name of the file says what it tests.
2. Run `python3 test-files/generate.py`. It writes the file, the tables below, `manifest.json` and `.gitignore`.
3. Run the tests. `python3 test-files/generate.py --check` says whether git holds what the generator makes.

Write the text yourself, or use text that is free. No real person, address, path or document: this repository is public.

## Tests that use the files

- `EditorioCore/tests/test_files.rs`: the parser ends in time, does not crash, and gives valid byte offsets.
- `Editorio/EditorioTests/Document/TestFilesTests.swift`: each file opens with all of its text, a save writes the same bytes, and
  the preview is there. In `writing-systems/`, `encodings/` and `real-life/` it must show every word.

Both read `manifest.json`. A known fault of the app is an expected failure (Swift, `Fault`) or an ignored test (Rust): remove the
mark when you fix the fault. When macOS asks whether the test app may read your Documents folder and nobody can answer, copy the
set to another folder and name it in `TEST_RUNNER_EDITORIO_TEST_FILES`.

They skip a file that is not on the disk and say so. A file in the manifest `opens` as:

| Value | What the app must do |
|:--|:--|
| `text` | Open it. The text is the file read as `charset`, without the byte-order mark. |
| `damaged` | Open it, although the bytes are valid in no encoding. A save writes the same bytes. |
| `refused` | Not open it, and say why: it holds NUL bytes or binary data. |

## Sources

The texts in `writing-systems/` are articles of the Universal Declaration of Human Rights (United Nations, 1948). The
transcriptions come from [UDHR in XML](https://efele.net/udhr); those for Odia, Assamese, Meetei Mayek and Balinese were typed
from Wikipedia and Omniglot. Korean with Hanja shows Article 1 of the constitution of South Korea. Names of days and months come from the
[Unicode CLDR](https://cldr.unicode.org). All other text was written for this set.

## Files

<!-- table: written by generate.py -->

302 files, 1.8 MB in git, 717.0 MB in all.

### Stress files

The first set. Scripts and people use these names, so they stay as they are.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `01-mixed-2MB.md` | 2.0 MB | no | Mixed document: headings, lists, tasks, code fences in 7 languages, tables, links, missing images, nested quotes, rules. The normal large file: preview and editing work. | all |
| `02-mixed-15MB.md` | 15.0 MB | no | Mixed document: headings, lists, tasks, code fences in 7 languages, tables, links, missing images, nested quotes, rules. Over the 10 MB preview limit: source only. | source, minimap, find, go to line, autosave, live reload |
| `03-mixed-60MB.md` | 60.0 MB | no | Mixed document: headings, lists, tasks, code fences in 7 languages, tables, links, missing images, nested quotes, rules. Over 50 MB: read-only and mapped into memory. | source, minimap, find, go to line, autosave, live reload |
| `04-long-lines-no-newlines.md` | 4.6 MB | no | No newline at all: a run of 1.5 million letters, then 2 MB of words and inline marks on the same line. | source, preview, minimap, find, go to line, autosave, live reload |
| `05-long-lines-several.md` | 4.8 MB | no | Four lines over 1 MB each, and one table row with 200,000 cells. | source, preview, minimap, find, go to line, autosave, live reload |
| `06-broken-tables.md` | 2.3 MB | no | Ragged rows, missing pipes, header only, no separator, wrong separator, escaped pipes, and a table of 500 columns with 2000 ragged rows. | source, preview, split, minimap, copy, export |
| `07-fences-unclosed-nested.md` | 1.8 MB | no | An unclosed fence at the top, a nested fence of 4 backticks, a tilde fence closed by backticks, indented fences, 5000 bare fences, and a last fence that never closes. | source, preview, split, minimap, outline, copy, export |
| `08-mixed-line-endings.md` | 3.6 MB | no | 60,000 lines that end in CRLF, LF or CR at random. | source, preview, split, minimap, find, go to line, copy, autosave, live reload |
| `09-unicode-heavy.md` | 3.5 MB | no | CJK, Arabic, Hebrew, bidi overrides, stacked marks, joined emoji, zero-width characters and characters outside the basic plane, 3000 times. | all |
| `10-deep-nesting.md` | 144.4 KB | yes | Lists and quotes nested 200 levels deep, quotes and lists mixed, 5000 nested brackets, 10,000 asterisks. | source, preview, split, copy, export |
| `11-html-soup.md` | 2.1 MB | no | 20,000 unclosed nested `div`s, a table without closing tags, crossed inline tags, script, style, iframe, and a comment that never closes. | source, preview, split, minimap, copy, export |
| `12-frontmatter-malformed.md` | 472 B | yes | Front matter with an open string, an open list, wrong indents, a closing line of 4 dashes and a TOML mark. | source, preview, split, outline, find, copy, export, word count |
| `13-frontmatter-never-closed.md` | 537.1 KB | no | Front matter that opens and never closes, with 50,000 keys. | source, preview, split, outline, find, copy, export, word count |
| `14-bom.md` | 97.7 KB | yes | UTF-8 with a byte-order mark, 100 KB in one line. | source, preview, find, copy, autosave, live reload |
| `15-invalid-utf8.md` | 293.0 KB | no | Invalid UTF-8: lone continuation bytes, overlong forms, cut sequences, encoded surrogates. | source, preview, find, copy, autosave, live reload |
| `16-utf16le.md` | 80 B | yes | UTF-16 LE with a byte-order mark. | source, preview, find, copy, autosave, live reload |
| `17-100k-headings.md` | 3.6 MB | no | 100,000 headings, levels 1 to 6. | source, preview, minimap, outline, find, go to line, autosave, live reload |
| `18-thousands-of-images.md` | 156.2 KB | yes | 5000 images from `images/`: small, 4000 px wide, 20,000 px tall, a corrupt PNG and a missing file. | preview, split, copy, export |
| `19-empty.md` | 0 B | yes | 0 bytes. | all |
| `20-whitespace-only.md` | 2.9 KB | yes | Only spaces, tabs, line ends, and no-break, em and ideographic spaces. | source, preview, split, outline, find, copy, export, word count |
| `21-null-bytes.md` | 9.8 KB | yes | NUL bytes near the start: the app refuses the file and says why. | source, find, copy, autosave, live reload |

### Writing systems

One file per language or script. Each has headings, lists, a table, code, links and emphasis in that script.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `english.md` | 1.8 KB | yes | English, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `german.md` | 2.0 KB | yes | German, Latin script. Sharp s, small and capital. | source, preview, split, outline, find, copy, export, word count |
| `french.md` | 2.0 KB | yes | French, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `spanish.md` | 1.9 KB | yes | Spanish, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `portuguese.md` | 1.9 KB | yes | Portuguese, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `italian.md` | 2.0 KB | yes | Italian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `dutch.md` | 2.0 KB | yes | Dutch, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `swedish.md` | 1.8 KB | yes | Swedish, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `finnish.md` | 2.0 KB | yes | Finnish, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `croatian.md` | 1.9 KB | yes | Croatian, Latin script. Digraphs as one character. | source, preview, split, outline, find, copy, export, word count |
| `polish.md` | 1.9 KB | yes | Polish, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `czech.md` | 1.8 KB | yes | Czech, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `hungarian.md` | 2.0 KB | yes | Hungarian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `romanian.md` | 2.1 KB | yes | Romanian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `lithuanian.md` | 1.9 KB | yes | Lithuanian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `latvian.md` | 1.9 KB | yes | Latvian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `turkish.md` | 1.9 KB | yes | Turkish, Latin script. Dotted and dotless i. | source, preview, split, outline, find, copy, export, word count |
| `azerbaijani.md` | 2.0 KB | yes | Azerbaijani, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `maltese.md` | 2.1 KB | yes | Maltese, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `welsh.md` | 1.8 KB | yes | Welsh, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `icelandic.md` | 1.9 KB | yes | Icelandic, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `vietnamese.md` | 2.8 KB | yes | Vietnamese, Latin script. Two marks on one letter, also as split marks. | source, preview, split, outline, find, copy, export, word count |
| `indonesian.md` | 1.9 KB | yes | Indonesian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `swahili.md` | 1.8 KB | yes | Swahili, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `hausa.md` | 2.5 KB | yes | Hausa, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `yoruba.md` | 3.4 KB | yes | Yoruba, Latin script. Marks that have no single code point. | source, preview, split, outline, find, copy, export, word count |
| `navajo.md` | 3.2 KB | yes | Navajo, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `hawaiian.md` | 2.1 KB | yes | Hawaiian, Latin script. | source, preview, split, outline, find, copy, export, word count |
| `greek.md` | 3.5 KB | yes | Greek, Greek script. Final sigma. | source, preview, split, outline, find, copy, export, word count |
| `greek-polytonic.md` | 3.9 KB | yes | Greek, Greek script. Breathings, accents and iota subscript. | source, preview, split, outline, find, copy, export, word count |
| `russian.md` | 3.3 KB | yes | Russian, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `ukrainian.md` | 3.0 KB | yes | Ukrainian, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `serbian-cyrillic.md` | 2.7 KB | yes | Serbian, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `bulgarian.md` | 2.8 KB | yes | Bulgarian, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `kazakh.md` | 3.3 KB | yes | Kazakh, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `kyrgyz.md` | 3.3 KB | yes | Kirghiz, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `tatar.md` | 3.2 KB | yes | Tatar, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `mongolian-cyrillic.md` | 3.9 KB | yes | Mongolian, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `abkhaz.md` | 3.1 KB | yes | Abkhaz, Cyrillic script. | source, preview, split, outline, find, copy, export, word count |
| `georgian.md` | 4.8 KB | yes | Georgian, Georgian script. Mtavruli capitals. | source, preview, split, outline, find, copy, export, word count |
| `armenian.md` | 3.1 KB | yes | Armenian, Armenian script. | source, preview, split, outline, find, copy, export, word count |
| `arabic.md` | 2.7 KB | yes | Arabic, Arabic script, right to left. Vowel marks, tatweel, two sets of digits. | source, preview, split, outline, find, copy, export, word count |
| `persian.md` | 2.8 KB | yes | Farsi, Arabic script, right to left. Zero-width non-joiner inside words. | source, preview, split, outline, find, copy, export, word count |
| `urdu.md` | 2.8 KB | yes | Urdu, Arabic script, right to left. Letters for Nastaliq fonts. | source, preview, split, outline, find, copy, export, word count |
| `uyghur.md` | 3.5 KB | yes | Uyghur, Arabic script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `pashto.md` | 2.9 KB | yes | Pashto, Arabic script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `hebrew.md` | 2.4 KB | yes | Hebrew, Hebrew script, right to left. Vowel points and cantillation marks. | source, preview, split, outline, find, copy, export, word count |
| `yiddish.md` | 3.4 KB | yes | Yiddish, Hebrew script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `syriac.md` | 2.4 KB | yes | Assyrian Neo-Aramaic, Syriac script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `dhivehi-thaana.md` | 6.9 KB | yes | Maldivian, Thaana script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `fulani-adlam.md` | 5.6 KB | yes | Pular, Adlam script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `hindi.md` | 4.7 KB | yes | Hindi, Devanagari script. Conjuncts with joiner and non-joiner. | source, preview, split, outline, find, copy, export, word count |
| `marathi.md` | 4.3 KB | yes | Marathi, Devanagari script. | source, preview, split, outline, find, copy, export, word count |
| `nepali.md` | 4.3 KB | yes | Nepali, Devanagari script. | source, preview, split, outline, find, copy, export, word count |
| `sanskrit.md` | 4.3 KB | yes | Sanskrit, Devanagari script. | source, preview, split, outline, find, copy, export, word count |
| `bengali.md` | 4.2 KB | yes | Bengali, Bengali script. | source, preview, split, outline, find, copy, export, word count |
| `punjabi-gurmukhi.md` | 4.7 KB | yes | Panjabi, Gurmukhi script. | source, preview, split, outline, find, copy, export, word count |
| `gujarati.md` | 4.5 KB | yes | Gujarati, Gujarati script. | source, preview, split, outline, find, copy, export, word count |
| `tamil.md` | 5.8 KB | yes | Tamil, Tamil script. | source, preview, split, outline, find, copy, export, word count |
| `telugu.md` | 4.5 KB | yes | Telugu, Telugu script. | source, preview, split, outline, find, copy, export, word count |
| `kannada.md` | 4.3 KB | yes | Kannada, Kannada script. | source, preview, split, outline, find, copy, export, word count |
| `malayalam.md` | 5.4 KB | yes | Malayalam, Malayalam script. | source, preview, split, outline, find, copy, export, word count |
| `sinhala.md` | 4.8 KB | yes | Sinhala, Sinhala script. | source, preview, split, outline, find, copy, export, word count |
| `sanskrit-grantha.md` | 5.5 KB | yes | Sanskrit, Grantha script. | source, preview, split, outline, find, copy, export, word count |
| `chakma.md` | 4.9 KB | yes | Chakma, Chakma script. | source, preview, split, outline, find, copy, export, word count |
| `thai.md` | 3.9 KB | yes | Thai, Thai script. No spaces between words. | source, preview, split, outline, find, copy, export, word count |
| `lao.md` | 4.3 KB | yes | Lao, Lao script. | source, preview, split, outline, find, copy, export, word count |
| `khmer.md` | 4.9 KB | yes | Khmer, Khmer script. Stacked consonants, no spaces between words. | source, preview, split, outline, find, copy, export, word count |
| `burmese.md` | 6.8 KB | yes | Burmese, Myanmar script. | source, preview, split, outline, find, copy, export, word count |
| `shan.md` | 6.2 KB | yes | Shan, Myanmar script. | source, preview, split, outline, find, copy, export, word count |
| `mon.md` | 6.8 KB | yes | Mon, Myanmar script. | source, preview, split, outline, find, copy, export, word count |
| `tai-viet.md` | 3.7 KB | yes | Tai Dam, Tai Viet script. | source, preview, split, outline, find, copy, export, word count |
| `tai-tham.md` | 4.6 KB | yes | Khün, Tai Tham script. | source, preview, split, outline, find, copy, export, word count |
| `tibetan.md` | 6.3 KB | yes | Tibetan, Tibetan script. Deep stacks. | source, preview, split, outline, find, copy, export, word count |
| `dzongkha.md` | 6.4 KB | yes | Dzongkha, Tibetan script. | source, preview, split, outline, find, copy, export, word count |
| `javanese.md` | 4.8 KB | yes | Javanese, Javanese script. | source, preview, split, outline, find, copy, export, word count |
| `chinese-simplified.md` | 1.7 KB | yes | Chinese, Simplified Han script. Emphasis next to CJK punctuation. | source, preview, split, outline, find, copy, export, word count |
| `chinese-traditional.md` | 1.7 KB | yes | Chinese, Traditional Han script. | source, preview, split, outline, find, copy, export, word count |
| `cantonese.md` | 1.7 KB | yes | Chinese, Han script. Characters outside the basic plane. | source, preview, split, outline, find, copy, export, word count |
| `vietnamese-han-nom.md` | 1.5 KB | yes | Vietnamese, Han script. Characters outside the basic plane. | source, preview, split, outline, find, copy, export, word count |
| `japanese.md` | 2.7 KB | yes | Japanese, Japanese script. Ruby, half-width kana, iteration marks. | source, preview, split, outline, find, copy, export, word count |
| `korean.md` | 2.3 KB | yes | Korean, Hangul script. Precomposed, conjoining, compatibility and half-width jamo, old Hangul. | source, preview, split, outline, find, copy, export, word count |
| `yi.md` | 1.8 KB | yes | Nuosu, Yi script. | source, preview, split, outline, find, copy, export, word count |
| `mongolian-traditional.md` | 3.8 KB | yes | Mongolian, traditional Mongolian script. A vertical script with selectors. | source, preview, split, outline, find, copy, export, word count |
| `tagalog-baybayin.md` | 2.8 KB | yes | Tagalog, Baybayin script. | source, preview, split, outline, find, copy, export, word count |
| `amharic.md` | 3.4 KB | yes | Amharic, Ethiopic script. | source, preview, split, outline, find, copy, export, word count |
| `tigrinya.md` | 3.0 KB | yes | Tigrigna, Ethiopic script. | source, preview, split, outline, find, copy, export, word count |
| `tamazight-tifinagh.md` | 3.6 KB | yes | Tamazight, Tifinagh script. | source, preview, split, outline, find, copy, export, word count |
| `vai.md` | 3.5 KB | yes | Vai, Vai script. | source, preview, split, outline, find, copy, export, word count |
| `cherokee.md` | 3.7 KB | yes | Cherokee, Cherokee script. Capital and small letters. | source, preview, split, outline, find, copy, export, word count |
| `cree-syllabics.md` | 4.9 KB | yes | Cree, Canadian syllabics script. | source, preview, split, outline, find, copy, export, word count |
| `inuktitut-syllabics.md` | 6.0 KB | yes | Inuktitut, Canadian syllabics script. | source, preview, split, outline, find, copy, export, word count |
| `ojibwe-syllabics.md` | 4.3 KB | yes | Ojibwa, Canadian syllabics script. | source, preview, split, outline, find, copy, export, word count |
| `odia.md` | 3.4 KB | yes | Odia, Odia script. | source, preview, split, outline, find, copy, export, word count |
| `assamese.md` | 1.8 KB | yes | Assamese, Bengali script. | source, preview, split, outline, find, copy, export, word count |
| `meetei-mayek.md` | 2.7 KB | yes | Meitei, Meetei Mayek script. | source, preview, split, outline, find, copy, export, word count |
| `balinese.md` | 2.7 KB | yes | Balinese, Balinese script. | source, preview, split, outline, find, copy, export, word count |
| `nko.md` | 1.2 KB | yes | N'Ko script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `osage.md` | 2.0 KB | yes | Osage script, outside the basic plane. | source, preview, split, outline, find, copy, export, word count |
| `santali-ol-chiki.md` | 1.3 KB | yes | Santali, Ol Chiki script. | source, preview, split, outline, find, copy, export, word count |
| `kashmiri.md` | 991 B | yes | Kashmiri, Arabic script, right to left. | source, preview, split, outline, find, copy, export, word count |
| `sindhi-devanagari.md` | 1.2 KB | yes | Sindhi, Devanagari script with implosive letters. | source, preview, split, outline, find, copy, export, word count |
| `korean-mixed-hanja.md` | 524 B | yes | Korean in Hangul with Hanja: Article 1 of the constitution. | source, preview, split, outline, find, copy, export, word count |
| `bopomofo.md` | 781 B | yes | Bopomofo with tone marks, also as ruby text. | source, preview, split, outline, find, copy, export, word count |
| `historic-scripts.md` | 8.1 KB | yes | Cuneiform, hieroglyphs, Gothic, Linear B, runes, Ogham, and the letters of 36 more scripts. Most are outside the basic plane. | source, preview, split, outline, find, copy, export, word count |
| `other-living-scripts.md` | 9.7 KB | yes | The letters of 45 living scripts with few writers. Many have no font on a Mac: boxes are right, lost text is not. | source, preview, split, outline, find, copy, export, word count |

### Unicode

One Unicode subject per file.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `emoji.md` | 9.7 KB | yes | Every emoji form: skin tones, joined families and jobs, all region flags, tag flags, keycaps, text and emoji style, broken sequences. | source, preview, split, minimap, outline, find, copy, export, word count |
| `bidi.md` | 1.4 KB | yes | Hebrew, Arabic and English in one line, in lists, tables and code, and every bidi control character. | source, preview, split, outline, find, copy, export, word count |
| `nfc-and-nfd.md` | 1.3 KB | yes | The same words with composed and with split marks, as text, headings and link targets. | source, preview, split, outline, find, copy, export, word count |
| `combining-marks.md` | 2.7 KB | yes | Marks on letters, up to 500 on one, marks with no letter, and marks next to Markdown marks. | source, preview, split, outline, find, copy, export, word count |
| `spaces-and-invisible.md` | 1.9 KB | yes | 33 kinds of spaces and invisible characters, in text and next to Markdown marks. | source, preview, find, copy, word count |
| `variation-sequences.md` | 797 B | yes | Ideographic, standard and Mongolian variation selectors, also without a base. | source, preview, find, copy, word count |
| `ligatures-and-maths.md` | 1.3 KB | yes | Ligatures, maths alphabets, fractions, circled numbers, music, boxes. | source, preview, find, copy, word count |
| `private-use-and-noncharacters.md` | 496 B | yes | Private use characters, noncharacters and code points that are not assigned. | source, preview, find, copy, autosave |
| `line-separators.md` | 452 B | yes | U+2028, U+2029, U+0085, vertical tab and form feed. The app and other tools count such lines in different ways. | source, preview, split, minimap, find, go to line, copy |
| `look-alikes.md` | 1000 B | yes | Letters and marks of other scripts that look like Latin letters and Markdown marks. | source, preview, find, copy, word count |
| `fullwidth-markdown.md` | 823 B | yes | Full-width marks that look like Markdown and are not, next to the real marks. | source, preview, split, outline, find, copy, export, word count |
| `anchors.md` | 3.3 KB | yes | Links to headings in 14 scripts, plain and percent-encoded, and three headings with one name. | preview, outline, export |
| `every-block.md` | 51.6 KB | yes | Up to 32 characters of each Unicode block. Boxes for missing fonts are right; missing or moved text is not. | source, preview, outline, find, copy |
| `control-characters.md` | 1.9 KB | yes | Control characters except NUL, and terminal colour codes. | source, preview, find, copy, autosave |
| `case-and-search.md` | 2.0 KB | yes | Words whose capital, folded or composed form differs in length. For find and replace. | source, find, word count |

### Markdown

One part of the Markdown syntax per file.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `commonmark.md` | 1.3 KB | yes | Every part of CommonMark once. | source, preview, split, outline, find, copy, export, word count |
| `gfm.md` | 684 B | yes | Every GitHub addition once: tables, strike, tasks, bare links, alerts, footnotes, filtered tags. | source, preview, split, outline, find, copy, export, word count |
| `headings.md` | 1.2 KB | yes | All heading forms, also empty, closed, indented, repeated, in lists and quotes, and `#` in code. | source, preview, split, minimap, outline, find, go to line, copy, export, word count |
| `emphasis.md` | 820 B | yes | Nested, crossed, open and escaped emphasis, inside words, and next to CJK punctuation. | source, preview, split, outline, find, copy, export, word count |
| `paragraphs-and-breaks.md` | 618 B | yes | Soft and hard breaks, lazy continuation, empty lines and lines of spaces. No newline at the end. | source, preview, split, copy, export, word count |
| `lists.md` | 976 B | yes | Bullets, numbers that start anywhere, loose and tight, mixed nesting, empty items, blocks in items. | source, preview, split, outline, copy, export, word count |
| `task-lists.md` | 581 B | yes | Task lists in every form, also nested, in quotes, in other scripts, and forms that are no task. | source, preview, split, copy, export, autosave, word count |
| `links.md` | 2.8 KB | yes | Inline links with every kind of title and address, relative, anchor, mail and script links, automatic links. | source, preview, split, outline, find, copy, export, word count |
| `reference-links.md` | 1.5 KB | yes | Full, short, missing, double, unused and broken definitions, in quotes and lists, case folding. | source, preview, split, outline, find, copy, export, word count |
| `footnotes.md` | 821 B | yes | Footnotes with many lines, blocks, repeats, no definition, no use, in headings, tables and other notes. | source, preview, split, outline, find, copy, export, word count |
| `alerts.md` | 901 B | yes | GitHub and Obsidian alerts, with own titles, nested, empty, in lists, and unknown names. | source, preview, split, outline, find, copy, export, word count |
| `maths.md` | 603 B | yes | Maths in every notation, with prices, tables, open marks and escapes. The text must stay complete when it is not drawn. | source, preview, split, outline, find, copy, export, word count |
| `mermaid.md` | 653 B | yes | Mermaid diagrams of five kinds, a broken one, an empty one, and other diagram languages. | source, preview, split, outline, find, copy, export, word count |
| `tables.md` | 1.8 KB | yes | Tables with CJK, right-to-left and emoji cells, long cells, bars in code, ragged rows, tables in quotes and lists. | source, preview, split, outline, find, copy, export, word count |
| `code-fences.md` | 4.4 KB | yes | Fences in 43 languages, nested, indented, empty, in lists and quotes, with info strings, and one that never closes. | source, preview, split, minimap, outline, find, copy, export, word count |
| `tabs-and-spaces.md` | 465 B | yes | Tabs where the syntax expects spaces: code, lists, quotes, headings, tables, rules. | source, preview, split, copy, export, word count |
| `html.md` | 1.9 KB | yes | HTML that READMEs use: details, tables, centered images, inline tags, comments, and tags that must not run or show. | source, preview, split, outline, find, copy, export, word count |
| `entities.md` | 563 B | yes | Named, decimal and hexadecimal entities, wrong ones, and entities that must not act as marks. | source, preview, split, outline, find, copy, export, word count |
| `smart-punctuation.md` | 366 B | yes | Straight quotes, dashes and dots that the preview may change. The source must stay as it is. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-yaml.md` | 407 B | yes | YAML front matter with lists, nested keys, long text, comments. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-toml.md` | 225 B | yes | TOML front matter with tables. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-json.md` | 134 B | yes | JSON front matter, which Hugo reads. The app may show it as text. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-crlf.md` | 117 B | yes | YAML front matter in a file with CRLF line ends. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-empty.md` | 80 B | yes | Front matter with nothing in it. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-dots.md` | 102 B | yes | YAML front matter that three dots close. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-not-first.md` | 105 B | yes | An empty line stands above, so the block is no front matter. | source, preview, split, outline, find, copy, export, word count |
| `rule-at-the-top.md` | 73 B | yes | A rule in the first line and a second rule below. | source, preview, split, outline, find, copy, export, word count |
| `wiki-links.md` | 618 B | yes | Wiki links, embeds, tags, block ids, comments and highlights of note apps. The text must stay complete. | source, preview, split, outline, find, copy, export, word count |
| `images.md` | 1.4 KB | yes | Images with every kind of address: spaces, other scripts, data, remote, missing, corrupt, in tables and links. | preview, split, copy, export |
| `other-dialects.md` | 849 B | yes | Definition lists, marks, containers, attributes, MDX, templates and grid tables that the app does not know. No text may get lost. | source, preview, split, outline, find, copy, export, word count |

### Encodings and bytes

Files that are not plain UTF-8, or that are damaged.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `latin-1-french.md` | 1.8 KB | yes | ISO 8859-1 (Latin-1), French. | source, preview, find, copy, autosave, live reload |
| `windows-1252-german.md` | 1.8 KB | yes | Windows-1252, German, with euro sign and curly quotes. | source, preview, find, copy, autosave, live reload |
| `windows-1250-croatian.md` | 1.6 KB | yes | Windows-1250, Croatian. | source, preview, find, copy, autosave, live reload |
| `iso-8859-2-polish.md` | 1.7 KB | yes | ISO 8859-2 (Latin-2), Polish. | source, preview, find, copy, autosave, live reload |
| `windows-1251-russian.md` | 1.8 KB | yes | Windows-1251, Russian. | source, preview, find, copy, autosave, live reload |
| `koi8-r-russian.md` | 1.8 KB | yes | KOI8-R, Russian. | source, preview, find, copy, autosave, live reload |
| `windows-1253-greek.md` | 1.9 KB | yes | Windows-1253, Greek. | source, preview, find, copy, autosave, live reload |
| `windows-1254-turkish.md` | 1.6 KB | yes | Windows-1254, Turkish. | source, preview, find, copy, autosave, live reload |
| `windows-1255-hebrew.md` | 1.2 KB | yes | Windows-1255, Hebrew. | source, preview, find, copy, autosave, live reload |
| `windows-1256-arabic.md` | 1.4 KB | yes | Windows-1256, Arabic. | source, preview, find, copy, autosave, live reload |
| `windows-874-thai.md` | 1.4 KB | yes | Windows-874, Thai. | source, preview, find, copy, autosave, live reload |
| `mac-roman-french.md` | 1.8 KB | yes | Mac OS Roman, French, from an old Mac. | source, preview, find, copy, autosave, live reload |
| `shift-jis-japanese.md` | 1.5 KB | yes | Shift-JIS (Windows-31J), Japanese, with letters whose second byte is a backslash. | source, preview, find, copy, autosave, live reload |
| `euc-jp-japanese.md` | 1.4 KB | yes | EUC-JP, Japanese. | source, preview, find, copy, autosave, live reload |
| `iso-2022-jp-japanese.md` | 1.6 KB | yes | ISO-2022-JP, Japanese, as in old mail: 7-bit text with escape codes. | source, preview, find, copy, autosave, live reload |
| `gb18030-chinese.md` | 1.1 KB | yes | GB18030, Chinese, with four-byte characters. | source, preview, find, copy, autosave, live reload |
| `gbk-chinese.md` | 1.0 KB | yes | GBK, Chinese. | source, preview, find, copy, autosave, live reload |
| `big5-chinese.md` | 1.0 KB | yes | Big5, Chinese, with letters whose second byte is a backslash. | source, preview, find, copy, autosave, live reload |
| `euc-kr-korean.md` | 1.4 KB | yes | EUC-KR, Korean. | source, preview, find, copy, autosave, live reload |
| `utf-8-bom-japanese.md` | 105 B | yes | UTF-8 with a byte-order mark. A save must keep the mark. | source, preview, find, copy, autosave, live reload |
| `utf-16-be-bom.md` | 162 B | yes | UTF-16 BE with a byte-order mark. | source, preview, find, copy, autosave, live reload |
| `utf-16-le-bom.md` | 162 B | yes | UTF-16 LE with a byte-order mark and characters outside the basic plane. | source, preview, find, copy, autosave, live reload |
| `utf-32-le-bom.md` | 316 B | yes | UTF-32 LE with a byte-order mark, which starts like the one of UTF-16 LE. | source, preview, find, copy, autosave, live reload |
| `utf-32-be-bom.md` | 316 B | yes | UTF-32 BE with a byte-order mark. | source, preview, find, copy, autosave, live reload |
| `utf-8-bom-front-matter.md` | 48 B | yes | A byte-order mark in front of front matter, with CRLF, as Windows tools write it. | source, preview, find, copy, autosave, live reload |
| `utf-8-two-boms.md` | 39 B | yes | Two byte-order marks. The second one is part of the text. | source, preview, find, copy, autosave, live reload |
| `utf-16-le-crlf.md` | 182 B | yes | UTF-16 LE with CRLF, as Windows Notepad writes it. | source, preview, find, copy, autosave, live reload |
| `utf-16-le-no-bom.md` | 160 B | yes | UTF-16 LE without a mark: full of NUL bytes, so the app refuses it. | source, find, copy, autosave, live reload |
| `utf-16-be-no-bom.md` | 160 B | yes | UTF-16 BE without a mark: full of NUL bytes, so the app refuses it. | source, find, copy, autosave, live reload |
| `utf-16-lone-surrogate.md` | 72 B | yes | UTF-16 LE with half of a surrogate pair. | source, find, copy, autosave, live reload |
| `utf-16-odd-length.md` | 55 B | yes | UTF-16 LE with one byte too many at the end. | source, find, copy, autosave, live reload |
| `utf-8-cut-at-the-end.md` | 2.2 KB | yes | UTF-8 that stops in the middle of the last character. | source, preview, find, copy, autosave, live reload |
| `utf-8-one-latin-1-byte.md` | 2.2 KB | yes | Japanese UTF-8 with one Latin-1 letter in it. | source, preview, find, copy, autosave, live reload |
| `utf-8-then-windows-1252.md` | 3.7 KB | yes | Two files joined: the first half is UTF-8, the second half is Windows-1252. | source, preview, find, copy, autosave, live reload |
| `utf-8-damaged-with-private-use.md` | 80 B | yes | A damaged byte next to a valid character from the range that the app uses to mark damaged bytes. | source, find, copy, autosave, live reload |
| `cesu-8.md` | 58 B | yes | CESU-8, which old Java and MySQL write: an emoji as two encoded surrogates. | source, find, copy, autosave, live reload |
| `double-encoded.md` | 1.8 KB | yes | UTF-8 that a tool read as Latin-1 and saved as UTF-8 again. The app shows it as it is. | source, find, copy, autosave, live reload |
| `character-over-8-kb.md` | 19.1 KB | yes | A character that lies over the 8192nd byte, where the checks for encoding and binary data stop. | source, find, copy, autosave, live reload |
| `nul-after-8-kb.md` | 9.8 KB | yes | A NUL byte behind the first 8 KB, where the check for binary data does not look. | source, preview, find, copy, autosave, live reload |
| `binary-image.md` | 1.0 KB | yes | Binary data with the name of a Markdown file: the app refuses it. | source, find, copy, autosave, live reload |
| `binary-without-nul.md` | 2.0 KB | yes | Binary data without NUL bytes: the app refuses it because of the control characters. | source, find, copy, autosave, live reload |

### Line and size limits

Files at, just below and just above a limit in the code.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `one-character.md` | 1 B | yes | One letter, no newline. | all |
| `one-emoji.md` | 25 B | yes | One emoji of 25 bytes, no newline. | all |
| `one-newline.md` | 1 B | yes | One newline and nothing else. | source, preview, minimap, go to line, autosave, live reload |
| `only-newlines.md` | 1000 B | yes | 1000 newlines. | source, preview, minimap, go to line, autosave, live reload |
| `no-final-newline.md` | 51 B | yes | No newline at the end. | source, preview, go to line, autosave, live reload |
| `lf-only.md` | 102 B | yes | Every line ends in LF. | source, preview, go to line, copy, autosave, live reload |
| `crlf-only.md` | 121 B | yes | Every line ends in CRLF. | source, preview, outline, go to line, copy, autosave, live reload |
| `cr-only.md` | 102 B | yes | Every line ends in CR, as on an old Mac. | source, preview, outline, go to line, copy, autosave, live reload |
| `mixed-line-ends.md` | 39 B | yes | LF, CRLF, CR, LF CR and CR CR LF in one small file. | source, preview, go to line, copy, autosave, live reload |
| `line-end-changes-at-64k.md` | 205.1 KB | no | LF in the first 64 KB, where the app looks for the kind of line end, and CRLF in the larger rest. | source, go to line, autosave, live reload |
| `size-4mb.md` | 4.0 MB | no | Exactly 4 MB: the last size with a word count and with results in the project search. | source, preview, minimap, find, go to line, autosave, live reload, word count |
| `size-4mb-plus-1.md` | 4.0 MB | no | One byte over 4 MB: no word count. | source, preview, minimap, find, go to line, autosave, live reload, word count |
| `size-10mb.md` | 10.0 MB | no | Exactly 10 MB: the last size with a preview. | source, preview, minimap, find, go to line, autosave, live reload, word count |
| `size-10mb-plus-1.md` | 10.0 MB | no | One byte over 10 MB: source only. | source, preview, minimap, find, go to line, autosave, live reload, word count |
| `size-50mb.md` | 50.0 MB | no | Exactly 50 MB: the last size that the app loads and edits. | source, preview, minimap, find, go to line, autosave, live reload, word count |
| `size-50mb-plus-1.md` | 50.0 MB | no | One byte over 50 MB: read-only and mapped into memory. | source, preview, minimap, find, go to line, autosave, live reload, word count |
| `characters-100000.md` | 106.1 KB | yes | 100,000 characters: the last size that is parsed and coloured at once. | source, preview, split, find, copy, export, autosave |
| `characters-100001.md` | 106.1 KB | yes | 100,001 characters: parsed in the background, coloured part by part. | source, preview, split, find, copy, export, autosave |
| `characters-200001.md` | 212.3 KB | no | 200,001 characters: over the limit for a copy with styles. | source, preview, split, find, copy, export, autosave |
| `front-matter-64kb.md` | 64.0 KB | yes | Front matter of exactly 64 KB, the longest that the app reads. | source, preview, split, outline, find, copy, export, word count |
| `front-matter-over-64kb.md` | 64.0 KB | yes | Front matter of just over 64 KB: shown as text. | source, preview, split, outline, find, copy, export, word count |
| `paragraphs-16384.md` | 112.4 KB | yes | Paragraphs of 16,383, 16,384 and 16,385 characters: longer ones are cut for display. | source, preview, split, copy, export |
| `one-line-60mb.md` | 60.0 MB | no | One line of 60 MB without a newline. | source, minimap, find, go to line, autosave, live reload |
| `one-million-empty-lines.md` | 976.6 KB | no | One million empty lines. | source, preview, minimap, find, go to line, autosave, live reload |
| `one-million-paragraphs.md` | 2.9 MB | no | 1,000,001 paragraphs, one more than the app takes from the Rust parser. | source, preview, minimap, find, go to line, autosave, live reload |
| `lines-150000.md` | 1.6 MB | no | 150,000 numbered lines: the minimap changes its drawing here. | source, minimap, find, go to line |
| `lines-150001.md` | 1.6 MB | no | 150,001 numbered lines: the minimap changes its drawing here. | source, minimap, find, go to line |
| `table-64-columns.md` | 4.7 KB | yes | A table of 64 columns, the last that is drawn as a grid, and one of 65. | source, preview, split, copy, export |
| `table-20000-cells.md` | 332.0 KB | no | A table of 20,000 cells, the last that is drawn as a grid, and one with a row more. | source, preview, split, copy, export |
| `nesting-60.md` | 7.2 KB | yes | Quotes, lists, emphasis and HTML nested just below and above 60 levels. | source, preview, split, copy, export |
| `find-5001-matches.md` | 34.4 KB | yes | 5001 matches for `needle`: the app paints 5000. | source, preview, find |
| `brackets-32768.md` | 64.2 KB | yes | Two pairs of brackets: one inside the search distance of 32,768 characters, one outside. | source |
| `code-block-200001-bytes.md` | 195.3 KB | yes | A code block just over 200,000 bytes: too long for colours in the exported page. | source, preview, split, copy, export |
| `list-numbers.md` | 164 B | yes | Lists that start at 0 and at the largest number, and ten digits. | source, preview, split, copy, export |
| `many-links.md` | 1.9 MB | no | 50,000 links. | source, preview, split, minimap, find, copy, export |
| `many-references.md` | 1.8 MB | no | 20,000 definitions at the end, with 40,000 uses and 20,000 names without a definition. | source, preview, split, copy, export |
| `many-footnotes.md` | 376.5 KB | no | 10,000 footnotes. | source, preview, split, copy, export |
| `many-code-blocks.md` | 622.8 KB | no | 20,000 code blocks. | source, preview, split, minimap, outline, copy, export |
| `pathological.md` | 243.2 KB | no | 24 inputs that make a careless parser slow: thousands of open marks of each kind. | source, preview, split, copy, export |
| `mapped-russian.md` | 51.0 MB | no | 51 MB of Russian, mapped into memory, with a character over the 8192nd byte. | source, minimap, find, go to line, autosave, live reload |
| `mapped-crlf.md` | 51.0 MB | no | 51 MB with CRLF, mapped into memory. | source, minimap, find, go to line, copy, autosave, live reload |
| `mapped-cr.md` | 51.0 MB | no | 51 MB with CR alone, mapped into memory. | source, minimap, find, go to line, copy, autosave, live reload |
| `mapped-long-then-short.md` | 53.4 MB | no | 26,000 lines of 2,100 characters, then 64,000 short ones, mapped into memory: the real height is far from an estimate. | source, minimap, find, go to line, autosave, live reload |
| `mapped-50001-lines.md` | 51.1 MB | no | 50,001 numbered lines in 51 MB, mapped into memory: one line more than the app loads at once. | source, minimap, find, go to line, autosave, live reload |
| `mapped-latin-1.md` | 51.0 MB | no | 51 MB of Latin-1, mapped into memory. | source, minimap, find, go to line, copy, autosave, live reload |
| `mapped-utf-16.md` | 51.0 MB | no | 51 MB of UTF-16 LE, mapped into memory. | source, minimap, find, go to line, copy, autosave, live reload |
| `mapped-damaged.md` | 51.0 MB | no | 51 MB of UTF-8 with one damaged byte at the end, mapped into memory. | source, minimap, find, go to line, copy, autosave, live reload |

### Files as people write them

Invented documents of the kinds that people open each day.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `readme.md` | 2.1 KB | yes | A project README: centered logo in HTML, badges, contents in a details tag, code, tables, tasks, alert. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `changelog.md` | 10.9 KB | yes | A changelog with 30 versions, the same headings again and again, and reference links at the end. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `meeting-notes.md` | 785 B | yes | Notes typed in a hurry: hard breaks that are missing, mixed list marks, a table in a hurry, tasks. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `ai-chat.md` | 1.5 KB | yes | An export of a chat with an assistant: rules, code, nested fences, maths, tables, emoji. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `vault-page.md` | 924 B | yes | A page of a note vault: properties, wiki links, embeds, callout, queries, tags, tasks with dates. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `report-with-tables.md` | 5.9 KB | yes | A report with nine tables: right-aligned numbers, a table of 27 columns, long cells. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `book-chapters.md` | 111.2 KB | yes | Twelve chapters of prose: long paragraphs, one line each, curly quotes, dashes, few marks. | all |
| `recipe.md` | 420 B | yes | A short recipe: underlined title, fractions, units, a missing photo, a list with an empty line in it. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `api-reference.md` | 3.9 KB | yes | API documents: headings made of code, tables with bars in code, HTTP and JSON blocks, repeated headings. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `pasted-from-a-browser.md` | 711 B | yes | Text that a tool cut out of a web page: no-break spaces, empty links, a table without a head, wide list marks. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `terminal-log.md` | 34.5 KB | yes | A bug report with a long log in a code block, and log lines outside of one that look like Markdown. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |
| `translated-readme.md` | 841 B | yes | A README in Chinese with English words in it: bold next to CJK punctuation, code without spaces around it. | source, preview, split, outline, find, copy, export, autosave, live reload, word count |

### File names

Small files whose name or file attributes are the test.

| File | Size | In git | What it tests | Features |
|:--|--:|:-:|:--|:--|
| `name with spaces.md` | 123 B | yes | Spaces. | source, preview, export, autosave, live reload |
| `  two spaces at the start.md` | 136 B | yes | Spaces at the start. | source, preview, export, autosave, live reload |
| `emoji 🎉👩‍💻🇭🇷.md` | 122 B | yes | Emoji. | source, preview, export, autosave, live reload |
| `日本語の文書.md` | 125 B | yes | Japanese. | source, preview, export, autosave, live reload |
| `مستند.md` | 123 B | yes | Arabic. | source, preview, export, autosave, live reload |
| `מסמך.md` | 123 B | yes | Hebrew. | source, preview, export, autosave, live reload |
| `документ.md` | 124 B | yes | Russian. | source, preview, export, autosave, live reload |
| `เอกสาร.md` | 121 B | yes | Thai. | source, preview, export, autosave, live reload |
| `Čćžšđ ľščť ñ ß.md` | 141 B | yes | Latin letters with marks. | source, preview, export, autosave, live reload |
| `dots.in.the.name.v1.2.md` | 121 B | yes | Dots. | source, preview, export, autosave, live reload |
| `UPPER CASE.MD` | 136 B | yes | A capital extension. | source, preview, export, autosave, live reload |
| `percent%20sign.md` | 144 B | yes | A percent sign, not a space. | source, preview, export, autosave, live reload |
| `` hash#mark & more;$(x) `y`.md `` | 157 B | yes | Marks with a meaning in links and shells. | source, preview, export, autosave, live reload |
| `it's (a) [name] {here}.md` | 135 B | yes | Quote and brackets. | source, preview, export, autosave, live reload |
| `-starts-with-a-dash.md` | 136 B | yes | A dash at the start. | source, preview, export, autosave, live reload |
| `.hidden.md` | 130 B | yes | A hidden file. | source, preview, export, autosave, live reload |
| `notes.markdown` | 140 B | yes | The extension .markdown. | source, preview, export, autosave, live reload |
| `notes.mdown` | 137 B | yes | The extension .mdown. | source, preview, export, autosave, live reload |
| `notes.txt` | 127 B | yes | Plain text. | source, preview, export, autosave, live reload |
| `no extension` | 129 B | yes | No extension. | source, preview, export, autosave, live reload |
| `folder.md/inside a folder.md` | 151 B | yes | In a folder whose name ends in .md. | source, preview, export, autosave, live reload |
| `made/décomposé が 한글.md` | 149 B | no | A name with split marks (NFD). | source, preview, export, autosave, live reload |
| `made/long name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name name x.md` | 162 B | no | 254 characters, one less than a Mac allows. | source, preview, export, autosave, live reload |
| `made/長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長長.md` | 152 B | no | 84 Chinese characters, 255 bytes. | source, preview, export, autosave, live reload |
| `made/new\nline.md` | 141 B | no | A newline in the name. | source, preview, export, autosave, live reload |
| `made/back\slash.md` | 131 B | no | A backslash. | source, preview, export, autosave, live reload |
| `made/colon:slash.md` | 162 B | no | A colon, which the Finder shows as a slash. | source, preview, export, autosave, live reload |
| `made/quote"mark.md` | 134 B | no | A double quote. | source, preview, export, autosave, live reload |
| `made/read-only.md` | 129 B | no | Read-only (mode 444): an edit must not get lost without a word. | source, preview, export, autosave, live reload |
| `made/link.md` | 123 B | no | A symbolic link to `name with spaces.md`: a save must keep the link. | source, preview, export, autosave, live reload |

<!-- end of the table -->

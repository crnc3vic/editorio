"""Invented documents of the kinds that people open each day. No real person, product, address or path."""
from .core import ALL, READ, Rand, add

EDITING = READ + ["autosave", "live reload"]

add("real-life/readme.md", r"""<p align="center">
  <img src="../images/small.png" width="96" alt="Tidepool">
</p>

<h1 align="center">Tidepool</h1>

<p align="center">
  A small tool that turns a folder of notes into a calendar.
  <br>
  <a href="#installation"><strong>Install »</strong></a>
  ·
  <a href="https://example.com/issues">Report a bug</a>
</p>

[![Build](https://example.com/badge/build.svg)](https://example.com/build) [![License: MIT](https://example.com/badge/mit.svg)](#license) ![Version](https://example.com/badge/v2.svg)

---

<details>
<summary>Table of contents</summary>

- [Features](#features)
- [Installation](#installation)
  - [From source](#from-source)
- [Usage](#usage)
- [Configuration](#configuration)
- [FAQ](#faq)
- [License](#license)

</details>

## Features

- 📅 **Calendar view**: each note with a date becomes an entry
- 🔎 **Search** in all notes, with `tag:` and `before:` filters
- 🌍 Works with every script: 日本語, العربية, हिन्दी, Ελληνικά
- [x] Import
- [ ] Export to `.ics`

> [!IMPORTANT]
> Version 2 changes the format of the settings file. Read the [guide](#configuration) first.

## Installation

```bash
brew install tidepool   # macOS
apt install tidepool    # Debian, Ubuntu
```

### From source

1. Clone the repository
   ```bash
   git clone https://example.com/tidepool.git
   cd tidepool
   ```
2. Build it
   ```bash
   make && sudo make install
   ```
3. Check the version: `tidepool --version`

## Usage

```console
$ tidepool ~/Notes --month 2026-03
March 2026
Mo Tu We Th Fr Sa Su
                   1
 2  3  4  5  6  7  8
```

| Option | Default | Meaning |
|:--|:-:|:--|
| `--month` | this month | The month to show, as `YYYY-MM` |
| `--format` | `text` | `text`, `json` or `html` |
| `--first-day` | `mon` | First day of the week: `mon`\|`sun` |

## Configuration

`~/.tidepool.toml`:

```toml
[calendar]
first_day = "mon"
colours = { work = "#3b82f6", home = "#22c55e" }
```

## FAQ

**Does it change my notes?**
No. It only reads them.

**Why "Tidepool"?**
Because things collect there.[^1]

## License

MIT. See [LICENSE](LICENSE).

[^1]: And the name was free.
""", "A project README: centered logo in HTML, badges, contents in a details tag, code, tables, tasks, alert.", EDITING)

add("real-life/changelog.md", """# Changelog

All notable changes to this project are in this file. The format follows [Keep a Changelog](https://example.com/keep-a-changelog).

## [Unreleased]

### Added
- Nothing yet

""" + "\n".join(
    f"""## [{major}.{minor}.0] - 202{3 + (3 - major)}-{12 - minor:02d}-{(minor * 7) % 27 + 1:02d}

### Added
- Option `--filter-{minor}` for the calendar ([#{major * 100 + minor}](https://example.com/issues/{major * 100 + minor}))
- Support for **{['tags', 'colours', 'weeks', 'time zones', 'reminders'][minor % 5]}**

### Fixed
- A crash when a note is empty (#{major * 100 + minor + 1})
- Wrong day for notes written after midnight, thanks to `@example`

### Changed
- **Breaking:** `week_start` is now `first_day`
""" for major in (3, 2, 1) for minor in range(9, -1, -1)) + """
[Unreleased]: https://example.com/compare/v3.9.0...main
""" + "".join(f"[{a}.{b}.0]: https://example.com/releases/v{a}.{b}.0\n" for a in (3, 2, 1) for b in range(9, -1, -1)),
    "A changelog with 30 versions, the same headings again and again, and reference links at the end.", EDITING)

add("real-life/meeting-notes.md", """# Weekly meeting, 12 March

**Present:** Ana, Bo, Chen, Dara (late)
**Absent:** Eli
**Notes:** Bo

Agenda
------

1. Launch date
2. Budget
3. AOB

## 1. Launch date

* Chen: testers found 3 problems, 1 is serious
    * login does not work with a long password
    * -> Chen fixes it by Thursday
* new date: ~~18 March~~ **25 March**
* Ana asks if the date is final. "Yes, unless something breaks" (Dara)

## 2. Budget

|          | plan   | now    |
|----------|--------|--------|
| Printing | 1.200  | 1.350  |
| Travel   | 800    | 410    |
| **Sum**  | 2.000  | 1.760  |

we are 240 under plan!!

## Actions

- [ ] @Chen: fix login (Thu)
- [x] @Ana: book the room
- [ ] @Bo: send notes... to everybody
- [ ] @Dara: ask Eli about AOB??

next meeting: 19 March, 10:00–10:30, room 4
""", "Notes typed in a hurry: hard breaks that are missing, mixed list marks, a table in a hurry, tasks.", EDITING)

add("real-life/ai-chat.md", r"""# Chat: a function that reverses words

**You:**

How do I reverse the words of a sentence in Python, but keep the spaces?

---

**Assistant:**

Great question! Here's a short function that does it:

```python
import re


def reverse_words(text: str) -> str:
    # Keep runs of spaces by splitting on them with a group.
    parts = re.split(r"(\s+)", text)
    return "".join(reversed(parts))


print(reverse_words("one  two three"))  # three two  one
```

### How it works

1. **`re.split` with a group** keeps the separators:
   - `"one  two"` becomes `["one", "  ", "two"]`
2. **`reversed`** goes through the list from the end
3. **`"".join`** puts the parts together

| Step | Value |
|------|-------|
| Input | `"one  two"` |
| Split | `["one", "  ", "two"]` |
| Output | `"two  one"` |

> **Note:** The time is $O(n)$, where $n$ is the length of the text.

The formula for the number of parts with $w$ words is:

$$
p = 2w - 1
$$

Would you like a version that works with **CJK text** too? 🚀

---

**You:**

yes pls, and explain `\s`

---

**Assistant:**

Sure! 中文 and 日本語 have no spaces between words, so you need a word splitter:

````markdown
Here is a fence inside a fence:

```python
words = ["今日", "は", "良い", "天気"]
print("".join(reversed(words)))
```
````

- `\s` matches a space, a tab `\t`, a newline `\n` and other white space
- `\S` is everything else

✅ **Summary**

- [x] Reverse with spaces
- [x] CJK text
- [ ] Tests

Let me know if you want tests as well!
""", "An export of a chat with an assistant: rules, code, nested fences, maths, tables, emoji.", EDITING)

add("real-life/vault-page.md", """---
aliases: [Garden, Garten]
tags:
  - area/home
  - project
created: 2026-02-14
status: active
---

# 🌱 Garden plan

Up: [[Home]] | Next: [[Garden plan 2027]] | See also: [[Compost#How to start|compost]]

> [!abstract]+ Summary
> Three beds, no digging. Start in ==March==.

## Beds

| Bed | Plant | Sow | Note |
|---|---|---|---|
| A | [[Tomato]] | March, inside | needs sun ☀️ |
| B | [[Bean\\|Beans]] | May | next to corn |
| C | [[Garlic]] | October | |

```dataview
TABLE sown, harvest FROM #area/home WHERE status = "active"
```

## Log

- 2026-03-01 sowed tomatoes 🍅 ^sowing
    - 12 pots, [[Seed box|box 2]]
- 2026-03-09 first leaves
    - ![[seedling.png|200]]

See ![[Watering#Rules]] and #area/home/water. %% check in April %%

### Questions

- [ ] Is bed C too dark? 📅 2026-04-01
- [x] Buy soil ✅ 2026-02-20
- [-] Paint the fence

[[Untitled]]
[^frost]

[^frost]: Last frost here: middle of May.
""", "A page of a note vault: properties, wiki links, embeds, callout, queries, tags, tasks with dates.", EDITING)


def report():
    r = Rand("report")
    regions = ["North", "South", "East", "West", "Center", "Islands"]
    months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    parts = ["# Yearly report\n\n*All numbers are invented.*\n\n## Summary\n\nSales rose in **4 of 6** regions. The table shows units in thousands.\n"]
    for region in regions:
        rows = [(m, r.randint(100, 9999), r.randint(100, 9999)) for m in months]
        parts.append(f"## {region}\n\n| Month | Plan | Sales | Difference | Share |\n|:--|--:|--:|--:|:-:|\n"
                     + "".join(f"| {m} | {a:,} | {b:,} | {'**' if b < a else ''}{b - a:+,}{'**' if b < a else ''} | {b * 100 // a} % |\n" for m, a, b in rows)
                     + f"| **Sum** | {sum(x[1] for x in rows):,} | {sum(x[2] for x in rows):,} | | |\n\n"
                     f"{region} sold most in {max(rows, key=lambda x: x[2])[0]}. See [the summary](#summary).\n")
    wide = [f"W{i:02d}" for i in range(1, 27)]
    parts.append("## Weeks\n\n| Region | " + " | ".join(wide) + " |\n|:--|" + "--:|" * 26 + "\n"
                 + "".join(f"| {g} | " + " | ".join(str(r.randint(1, 99)) for _ in wide) + " |\n" for g in regions))
    parts.append("## Comments\n\n| Region | Comment |\n|---|---|\n"
                 + "".join(f"| {g} | The team in {g} opened {r.randint(2, 9)} shops, closed {r.randint(0, 3)} and wants more people for the summer, when most orders come in. |\n" for g in regions))
    return "\n".join(parts)


add("real-life/report-with-tables.md", report, "A report with nine tables: right-aligned numbers, a table of 27 columns, long cells.", EDITING)

PEOPLE = ["Mira", "the keeper", "old Tomas", "the captain", "her brother", "the girl from the ferry"]
PLACES = ["the lighthouse", "the harbour", "the empty market", "the long stairs", "the kitchen", "the far side of the island"]
SENTENCES = [
    "{A} walked to {p} before the sun was up, and nobody asked why.", "The wind came from the west that morning, as it had for nine days.",
    "“You could have written,” said {b}.", "“I did write,” said {a}. “I never sent it.”", "There was a light in the window of {p}, though the house had been empty since spring.",
    "{A} counted the boats: seven, where there should have been eight.", "It is easy to be brave on land.",
    "On the table lay a map, a knife and half an orange.", "{A} did not look up when {b} came in from {p}.",
    "What the sea takes, people said, it gives back in another shape—and mostly to somebody else.", "Then the bell rang; once, twice, and then not again.",
    "“How far is it to {p}?” “Far enough,” said {b}, and closed the door.", "In the evening the fog lifted, and {p} stood there as if it had never been gone.",
    "{A} had learned to read the water the way others read a face.", "Nobody spoke of the winter when the lamp had gone out.",
    "The letter was four lines long. *Come before the storm,* it said. *Bring nothing.*", "{A} laughed, for the first time in weeks, and it hurt a little.",
    "Rain fell on the roof of {p} like a thousand small feet.", "“And if it does not come back?” asked {a}.",
    "Between the two of them lay the whole summer, and neither of them wished to be the first to name it.",
]


def chapter():
    r = Rand("chapter")
    parts = ["# The Ninth Boat\n\n*An invented story, made by a program for this test.*\n"]
    for number in range(1, 13):
        parts.append(f"## Chapter {number}\n")
        for i in range(24):
            sentences = []
            for _ in range(r.randint(2, 9)):
                a, b = r.sample(PEOPLE, 2)
                sentences.append(r.choice(SENTENCES).format(A=a[0].upper() + a[1:], a=a, b=b, p=r.choice(PLACES)))
            parts.append(" ".join(sentences) + "\n")
            if i % 8 == 7 and i < 23:
                parts.append("* * *\n")
    parts.append("**The end**\n")
    return "\n".join(parts)


add("real-life/book-chapters.md", chapter, "Twelve chapters of prose: long paragraphs, one line each, curly quotes, dashes, few marks.", ALL)

add("real-life/recipe.md", """Grandma's Pancakes
==================

Serves 4 · 25 min · easy

![pancakes](missing-photo.jpg)

**You need**

* 250 g flour
* ½ l milk (3,5 %)
* 3 eggs
* a pinch of salt
* butter, for the pan

**How to**

1. Mix flour, milk and salt.
2. Beat the eggs in, one by one.
   *Do not stir too long!*
3. Wait 10 minutes...

4. Fry at 180 °C / 350 °F until golden.

Tip: 1/2 of the milk can be water -- they get crispier.
""", "A short recipe: underlined title, fractions, units, a missing photo, a list with an empty line in it.", EDITING)

add("real-life/api-reference.md", "# Orders API\n\nBase address: `https://api.example.com/v1`\n\n" + "\n".join(f"""## `{method} /{path}`

{what}

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \\| `done` | | Only items with this status |

```http
{method} /v1/{path} HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{{ "sku": "A-1", "count": 2 }}]
}}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---
""" for method, path, what in [("GET", "orders", "Lists the orders."), ("POST", "orders", "Makes an order."), ("GET", "orders/{id}", "Gets one order."),
                                ("PATCH", "orders/{id}", "Changes an order."), ("DELETE", "orders/{id}", "Cancels an order."),
                                ("GET", "customers", "Lists the customers."), ("POST", "refunds", "Pays an order back.")]),
    "API documents: headings made of code, tables with bars in code, HTTP and JSON blocks, repeated headings.", EDITING)

add("real-life/pasted-from-a-browser.md", """Skip to content

Home\xa0›\xa0Guides\xa0›\xa0**How to water plants**

# How to water plants\xa0

By Example Author\xa0|\xa0Updated:\xa0**Jan 5, 2026**\xa0|\xa04\xa0min read

**Water early.**\xa0Plants drink best in the morning.\u200b\xa0 \xa0\xa0

[](https://example.com/share)[](https://example.com/print)

-   \xa0Water the soil, not the leaves
-   \xa0Use 1–2 l per plant
-   \xa0Don’t water at noon…

[![](https://example.com/ad.png)](https://example.com/ad?utm_source=a&utm_medium=b&utm_campaign=c "Ad")

|     |     |
| --- | --- |
| **Plant** | **Water** |
| Tomato | 2\xa0l |
| Cactus | —   |

1.  First
    
2.  Second
    

* * *

Copyright ©\xa02026 · [Privacy](https://example.com/privacy) · [Terms](https://example.com/terms)
""", "Text that a tool cut out of a web page: no-break spaces, empty links, a table without a head, wide list marks.", EDITING)

add("real-life/terminal-log.md", lambda: "# Build log\n\nit fails since this morning, see below:\n\n```\n" + "".join(
    f"[{i // 60:02d}:{i % 60:02d}] {'WARN ' if i % 17 == 0 else 'INFO '} step {i}/400 compile module_{i % 37}.c -o build/module_{i % 37}.o {'#' * (i % 40)}\n"
    for i in range(400)) + "error: linker failed with exit code 1 (use -v to see <details>)\n```\n\n2026-01-31 10:00:01 *not in a block* __init__.py # comment\n"
    "2026-01-31 10:00:02 ~/work/_build_/a_b_c.txt <stdin>:1:2\n\nany ideas??\n",
    "A bug report with a long log in a code block, and log lines outside of one that look like Markdown.", EDITING)

add("real-life/translated-readme.md", """# 笔记日历 · Tidepool

[English](readme.md) | **简体中文** | [日本語](readme.ja.md) | [한국어](readme.ko.md) | [العربية](readme.ar.md)

> 一个把笔记文件夹变成日历的小工具。

## 安装

```bash
brew install tidepool   # 需要 macOS 14 或更高版本
```

## 使用方法

1. 打开终端，运行`tidepool ~/笔记`。
2. 在**“设置”**中选择语言（默认为中文）。
3. 完成！🎉

| 选项 | 默认值 | 说明 |
|:--|:-:|:--|
| `--month` | 本月 | 要显示的月份，例如：`2026-03` |
| `--format` | `text` | 输出格式：`text`、`json`、`html` |

**注意：**第二版更改了设置文件的格式。请先阅读[配置](#配置)一节。

## 配置

配置文件位于`~/.tidepool.toml`，使用UTF-8编码。

## 许可证

MIT许可证。详见[LICENSE](LICENSE)。
""", "A README in Chinese with English words in it: bold next to CJK punctuation, code without spaces around it.", EDITING)

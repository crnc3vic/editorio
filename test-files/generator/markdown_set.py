"""One part of the Markdown syntax per file."""
from .core import BLOCKS, READ, add

LISTS = BLOCKS + ["word count"]

add("markdown/commonmark.md", r"""# CommonMark in one file

A paragraph has one or more lines
that belong together. A line with two spaces at the end  
breaks here, and a backslash\
breaks too.

Second heading form
===================

Third
---

## Closed heading ##

#Not a heading (no space)

####### Not a heading (seven marks)

*emphasis* _emphasis_ **strong** __strong__ ***both*** `code` ``code with ` inside``

[inline](https://example.com "title") · [reference][ref] · [collapsed][] · [shortcut] · <https://example.com> · <mail@example.com>

![image](../images/small.png "A small image") ![by reference][picture]

> A quote
>
> > inside a quote
>
> - with a list
>
>       and code in it

* star
+ plus
- minus

1. one
2. two
   continued

   Second paragraph of two.

       code in two

3) a new list with another mark

    indented code
    	with a tab

```
fenced code
```

~~~ info string
tilde fence
~~~

***
---
___
 * * *

<div align="center">
  <b>HTML block</b>
</div>

Inline <kbd>⌘</kbd> <!-- comment --> HTML, entities &amp; &copy; &#8364; &#x1F600; &unknown;

\*not emphasis\* \# \[ \] \` \\ \_ \{ \} \! \. \- \+ \( \) \< \> \| \~ \" \'

[ref]: https://example.com/reference 'Reference title'
[collapsed]: <https://example.com/with spaces>
[shortcut]: https://example.com
  (Title on the next line)
[picture]: ../images/one-pixel.png
""", "Every part of CommonMark once.", READ)

add("markdown/gfm.md", r"""# GitHub Flavored Markdown

| Left | Center | Right | None |
|:-----|:------:|------:|------|
| a | b | 1 | ~~old~~ |
| `a \| b` | **bold** | 22 | [link](https://example.com) |
| short |

Strike: ~~two marks~~ and ~one mark~ and ~~~three marks~~~.

- [ ] open
- [x] done
- [X] capital
- [] not a task
- [ ]not a task

Bare links: www.example.com, https://example.com/a_(b), http://example.com?q=1&r=2, mail@example.com, ftp://example.com/file.

> [!NOTE]
> An alert.

A footnote.[^1]

[^1]: The note.

GitHub only: @example, example/repository#12, 0123456789abcdef0123456789abcdef01234567, :tada:, `#ff8800`.

<title>filtered</title> <textarea>filtered</textarea> <xmp>filtered</xmp>
""", "Every GitHub addition once: tables, strike, tasks, bare links, alerts, footnotes, filtered tags.", READ)

add("markdown/headings.md", """# One

## Two

### Three

#### Four

##### Five

###### Six

####### Seven is text

Setext one
==

Setext two
--

Two lines of text
under one line
===

##

# #

#	Tab after the mark

   ### Three spaces before

    #### Four spaces: code

## Closing marks ######

## Not closing #x

## Escaped closing \\#

## With `code`, **bold**, *em*, [link](https://example.com) and ![image](../images/one-pixel.png)

## With attributes {#own-id .class key=value}

- # In a list

> ## In a quote

<h2>As HTML</h2>

## Same

### Same

## Same

###### Jump from 2 to 6

# Back to 1

Paragraph
***
Not a heading: a rule ends the paragraph

- item
---
after a rule

```bash
# not a heading
## not a heading
```

## A very long heading """ + "that goes on and on " * 25 + "\n\n##No space\n\n## Last heading without text below", "All heading forms, also empty, "
    "closed, indented, repeated, in lists and quotes, and `#` in code.", READ + ["minimap", "go to line"])

add("markdown/emphasis.md", r"""# Emphasis

*a* _a_ **a** __a__ ***a*** ___a___ **_a_** _**a**_ *__a__*

**bold *both* bold** *em **both** em* ***both** em* ***both* bold**

in*tra*word, in_tra_word, in**tra**word, in__tra__word, snake_case_name, 2*3*4, a * b * c

* not em * ** not bold ** *not em*text* **a**b**c**

**"quote"**text **(a)**b *(a)*b *"a"*b

*a `*` b* **a [b*](https://example.com) c** `**code**`

*over
two lines* **over
two lines**

*stops

at the paragraph* 

\*escaped\* *\*inside\** **\*\***

****four**** *****five***** ****** * ** *** _ __ ___

*(**nested**)* **a*b*c** *a**b**c* **a *b **c** d* e**

~~strike **bold *all*** end~~ ~~*a*~~ a~~b~~c

<b>html **and** markdown</b>

[*em in link*](https://example.com) *[link in em](https://example.com)*

**。中文**文字 **中文。**文字 *日本語*の **「引用」**の後
""", "Nested, crossed, open and escaped emphasis, inside words, and next to CJK punctuation.", READ)

add("markdown/paragraphs-and-breaks.md", "# Paragraphs\n\nSoft\nbreak.\n\nTwo spaces  \nbreak. Many spaces       \nbreak. One space \nno break.\n\n"
    "Backslash\\\nbreak. HTML<br>break<br/>and<br />again.\n\nTab at the end\t\nno break.\n\n   Three spaces before.\n\n"
    "Paragraph\n    four spaces: still the same paragraph\n\n> Quote line one\nlazy line without a mark\n> back in the quote\n\n"
    "> - list in a quote\nlazy line in the list\n\n- item\nlazy line\n\n1. > quote in a list\nlazy line\n\n> quote\n---\n\n> ```\ncode does not go on lazily\n```\n\n"
    "Break at the end of a paragraph  \n\n### Break at the end of a heading  \n\nBackslash at the end\\\n\n\n\n\n\nFive empty lines above.\n   \n\t\nLines with only spaces above.",
    "Soft and hard breaks, lazy continuation, empty lines and lines of spaces. No newline at the end.", LISTS)

add("markdown/lists.md", r"""# Lists

- a
- b

- loose
- list

* star
* list

+ plus

1. one
1. one again
1. and again

0. starts at zero
1. one

7. starts at seven
9. jumps
8. goes back

003. leading zeros

123456789. nine digits

1234567890. ten digits: not a list

-1. not a list

1) bracket
2) bracket

- a
 - b with one space
  - c with two
   - d with three
    - e with four

- item

  paragraph

      code

  > quote

  | a | b |
  |---|---|
  | 1 | 2 |

- - - three lists in one line
- 1. mixed
  - 2. mixed

1. ordered
   - bullet
     1. ordered
        - [ ] task
          1. deep

-
- empty item above
-   
- item with spaces above

-	tab after the mark

- a
<!-- a comment parts two lists -->
- b

The number 14. starts no list here, and
14. at the start of a line inside a paragraph does not either.
1. But one does.

- item
continues without indent

10. ten
11. eleven
    - four spaces under a two-digit number
100. hundred

- ```text
  code in a list
  ```
- # heading in a list
- ---
""", "Bullets, numbers that start anywhere, loose and tight, mixed nesting, empty items, blocks in items.", LISTS + ["outline"])

add("markdown/task-lists.md", """# Tasks

- [ ] open
- [x] done
- [X] done with a capital
- [ ] with **bold**, `code` and [link](https://example.com)
  - [x] nested
    - [ ] deeper
- plain item between

1. [ ] ordered
2. [x] ordered

* [ ] star
+ [x] plus

- [ ]
- [ ] 
- [x]no space
- [  ] two spaces
- [-] cancelled
- [/] half done
- [>] moved
- [?] question
- \\[ ] escaped
- [ ] [ ] twice

> - [ ] in a quote
> - [x] in a quote

[ ] not in a list

- [ ] task

  with a second paragraph

- [ ] 任务
- [x] مهمة
- [ ] משימה
- [x] 🎉

| [ ] | [x] |
|---|---|
| - [ ] | no task |

```md
- [ ] code
```
""", "Task lists in every form, also nested, in quotes, in other scripts, and forms that are no task.", LISTS + ["autosave"])

add("markdown/links.md", r"""# Links

[inline](https://example.com) [title](https://example.com "double") [title](https://example.com 'single') [title](https://example.com (round))

[spaces](<https://example.com/a b c>) [spaces](https://example.com/a%20b) [broken](https://example.com/a b)

[brackets](https://example.com/a_(b)_(c)) [escaped](https://example.com/\(a\)) [empty]() []() [](https://example.com)

[nested [brackets]](https://example.com) [escaped \] bracket](https://example.com) [a [b](https://example.com/b) c](https://example.com/a)

[relative](commonmark.md) [up](../01-mixed-2MB.md) [folder](../unicode/) [anchor](#links) [file and anchor](headings.md#two) [missing](no-such-file.md)

[mail](mailto:mail@example.com?subject=Hi%20there) [phone](tel:+15550100) [app](obsidian://open?vault=Notes) [script](javascript:alert(1)) [data](data:text/html,<b>x</b>)

[Ünïcödé](https://example.com/Überblick) [日本語](https://例え.テスト/パス?質問=答え#節) [עברית](https://example.com/עברית) [😀](https://example.com/😀)

[two
lines](https://example.com) [line in address](https://example.com/
a)

![alt](../images/small.png) [![image link](../images/small.png)](https://example.com)

## Automatic

<https://example.com> <http://example.com/?a=1&b=2> <mail@example.com> <not a link> <made-up:link> < https://example.com >

https://example.com. https://example.com, (https://example.com) https://example.com/a_(b) https://example.com/?q=a&amp;b "https://example.com" https://example.com/ä/ü

www.example.com WWW.EXAMPLE.COM example.com mail@example.com ftp://example.com/a file:///tmp/a

https://example.com/a*b*c https://example.com/a_b_c **https://example.com** `https://example.com`

https://example.com/""" + "very-long-address/" * 60 + r"""

中文https://example.com中文，https://example.com。
""", "Inline links with every kind of title and address, relative, anchor, mail and script links, automatic links.",
    READ)

add("markdown/reference-links.md", """# Reference links

[full][one] [collapsed][] [shortcut] [CASE][OnE] [spaces][  two   words ] [missing][no-definition] [also missing]

[number][1] [first wins][double] [emoji][😀] [Unicode][ÄÖÜ] [folded][straße] [**bold** text][one] ![image][picture]

[text] [one] and [text]
[one] are two links or none

[inside a quote][quoted] [inside a list][listed] [after use][late]

[one]: https://example.com/one
[collapsed]: https://example.com/collapsed "Title"
[SHORTCUT]: https://example.com/shortcut 'Title'
[two words]: <https://example.com/two words> (Title)
[1]: https://example.com/1
[double]: https://example.com/first
[double]: https://example.com/second
[😀]: https://example.com/emoji
[äöü]: https://example.com/umlaut
[STRASSE]: https://example.com/fold
[picture]: ../images/small.png "Image"
[never used]: https://example.com/never
[no address]:
[title only]: "Title"
[bad title]: https://example.com "Title" more
[multi line]:
    https://example.com/lines
    "Title over
    two lines"
   [three spaces]: https://example.com/three
    [four spaces]: https://example.com/four

> [quoted]: https://example.com/quoted

- [listed]: https://example.com/listed

[bad title] [title only] [multi line] [three spaces] [four spaces] [no address]

Paragraph
[in paragraph]: https://example.com/not-a-definition

[in paragraph]

[late]: https://example.com/late
[^note]: Not a link: a footnote without a use.
[]: https://example.com/empty
[bracket \\] name]: https://example.com/bracket
[bracket \\] name]
""", "Full, short, missing, double, unused and broken definitions, in quotes and lists, case folding.", READ)

add("markdown/footnotes.md", """# Footnotes

First[^1], second[^second], first again[^1], missing[^none], two at once[^1][^second], inline^[an inline note], 中文[^注].

## Heading with a note[^head]

| Table[^1] | b |
|---|---|
| cell[^cell] | 2 |

- item[^list]

[^1]: Short.
[^second]: Long note
    with a second line.

    And a second paragraph with **bold**, `code` and a [link](https://example.com).

    - a list
    - in the note

    ```js
    const code = "in the note";
    ```
[^head]: Note of a heading.
[^cell]: Note of a cell.
[^list]: Note of a list, with a note inside[^inner].
[^inner]: The inner note.
[^注]: 中文脚注。
[^unused]: Nobody points here.
[^1]: A second definition with the same name.
[^self]: A note that points to itself[^self].

The text goes on after the notes, and must be there. Escaped: \\[^1] and `[^1]`.
""", "Footnotes with many lines, blocks, repeats, no definition, no use, in headings, tables and other notes.", READ)

add("markdown/alerts.md", """# Alerts

""" + "\n".join(f"> [!{n}]\n> Text of {n} with **bold** and `code`.\n" for n in ("NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION")) + """
> [!note]
> Small letters.

> [!NOTE] Own title
> Text under an own title.

> [!info]- Closed in Obsidian
> Text of a closed alert.

> [!danger]+ Open in Obsidian
> Text.

> [!TIP]
>
> - a list
> - in an alert
>
> ```bash
> echo alert
> ```
>
> > [!WARNING]
> > An alert in an alert.

> [!UNKNOWN]
> Not a known name: a quote.

> [!NOTE]

> Text first
> [!NOTE]

> \\[!NOTE]
> Escaped.

>[!TIP]
>No spaces.

- > [!NOTE]
  > In a list.

> [!NOTE]
> 日本語の注意。

> [!WARNING]
> تحذير بالعربية.

:::note
A container in another dialect.
:::

!!! warning "Python-Markdown"
    Another dialect.
""", "GitHub and Obsidian alerts, with own titles, nested, empty, in lists, and unknown names.", READ)

add("markdown/maths.md", r"""# Maths

Inline $E = mc^2$, $`a_b`$, \(x^2\), $a_1*b_1*c_1$ and $\sum_{i=1}^{n} x_i$. Prices are no maths: $5 and $10, US$ 20.

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

$$ a \\ b $$

\[
\begin{pmatrix} a & b \\ c & d \end{pmatrix}
\]

```math
\frac{\partial u}{\partial t} = \alpha \nabla^2 u
```

| Formula | Name |
|:-:|:--|
| $a^2 + b^2 = c^2$ | Pythagoras |
| $|x|$ | a bar in a cell |

- $\alpha, \beta, \gamma$
- $$x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$$

$never closed

$$
never closed

## Next $\pi$ heading

$\text{中文 العربية}$ and $\unicode{x263a}$, escaped \$5\$.
""", "Maths in every notation, with prices, tables, open marks and escapes. The text must stay complete when it is not drawn.", READ)

add("markdown/mermaid.md", """# Diagrams

```mermaid
flowchart TD
    A[Start] --> B{Is it text?}
    B -->|Yes| C[Open it]
    B -->|No| D[Say why]
    C --> E((End))
```

```mermaid
sequenceDiagram
    participant U as User
    participant E as Editor
    U->>E: Open file
    E-->>U: Show text
```

```mermaid
gantt
    title Plan
    dateFormat YYYY-MM-DD
    section Work
    Write :a1, 2026-01-01, 7d
    Test  :after a1, 3d
```

```mermaid
pie title Files
    "Small" : 70
    "Large" : 30
```

```mermaid
this is not a diagram -->
```

```mermaid
```

```plantuml
@startuml
A -> B: hello
@enduml
```

```dot
digraph { a -> b }
```

~~~mermaid
graph LR; 開始 --> 終了
~~~
""", "Mermaid diagrams of five kinds, a broken one, an empty one, and other diagram languages.", READ)

LONG = "a long cell that must wrap inside its column " * 8
add("markdown/tables.md", f"""# Tables

| 中文 | 日本語 | 한국어 |
|:--|:-:|--:|
| 编辑器 | エディター | 편집기 |
| 一二三四五六七八九十 | ｶﾀｶﾅ | 가나다 |

| עברית | العربية | English |
|--:|--:|:--|
| שלום | سلام | peace |
| 123 | ١٢٣ | 123 |

| Emoji | Name | Flag |
|:-:|---|:-:|
| 👨‍👩‍👧‍👦 | family | 🇭🇷 |
| 1️⃣ | one | 🏴󠁧󠁢󠁥󠁮󠁧󠁿 |

| Long | Short |
|---|---|
| {LONG}| x |
| https://example.com/{'path/' * 40} | y |

|a|b|
|-|-|
|no|spaces|

a | b
--|--
no | outer bars

| `a | b` | \\| | ``\\|`` |
|---|---|---|
| **a \\| b** | [l](https://example.com "t \\| t") | <b>x</b> |

| Head only | b |
|---|---|

| a | b | c |
|---|---|---|
| 1 |
| 1 | 2 | 3 | 4 | 5 |
| | | |
|  | empty first | |

| one column |
|---|
| x |

| not | a table |
| x | y |

| wrong | count |
|---|
| x | y |

Text directly above
| a | b |
|---|---|
| 1 | 2 |
Text directly below becomes a row

> | in | quote |
> |---|---|
> | 1 | 2 |

- | in | list |
  |---|---|
  | 1 | 2 |

| Line<br>break | ![image](../images/small.png) |
|:--|--:|
| - no list | > no quote |
| # no heading | ```no fence``` |

    | code | not a table |
    |---|---|

| a | b |
| :-- | :-: |
| last row without a newline | end |""", "Tables with CJK, right-to-left and emoji cells, long cells, bars in code, ragged rows, tables in quotes and lists.",
    READ)

SNIPPETS = [
    ("swift", 'import AppKit\n\n/// A document.\n@MainActor final class Doc: NSDocument {\n    let name = "a \\(1 + 2) b"\n    var x: Int? { nil } // comment\n}\n'),
    ("rust", 'fn main() -> Result<(), Box<dyn Error>> {\n    let s = r#"raw "text""#;\n    println!("{s:?} {}", \'a\'); // comment\n    Ok(())\n}\n'),
    ("python", 'class A:\n    """Doc."""\n    def f(self, x: int = 0x1F) -> str:\n        return f"{x!r} {self}"  # comment\n'),
    ("javascript", "const f = async (a) => `${await a}`; // comment\n/* block */ let re = /a[/]b/g;\n"),
    ("typescript", "interface A<T> { x?: T; readonly y: string[] }\ntype B = keyof A<number>;\n"),
    ("jsx", "const A = () => <div className=\"a\">{x && <B/>}</div>;\n"),
    ("json", '{"a": [1, -2.5e3, true, null], "b": {"c": "\\u00e9"}}\n'),
    ("yaml", "a: 1\nb:\n  - x\n  - 'y'\nc: |\n  text\n# comment\n"),
    ("toml", '[a]\nb = "c"\nd = 2026-01-01T00:00:00Z\n'),
    ("html", '<!doctype html>\n<p class="a">text &amp; <!-- comment --></p>\n<script>let a = 1</script>\n'),
    ("css", ".a > b:hover { color: #ff8800; margin: 0 1.5em } /* comment */\n"),
    ("sql", "SELECT a, COUNT(*) FROM b WHERE c = 'd''e' -- comment\nGROUP BY a;\n"),
    ("bash", '#!/bin/bash\nfor f in *.md; do echo "$f" "${f%.md}"; done # comment\ncat <<EOF\n# text\nEOF\n'),
    ("c", '#include <stdio.h>\nint main(void) { printf("%d\\n", 0x1F); return 0; } /* comment */\n'),
    ("cpp", "template <typename T> auto f(T&& t) -> decltype(t) { return R\"(raw)\", t; }\n"),
    ("csharp", 'var s = $"a {b}"; // comment\nrecord R(int A);\n'),
    ("java", "public class A { @Override public String toString() { return \"a\"; } }\n"),
    ("kotlin", 'fun main() = println("a ${1 + 2}") // comment\n'),
    ("go", "package main\n\nfunc main() { ch := make(chan int); go func() { ch <- 1 }(); <-ch }\n"),
    ("ruby", 'def a(b:) = puts "#{b}" # comment\n%w[a b].each(&:upcase)\n'),
    ("php", "<?php echo \"a $b {$c['d']}\"; // comment\n"),
    ("perl", "my %h = (a => 1); $h{a} =~ s/a/b/g; # comment\n"),
    ("lua", "local t = { a = 1 } -- comment\nprint(#t, [[long]])\n"),
    ("haskell", "main :: IO ()\nmain = mapM_ print [x | x <- [1..3]] -- comment\n"),
    ("scala", "case class A(b: Int) // comment\n"), ("r", "x <- c(1, 2) # comment\n"),
    ("dockerfile", "FROM alpine\nRUN echo a && \\\n    echo b\n"), ("makefile", "all: a\n\t@echo $@ # comment\n"),
    ("diff", "--- a\n+++ b\n@@ -1 +1 @@\n-old\n+new\n"), ("latex", "\\begin{a} $x^2$ % comment\n\\end{a}\n"),
    ("powershell", 'Get-ChildItem | Where-Object { $_.Name -like "*.md" } # comment\n'),
    ("asm", "mov x0, #1 ; comment\n"), ("ini", "[a]\nb=c ; comment\n"), ("xml", '<?xml version="1.0"?><a b="c"/>\n'),
    ("regex", "^(?<a>[^\\s]+)$\n"), ("markdown", "# heading\n- [ ] task\n"), ("text", "plain\n"), ("no-such-language", "unknown\n"),
    ("Python title=\"a.py\" {1,3-4}", "print('info string with more words')\n"), ("{.python .number}", "print('attributes')\n"),
    ("C++", "int a;\n"), ("日本語", "言語名\n"), ("", "no language\n"),
]
add("markdown/code-fences.md", "# Code\n\n" + "\n".join(f"## {lang or 'No language'}\n\n```{lang}\n{code}```\n" for lang, code in SNIPPETS) + r"""
## Forms

````markdown
```js
three inside four
```
````

~~~js
tildes
~~~

~~~ js ```
backticks after tildes
~~~

  ```text
  indented by two
 kept
  ```

- ```text
  in a list
  ```

> ```text
> in a quote
> ```

```text

empty lines above and below

```

```
```

`inline` `` ` `` ``` `` ``` ` a ` `a
b` `never closed

    indented code

    after an empty line
	with a tab

```text
	tab	tab
trailing spaces   
```   

```text
a very long line """ + "0123456789 " * 60 + """
```

```swift
let name = "变量 متغير משתנה 😀" // комментарий
```

```never closed
the last fence has no end
""", f"Fences in {len(SNIPPETS)} languages, nested, indented, empty, in lists and quotes, with info strings, and one that never closes.",
    READ + ["minimap"])

add("markdown/tabs-and-spaces.md", "# Tabs\n\n\tcode after a tab\n\n  \tcode after two spaces and a tab\n\n-\titem\n\n\tparagraph in the item\n\n\t\tcode in the item\n\n"
    "- a\n\t- b after one tab\n\t\t- c after two tabs\n    \t- d after four spaces and a tab\n\n1.\tnumber\n\t1.\tnested number\n\n>\tquote with a tab\n>\n>\t\tcode in the quote\n\n"
    "#\tHeading with a tab\n\n|\ta\t|\tb\t|\n|\t---\t|\t---\t|\n|\t1\t|\t2\t|\n\nText\twith\ttabs\tinside.\n\n```text\n\tkept\ttab\n    kept spaces\n```\n\n"
    "`a\tb`\n\n*\t*\t*\n\n- item\n\n   \t\tcode in an item?\n\n```makefile\nall:\n\techo tab\n```\n",
    "Tabs where the syntax expects spaces: code, lists, quotes, headings, tables, rules.", LISTS)

add("markdown/html.md", r"""# HTML

<p align="center">
  <img src="../images/small.png" width="64" alt="logo"><br>
  <b>Centered</b> <i>text</i> <a href="https://example.com">link</a>
</p>

<details>
<summary>Closed <b>part</b></summary>

Markdown **inside** HTML.

- list

```js
code()
```

</details>

<details open><summary>Open</summary>Text</details>

<table>
  <thead><tr><th>A</th><th colspan="2">B</th></tr></thead>
  <tr><td rowspan="2">1</td><td>2</td><td>3</td></tr>
  <tr><td>4</td><td>5</td></tr>
</table>

Inline: <kbd>⌘</kbd>+<kbd>S</kbd> H<sub>2</sub>O x<sup>2</sup> <mark>mark</mark> <u>under</u> <s>strike</s> <del>del</del> <ins>ins</ins> <small>small</small> <abbr title="HyperText">HTML</abbr> <span style="color:red">red</span> <font color="blue">blue</font> <q>quote</q> <cite>cite</cite> <code>code **no bold**</code> <var>x</var> <samp>out</samp>

<ul><li>one<ul><li>two</li></ul></li></ul>
<ol start="5" type="a"><li>five</li></ol>
<dl><dt>Term</dt><dd>Definition</dd></dl>
<blockquote>quote</blockquote>
<pre>  kept
    spaces &lt;b&gt;</pre>
<hr>
<h3 id="own">HTML heading</h3>

<!-- comment --> visible <!-- comment
over lines --> visible

<!-- a comment

with an empty line -->

<script>document.write("must not run or show")</script>
<style>.must-not-show { color: red }</style>
<iframe src="https://example.com"></iframe>
<video src="missing.mp4" controls></video> <audio src="missing.mp3"></audio>
<svg width="20" height="20"><circle cx="10" cy="10" r="8"/></svg>
<picture><source media="(prefers-color-scheme: dark)" srcset="../images/wide.png"><img src="../images/photo.png" alt="picture"></picture>
<input type="checkbox" checked> <button onclick="alert(1)">button</button> <select><option>one</option></select>

<b>never closed

<unknown-tag attr='a "b"' c=d e>custom</unknown-tag> <a b='never closed

1 < 2 > 0, a<b, x</b>, <3, <>, </>, <!DOCTYPE html>, <?php echo 1 ?>, <![CDATA[ data ]]>

<div>
*not em: HTML block*
</div>

<div>

*em: an empty line ends the HTML*

</div>
""", "HTML that READMEs use: details, tables, centered images, inline tags, comments, and tags that must not run or show.", READ)

add("markdown/entities.md", """# Entities

&amp; &lt; &gt; &quot; &apos; &nbsp;| &copy; &reg; &trade; &hearts; &rarr; &frac34; &Auml; &euro; &hellip; &mdash; &zwj; &shy;

&#65; &#x41; &#X41; &#128512; &#x1F600; &#0; &#xD800; &#x110000; &#99999999; &#x0000041;

Not entities: &nbsp &unknown; & &; &#; &#x; &a b; AT&T, a&b;c

`&amp;` in code, [&amp;](https://example.com/?a=1&amp;b=2 "&quot;title&quot;"), **&lt;b&gt;**

&#42;not em&#42; &#35; not a heading &#91;no link&#93;(x)

&#35; Not a heading

&ngE; &fjlig; &bne; &CounterClockwiseContourIntegral; &NotEqualTilde;

```text
&amp; stays
```
""", "Named, decimal and hexadecimal entities, wrong ones, and entities that must not act as marks.", READ)

add("markdown/smart-punctuation.md", """# Quotes and dashes

"Double" and 'single', "nested 'quotes' here", '90s, 5'10", rock 'n' roll, it's, dogs', "

en -- dash, em --- dash, ---- four, ... dots, .... four, a--b, --option, `--option "x"`, C:\\temp

"**bold**" **"bold"** ("bracket") "—" ''two'' ""two""

„Deutsch“ «français» “English” 「日本語」 “never closed

    -- code "stays" ...
""", "Straight quotes, dashes and dots that the preview may change. The source must stay as it is.", READ)

FRONT_BODY = "\n# After the front matter\n\nText with **bold**.\n\n---\n\nText after a rule.\n"
add("markdown/front-matter-yaml.md", """---
title: "Front matter: a test"
date: 2026-01-31
draft: false
tags: [markdown, "two words", 日本語]
categories:
  - one
  - two
author:
  name: Example Author
  site: https://example.com
summary: |
  Text over
  two lines.
folded: >-
  Folded
  text.
# comment: not a heading
empty:
url: https://example.com/a:b#c
emoji: 🎉
---
""" + FRONT_BODY, "YAML front matter with lists, nested keys, long text, comments.", READ)
add("markdown/front-matter-toml.md", """+++
title = "TOML"
date = 2026-01-31T10:00:00Z
tags = ["a", "b"]
weight = 10

[params]
author = "Example Author"
# comment

[[menu.main]]
name = 'x'
+++
""" + FRONT_BODY, "TOML front matter with tables.", READ)
add("markdown/front-matter-json.md", """{
  "title": "JSON",
  "tags": ["a", "b"],
  "draft": false
}
""" + FRONT_BODY, "JSON front matter, which Hugo reads. The app may show it as text.", READ)
add("markdown/front-matter-crlf.md", ("---\ntitle: CRLF\ntags:\n  - a\n---\n" + FRONT_BODY).replace("\n", "\r\n"),
    "YAML front matter in a file with CRLF line ends.", READ)
add("markdown/front-matter-empty.md", "---\n---\n" + FRONT_BODY, "Front matter with nothing in it.", READ)
add("markdown/front-matter-dots.md", "---\ntitle: Closed by dots\n...\n" + FRONT_BODY, "YAML front matter that three dots close.", READ)
add("markdown/front-matter-not-first.md", "\n---\ntitle: not front matter\n---\n" + FRONT_BODY,
    "An empty line stands above, so the block is no front matter.", READ)
add("markdown/rule-at-the-top.md", "---\n\nThe file starts with a rule, not with front matter.\n\n---\n\n# Heading\n",
    "A rule in the first line and a second rule below.", READ)

add("markdown/wiki-links.md", """# Notes and links

[[Page]] [[Page|shown text]] [[Page#Heading]] [[Page#Heading|text]] [[Page#^block-id]] [[#Heading here]] [[folder/Page]]

![[image.png]] ![[image.png|300]] ![[Page]] ![[document.pdf#page=3]]

[[日本語のページ]] [[صفحة]] [[]] [[never closed

#tag #nested/tag #日本語 #123 not#tag

A block with an id. ^block-id

%% an Obsidian comment %% visible

%%
A block comment
%%

==highlight== and ~~strike~~

| Link | Text |
|---|---|
| [[Page\\|text]] | a bar in a cell |

- [[Page]]
  - [[Page two]]

key:: value
(key:: inline value)

```dataview
LIST FROM #tag
```

`[[code]]` \\[\\[escaped\\]\\]
""", "Wiki links, embeds, tags, block ids, comments and highlights of note apps. The text must stay complete.", READ)

add("markdown/images.md", """# Images

![small](../images/small.png) ![title](../images/small.png "Title") ![](../images/small.png)

![space](<../images/with space.png>) ![encoded](../images/with%20space.png) ![broken address](../images/with space.png)

![Japanese name](../images/図と画像.png) ![encoded](../images/%E5%9B%B3%E3%81%A8%E7%94%BB%E5%83%8F.png)

![wide](../images/wide.png)

![tall](../images/tall-800x20000.png)

![corrupt](../images/corrupt.png) ![missing](../images/missing.png) ![a folder](../images/) ![empty]()

![remote](https://example.com/image.png) ![data](data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==) ![broken data](data:image/png;base64,AAAA)

![by reference][ref] [![with a link](../images/small.png)](https://example.com)

![alt with **bold** and [brackets]](../images/small.png)

<img src="../images/small.png" width="20"> <img src='../images/small.png' height=20 /> <img alt="no source">

text ![in a line](../images/one-pixel.png) text

- ![in a list](../images/small.png)

> ![in a quote](../images/small.png)

| ![in a table](../images/small.png) | b |
|---|---|
| ![x](../images/photo.png) | c |

# ![in a heading](../images/small.png)

![absolute](/images/small.png) ![up too far](../../../../../../../../images/small.png) ![query](../images/small.png?raw=true)

![size](../images/small.png =100x20) ![attributes](../images/small.png){width=50%}

[ref]: ../images/photo.png "Photo"
""", "Images with every kind of address: spaces, other scripts, data, remote, missing, corrupt, in tables and links.",
    ["preview", "split", "copy", "export"])

add("markdown/other-dialects.md", r"""# Syntax of other tools

Term
: Definition
: Second definition

==mark== ++insert++ H~2~O x^2^ --strike-- ||spoiler|| {++added++} {--removed--} {~~old~>new~~} {>>comment<<}

*[HTML]: HyperText Markup Language

HTML is an abbreviation.

[TOC]

[[_TOC_]]

## Heading {#id}

[span]{.class} ![image](../images/small.png){#fig width=50%}

::: warning
A container.
:::

:::{.callout-note}
Quarto
:::

{% raw %}{{ template }}{% endraw %} {{< shortcode >}} {{% shortcode %}}

<Component prop={value} />

import Thing from './thing'

export const meta = { title: 'MDX' }

[@citation2020, p. 3] @fig-one \cite{key} \ref{fig}

.. note:: reStructuredText

\newpage

+---+---+
| a | b |
+===+===+
| 1 | 2 |
+---+---+

  a    b
 ---  ---
  1    2

| Line block
| second line

(@) example list
a. letter list
i. roman list
#. automatic

+ [ ] a
^ superscript line
""", "Definition lists, marks, containers, attributes, MDX, templates and grid tables that the app does not know. No text may "
    "get lost.", READ)

# Footnotes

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

The text goes on after the notes, and must be there. Escaped: \[^1] and `[^1]`.

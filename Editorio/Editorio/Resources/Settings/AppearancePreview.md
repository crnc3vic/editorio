# Welcome to Editorio

A tasteful sample document used to **preview** themes
in *Settings → Appearance*.

> Blockquotes pick up the theme's accent.
> Headings, body text, links, and lists react instantly.

## Code

Inline code like `let title = "Editorio"` lives in the
mono-spaced palette. Fenced blocks render with
syntax highlighting and the theme's code background:

```swift
struct Document: Identifiable {
    let id: UUID
    var title: String
    var body: String
}

let doc = Document(
    id: UUID(),
    title: "Hello",
    body: "World"
)
```

## Lists

- First item — plain prose
- Second item with [a link](https://editorio.app)
- Third item with `inline code`

1. Ordered too
2. Indented
   - Nested
   - Items

## Table

| Column | Purpose            |
| ------ | ------------------ |
| Name   | Theme display name |
| Author | Theme creator      |
| Type   | Light or dark      |

---

That's all you need to judge a theme at a glance.

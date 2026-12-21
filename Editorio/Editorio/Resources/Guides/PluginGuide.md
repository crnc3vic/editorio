# Plugin Guide

A plugin adds commands to Editorio. You write it in Lua, in one file. You need no build tools and no account.

The engine is part of Editorio's Rust core. It runs [Luau](https://luau.org), a small and fast kind of Lua. Your plugin starts in about a millisecond.

## Make your first plugin

1. Choose **Plugins > New Plugin…** and give it a name.
2. Editorio makes a small working plugin, turns it on and opens its code.
3. Press **⌃⌥H** in any document. The plugin writes "Hello, world!".
4. Change the code and save it with **⌘S**. The plugin reloads at once.

If your code has an error, Editorio shows the message and the line number.

## What a plugin is

A plugin is a folder with two files:

| File | What it holds |
| --- | --- |
| `plugin.json` | The name, version, description and author |
| `main.lua` | The code |

```json
{
  "name": "My Plugin",
  "version": "1.0",
  "description": "What this plugin does",
  "author": "Your name"
}
```

Only `name` is required. To see the folder, choose **Plugins > Open Plugins Folder**.

## Commands

A command appears in the **Plugins** menu and in the command palette (**⇧⌘P**).

```lua
editorio.command({
  title = "Quote Selection",
  shortcut = "ctrl+alt+q",
  run = function(editor)
    editor:replace_selections(function(value)
      return '"' .. value .. '"'
    end)
  end,
})
```

- `title` is what people see. Each title can exist once in a plugin.
- `shortcut` is optional. It needs `cmd` or `ctrl`. If Editorio already uses the shortcut, Editorio keeps it.
- `run` gets the open document.

All changes from one command are one step for **Undo**. If your code stops with an error, the document stays as it was.

## The editor object

| Call | Result |
| --- | --- |
| `editor:text()` | The whole text |
| `editor:set_text(value)` | Replaces the whole text |
| `editor:selection()` | The first selection: `{ from, to, text }` |
| `editor:selections()` | A list of all selections |
| `editor:select(from, to)` | Selects a range. Without `to` it places the cursor |
| `editor:select_all(list)` | Selects many ranges: `{ { from = 1, to = 3 }, … }` |
| `editor:replace_selections(change)` | Replaces each selection with a text, or with what your function returns |
| `editor:change_lines(change)` | Gives your function the selected lines and writes back the lines that it returns. Without a selection it takes the whole document |
| `editor:insert(value)` | Writes at each cursor |
| `editor:replace(from, to, value)` | Replaces one part |
| `editor.file_name` | For example `notes.md` |
| `editor.language` | For example `markdown` or `python` |

Positions work like Lua's own: they count bytes from 1, and `to` is the last byte. So you can use what `string.find` and `regex.find` return.

The changes arrive in the document when the command ends. If you edit the document while a question is open, Editorio keeps your edit and drops the result of the command.

## Text and regular expressions

Lua's own `string` functions see bytes. These functions know every language and run at full speed in Rust.

| Call | Result |
| --- | --- |
| `text.upper(s)`, `text.lower(s)`, `text.title(s)` | Another case |
| `text.trim(s)`, `text.trim_end(s)` | Without spaces around it, or at the end |
| `text.lines(s)` | A list of lines |
| `text.sort(list, reverse)` | Sorts like Finder: `file2` comes before `file10` |
| `text.length(s)`, `text.words(s)`, `text.width(s)` | Characters, words, columns |
| `regex.find(s, pattern, from)` | The first match: `{ from, to, text, [1], [2], … }`, or nil |
| `regex.all(s, pattern)` | A list of all matches |
| `regex.count(s, pattern)` | How many matches there are |
| `regex.replace(s, pattern, change)` | `change` is a text with `$1`, or a function that gets the match |

A group that matched nothing is `false`. Write a pattern in `[[…]]` and you need no double backslashes: `[[\d+]]`.

## Talk to the person

```lua
editorio.message("Done.")
editorio.status("3 open tasks")
editorio.copy("This text is now on the clipboard")

local name = editorio.ask("What is the title?", "Untitled")
local color, index = editorio.choose("Which color?", { "Red", "Green", "Blue" })
```

- `message` shows a short note in the window.
- `status` shows text in the status bar until you change it. `editorio.status(nil)` removes it.
- `ask` and `choose` wait for the answer. They give `nil` when the person cancels.

## React to the document

```lua
editorio.on("change", function(editor)
  local open = regex.count(editor:text(), "(?m)^\\s*- \\[ \\]")
  editorio.status(open > 0 and open .. " open tasks" or nil)
end)
```

| Event | When it comes |
| --- | --- |
| `open` | A document comes to the front |
| `change` | The person stops typing for a moment |
| `save` | The document is saved |

An event can read the document. It cannot change it, ask a question or use the clipboard.

## Remember things

```lua
editorio.storage.set("goal", 500)
local goal = editorio.storage.get("goal", 100) -- 100 is the default
```

Each plugin has its own storage for texts, numbers, true or false, and tables of them. It holds up to 1 MB.

## Find a problem

`print("text")` writes to the plugin's log. To read the log, choose **Plugins > Manage Plugins…** and select the plugin.

## What a plugin can reach

> [!IMPORTANT]
> A plugin can read and change the document you run it on. Turn on only plugins that you trust.

- A plugin has no network and cannot open other files.
- A plugin that you add stays off until you turn it on.
- A plugin that does not finish within 5 seconds is turned off. Your document stays as it was.
- A plugin can use up to 256 MB of memory.

## Share a plugin

Send the folder. The other person chooses **Plugins > Install Plugin from Folder…** and turns the plugin on.

To start from a plugin that comes with Editorio, choose **Plugins > Manage Plugins…**, select it and choose **Edit a Copy**.

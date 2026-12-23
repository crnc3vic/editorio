<p align="center">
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

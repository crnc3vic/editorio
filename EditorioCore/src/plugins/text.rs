// EditorioCore — the `text` and `regex` functions for plugins
//
// The heavy work of a text plugin happens here, in Rust. One regex search takes time in
// proportion to the text, whatever the pattern. A walk over all matches can take that for
// each match, so it looks at the time limit and at the size of the result in between.

use std::cmp::Ordering;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use mlua::{Error, Lua, Result, Table, Value};
use regex::{Captures, Regex, RegexBuilder};

use super::limits::{fits, go_on};

pub fn string(value: &mlua::LuaString) -> String {
    String::from_utf8_lossy(&value.as_bytes()).into_owned()
}

/// A list of texts. In Lua many entries can be one text; here each is a copy, so the sizes
/// are added up first. `used` is what the caller already holds.
pub fn strings(lua: &Lua, list: &[mlua::LuaString], mut used: usize) -> Result<Vec<String>> {
    let mut result = Vec::with_capacity(list.len());
    for value in list {
        go_on(lua)?;
        used = used.saturating_add(value.as_bytes().len());
        fits(used)?;
        result.push(string(value));
    }
    Ok(result)
}

/// Compares the way Finder does: case does not matter and `file2` comes before `file10`.
pub fn natural(a: &str, b: &str) -> Ordering {
    let (mut x, mut y) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (x.peek().copied(), y.peek().copied()) {
            (None, None) => return a.cmp(b),
            (None, _) => return Ordering::Less,
            (_, None) => return Ordering::Greater,
            (Some(p), Some(q)) if p.is_ascii_digit() && q.is_ascii_digit() => {
                let number = |from: &mut std::iter::Peekable<std::str::Chars>| {
                    let mut digits = String::new();
                    while let Some(d) = from.next_if(char::is_ascii_digit) {
                        if d != '0' || !digits.is_empty() {
                            digits.push(d);
                        }
                    }
                    digits
                };
                let (m, n) = (number(&mut x), number(&mut y));
                let order = m.len().cmp(&n.len()).then_with(|| m.cmp(&n));
                if order != Ordering::Equal {
                    return order;
                }
            }
            (Some(p), Some(q)) => {
                let order = p.to_lowercase().cmp(q.to_lowercase());
                if order != Ordering::Equal {
                    return order;
                }
                x.next();
                y.next();
            }
        }
    }
}

fn title_case(text: &str) -> String {
    let mut result = String::with_capacity(text.len());
    let mut inside = false;
    for c in text.chars() {
        if !(c.is_alphanumeric() || (inside && matches!(c, '\'' | '’'))) {
            inside = false;
            result.push(c);
        } else if inside {
            result.extend(c.to_lowercase());
        } else {
            inside = true;
            result.extend(c.to_uppercase());
        }
    }
    result
}

pub fn word_count(text: &str) -> usize {
    let mut count = 0;
    let mut inside = false;
    for c in text.chars() {
        if c.is_alphanumeric() {
            count += usize::from(!inside);
            inside = true;
        } else if !(inside && matches!(c, '\'' | '’' | '-' | '_')) {
            inside = false;
        }
    }
    count
}

/// Columns in a monospaced font: a wide East Asian character or an emoji takes two.
fn width(text: &str) -> usize {
    text.chars()
        .map(|c| match c as u32 {
            0x0300..=0x036F | 0x200B..=0x200F | 0xFE00..=0xFE0F => 0,
            0x1100..=0x115F
            | 0x2E80..=0xA4CF
            | 0xAC00..=0xD7A3
            | 0xF900..=0xFAFF
            | 0xFE30..=0xFE6F
            | 0xFF00..=0xFF60
            | 0xFFE0..=0xFFE6
            | 0x1F300..=0x1F64F
            | 0x1F900..=0x1F9FF
            | 0x20000..=0x3FFFD => 2,
            _ => 1,
        })
        .sum()
}

/// The lines without their endings.
pub fn split_lines(text: &str) -> impl Iterator<Item = &str> {
    text.split('\n')
        .map(|line| line.strip_suffix('\r').unwrap_or(line))
}

pub fn text_library(lua: &Lua) -> Result<Table> {
    let table = lua.create_table()?;
    let map = |name: &str, change: fn(&str) -> String| -> Result<()> {
        table.set(
            name,
            lua.create_function(move |_, value: mlua::LuaString| Ok(change(&string(&value))))?,
        )
    };
    map("upper", |s| s.to_uppercase())?;
    map("lower", |s| s.to_lowercase())?;
    map("title", title_case)?;
    map("trim", |s| s.trim().to_string())?;
    map("trim_end", |s| s.trim_end().to_string())?;

    let count = |name: &str, measure: fn(&str) -> usize| -> Result<()> {
        table.set(
            name,
            lua.create_function(move |_, value: mlua::LuaString| Ok(measure(&string(&value))))?,
        )
    };
    count("length", |s| s.chars().count())?;
    count("words", word_count)?;
    count("width", width)?;

    table.set(
        "lines",
        lua.create_function(|lua, value: mlua::LuaString| {
            lua.create_sequence_from(split_lines(&string(&value)))
        })?,
    )?;
    table.set(
        "sort",
        lua.create_function(
            |lua, (list, reverse): (Vec<mlua::LuaString>, Option<bool>)| {
                let mut list = strings(lua, &list, 0)?;
                list.sort_by(|a, b| natural(a, b));
                if reverse == Some(true) {
                    list.reverse();
                }
                Ok(list)
            },
        )?,
    )?;
    Ok(table)
}

/// Compiled patterns. Lua's memory limit does not see them, so their number depends on their size.
#[derive(Default)]
struct Patterns {
    small: HashMap<String, Regex>,
    large: HashMap<String, Regex>,
}

type Cache = Arc<Mutex<Patterns>>;

const SMALL_PATTERN: usize = 256 << 10;

fn compile(cache: &Cache, pattern: &mlua::LuaString) -> Result<Regex> {
    let pattern = string(pattern);
    let mut cache = cache.lock().map_err(|_| Error::runtime("regex cache"))?;
    if let Some(regex) = cache.small.get(&pattern).or(cache.large.get(&pattern)) {
        return Ok(regex.clone());
    }
    let small = RegexBuilder::new(&pattern)
        .size_limit(SMALL_PATTERN)
        .build();
    let (regex, shelf, room) = match small {
        Ok(regex) => (regex, &mut cache.small, 64),
        Err(_) => (Regex::new(&pattern).map_err(invalid)?, &mut cache.large, 4),
    };
    if shelf.len() >= room {
        shelf.clear();
    }
    shelf.insert(pattern, regex.clone());
    Ok(regex)
}

fn invalid(error: regex::Error) -> Error {
    let text = error.to_string();
    let reason = text.lines().last().unwrap_or(&text).trim();
    Error::runtime(format!("this regex is not valid: {reason}"))
}

/// `{ from =, to =, text =, [1] =, … }`; a group that took no part is `false`, so the list has no holes.
fn describe(lua: &Lua, found: &Captures) -> Result<Table> {
    let table = lua.create_table()?;
    if let Some(all) = found.get(0) {
        table.set("from", all.start() + 1)?;
        table.set("to", all.end())?;
        table.set("text", all.as_str())?;
    }
    for (index, group) in found.iter().enumerate().skip(1) {
        match group {
            Some(group) => table.set(index, group.as_str())?,
            None => table.set(index, false)?,
        }
    }
    Ok(table)
}

pub fn regex_library(lua: &Lua) -> Result<Table> {
    let table = lua.create_table()?;
    let cache: Cache = Arc::default();

    let shared = cache.clone();
    table.set(
        "find",
        lua.create_function(
            move |lua, (text, pattern, from): (mlua::LuaString, mlua::LuaString, Option<usize>)| {
                let regex = compile(&shared, &pattern)?;
                let text = string(&text);
                let mut start = from.unwrap_or(1).saturating_sub(1).min(text.len());
                while !text.is_char_boundary(start) {
                    start += 1;
                }
                regex
                    .captures_at(&text, start)
                    .map(|c| describe(lua, &c))
                    .transpose()
            },
        )?,
    )?;

    let shared = cache.clone();
    table.set(
        "all",
        lua.create_function(
            move |lua, (text, pattern): (mlua::LuaString, mlua::LuaString)| {
                let regex = compile(&shared, &pattern)?;
                let list = lua.create_table()?;
                for (index, found) in regex.captures_iter(&string(&text)).enumerate() {
                    go_on(lua)?;
                    list.raw_set(index + 1, describe(lua, &found)?)?;
                }
                Ok(list)
            },
        )?,
    )?;

    let shared = cache.clone();
    table.set(
        "count",
        lua.create_function(
            move |lua, (text, pattern): (mlua::LuaString, mlua::LuaString)| {
                let mut count = 0;
                for _ in compile(&shared, &pattern)?.find_iter(&string(&text)) {
                    go_on(lua)?;
                    count += 1;
                }
                Ok(count)
            },
        )?,
    )?;

    table.set(
        "replace",
        lua.create_function(
            move |lua, (text, pattern, change): (mlua::LuaString, mlua::LuaString, Value)| {
                let regex = compile(&cache, &pattern)?;
                let text = string(&text);
                match change {
                    Value::String(with) => {
                        let with = string(&with);
                        let groups = with.matches('$').count();
                        replace(lua, &regex, &text, |found, result| {
                            // No group is longer than the match.
                            let most = found[0].len().saturating_mul(groups) + with.len();
                            fits(result.len().saturating_add(most))?;
                            found.expand(&with, result);
                            Ok(())
                        })
                    }
                    Value::Function(with) => replace(lua, &regex, &text, |found, result| {
                        match with.call::<Option<mlua::LuaString>>(describe(lua, found)?)? {
                            Some(value) => result.push_str(&string(&value)),
                            None => result.push_str(&found[0]),
                        }
                        fits(result.len())
                    }),
                    _ => Err(Error::runtime("regex.replace needs a string or a function")),
                }
            },
        )?,
    )?;
    Ok(table)
}

/// The text with each match replaced by what `write` puts at the end of the result.
fn replace(
    lua: &Lua,
    regex: &Regex,
    text: &str,
    mut write: impl FnMut(&Captures, &mut String) -> Result<()>,
) -> Result<String> {
    let mut result = String::with_capacity(text.len());
    let mut last = 0;
    for found in regex.captures_iter(text) {
        go_on(lua)?;
        let Some(all) = found.get(0) else { continue };
        result.push_str(&text[last..all.start()]);
        write(&found, &mut result)?;
        last = all.end();
    }
    result.push_str(&text[last..]);
    Ok(result)
}

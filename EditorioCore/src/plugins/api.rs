// EditorioCore — everything a plugin can reach
//
// `editorio`, `text`, `regex`, `print` and the `editor` object. Nothing here touches
// the app: each call changes the engine's own state, and the reply carries it out.

use std::sync::{Arc, Mutex, MutexGuard};

use mlua::{
    Error, Function, Lua, MultiValue, Result, Table, UserData, UserDataFields, UserDataMethods,
    Value,
};
use serde::Serialize;
use serde_json::{Map, Value as Json};

use super::editor::EditorState;
use super::limits::{fits, go_on, STORAGE_BYTES};
use super::storage;
use super::text::{self, split_lines, string, strings};

pub const EVENTS: [&str; 3] = ["open", "change", "save"];

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Command {
    pub title: String,
    pub shortcut: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum Question {
    Ask { title: String, initial: String },
    Choose { title: String, options: Vec<String> },
}

/// What the script did besides editing.
#[derive(Debug, Default, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Effects {
    pub messages: Vec<String>,
    /// Empty text removes the status; nil leaves it.
    pub status: Option<String>,
    pub copy: Option<String>,
    pub log: Vec<String>,
    /// The whole storage as JSON, when it changed.
    pub storage: Option<String>,
}

/// Which part of the script runs now.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Phase {
    Loading,
    Command,
    Event,
}

pub struct State {
    pub phase: Phase,
    pub commands: Vec<(Command, Function)>,
    pub events: Vec<(String, Function)>,
    pub question: Option<Question>,
    pub effects: Effects,
    pub storage: Map<String, Json>,
}

fn state<T>(lua: &Lua, work: impl FnOnce(&mut State) -> Result<T>) -> Result<T> {
    let mut state = lua
        .app_data_mut::<State>()
        .ok_or_else(|| Error::runtime("the plugin is closed"))?;
    work(&mut state)
}

fn shorten(text: String, limit: usize) -> String {
    match text.char_indices().nth(limit) {
        Some((end, _)) => text[..end].to_string() + "…",
        None => text,
    }
}

pub fn log(state: &mut State, line: String) {
    if state.effects.log.len() < 200 {
        state.effects.log.push(shorten(line, 2000));
    }
}

/// Any value as a person reads it: `print(12)` and `editorio.message(12)` both work.
fn display(value: &Value) -> Result<String> {
    match value {
        Value::String(value) => Ok(string(value)),
        other => other.to_string(),
    }
}

// MARK: - editorio, print

pub fn install(lua: &Lua) -> Result<()> {
    let globals = lua.globals();
    for name in ["require", "loadstring", "collectgarbage"] {
        globals.set(name, Value::Nil)?;
    }
    globals.set("text", text::text_library(lua)?)?;
    globals.set("regex", text::regex_library(lua)?)?;
    globals.set(
        "print",
        lua.create_function(|lua, values: MultiValue| {
            let line = values
                .iter()
                .take(100)
                .map(|value| Ok(shorten(display(value)?, 2000)))
                .collect::<Result<Vec<_>>>()?
                .join(" ");
            state(lua, |state| {
                log(state, line);
                Ok(())
            })
        })?,
    )?;

    let editorio = lua.create_table()?;
    editorio.set("command", lua.create_function(add_command)?)?;
    editorio.set("on", lua.create_function(add_event)?)?;
    editorio.set(
        "message",
        lua.create_function(|lua, value: Value| {
            let line = shorten(display(&value)?, 300);
            state(lua, |state| {
                if state.effects.messages.len() < 5 {
                    state.effects.messages.push(line);
                }
                Ok(())
            })
        })?,
    )?;
    editorio.set(
        "status",
        lua.create_function(|lua, value: Value| {
            let line = if value.is_nil() {
                String::new()
            } else {
                display(&value)?
            };
            let line = shorten(line.lines().next().unwrap_or("").trim().to_string(), 60);
            state(lua, |state| {
                state.effects.status = Some(line);
                Ok(())
            })
        })?,
    )?;
    editorio.set(
        "copy",
        lua.create_function(|lua, value: mlua::LuaString| {
            let value = string(&value);
            state(lua, |state| {
                if state.phase != Phase::Command {
                    return Err(Error::runtime("only a command can copy to the clipboard"));
                }
                state.effects.copy = Some(value);
                Ok(())
            })
        })?,
    )?;
    editorio.set("storage", storage_table(lua)?)?;
    globals.set("editorio", &editorio)?;

    // A question pauses the script, and only a function written in Lua can pause one.
    let ask = lua.create_function(
        |lua, (title, initial): (mlua::LuaString, Option<mlua::LuaString>)| {
            let initial = initial.map(|value| string(&value)).unwrap_or_default();
            question(
                lua,
                Question::Ask {
                    title: shorten(string(&title), 300),
                    initial,
                },
            )
        },
    )?;
    let choose = lua.create_function(
        |lua, (title, options): (mlua::LuaString, Vec<mlua::LuaString>)| {
            if options.is_empty() {
                return Err(Error::runtime("editorio.choose needs at least one option"));
            }
            if options.len() > 10_000 {
                return Err(Error::runtime(
                    "editorio.choose takes at most 10,000 options",
                ));
            }
            let options = options
                .iter()
                .map(|option| {
                    go_on(lua)?;
                    Ok(shorten(string(option), 300))
                })
                .collect::<Result<_>>()?;
            question(
                lua,
                Question::Choose {
                    title: shorten(string(&title), 300),
                    options,
                },
            )
        },
    )?;
    lua.load(
        "local editorio, ask, choose, pause = ...\n\
         function editorio.ask(title, initial) ask(title, initial) return pause() end\n\
         function editorio.choose(title, options) choose(title, options) return pause() end",
    )
    .set_name("=editorio")
    .call::<()>((
        &editorio,
        ask,
        choose,
        globals
            .get::<Table>("coroutine")?
            .get::<Function>("yield")?,
    ))?;
    editorio.set_readonly(true);
    Ok(())
}

fn question(lua: &Lua, question: Question) -> Result<()> {
    state(lua, |state| {
        if state.phase != Phase::Command {
            return Err(Error::runtime("only a command can ask a question"));
        }
        state.question = Some(question);
        Ok(())
    })
}

fn add_command(lua: &Lua, options: Table) -> Result<()> {
    let title: Option<mlua::LuaString> = options.get("title")?;
    let title = title
        .map(|t| shorten(string(&t).trim().to_string(), 300))
        .unwrap_or_default();
    if title.is_empty() {
        return Err(Error::runtime("a command needs a title"));
    }
    let Value::Function(run) = options.get("run")? else {
        return Err(Error::runtime(format!(
            "the command \"{title}\" needs a run function"
        )));
    };
    let shortcut: Option<mlua::LuaString> = options.get("shortcut")?;
    let command = Command {
        title,
        shortcut: shortcut.map(|s| shorten(string(&s), 100)),
    };
    state(lua, |state| {
        if state.phase != Phase::Loading {
            return Err(Error::runtime(
                "add commands when the plugin starts, not later",
            ));
        }
        if state
            .commands
            .iter()
            .any(|(other, _)| other.title == command.title)
        {
            return Err(Error::runtime(format!(
                "two commands have the title \"{}\"",
                command.title
            )));
        }
        if state.commands.len() >= 200 {
            return Err(Error::runtime("a plugin can have at most 200 commands"));
        }
        state.commands.push((command, run));
        Ok(())
    })
}

fn add_event(lua: &Lua, (name, run): (mlua::LuaString, Function)) -> Result<()> {
    let name = string(&name);
    if !EVENTS.contains(&name.as_str()) {
        return Err(Error::runtime(format!(
            "there is no event \"{name}\"; use open, change or save"
        )));
    }
    state(lua, |state| {
        if state.phase != Phase::Loading {
            return Err(Error::runtime(
                "add events when the plugin starts, not later",
            ));
        }
        if state.events.len() >= 200 {
            return Err(Error::runtime("a plugin can have at most 200 events"));
        }
        state.events.push((name, run));
        Ok(())
    })
}

fn storage_table(lua: &Lua) -> Result<Table> {
    let table = lua.create_table()?;
    table.set(
        "get",
        lua.create_function(|lua, (key, default): (mlua::LuaString, Value)| {
            let key = string(&key);
            match state(lua, |state| Ok(state.storage.get(&key).cloned()))? {
                Some(value) => storage::to_lua(lua, &value),
                None => Ok(default),
            }
        })?,
    )?;
    table.set(
        "set",
        lua.create_function(|lua, (key, value): (mlua::LuaString, Value)| {
            let (key, value) = (string(&key), storage::to_json(lua, &value)?);
            state(lua, |state| {
                let mut next = state.storage.clone();
                if value.is_null() {
                    next.remove(&key);
                } else {
                    next.insert(key, value);
                }
                let text = serde_json::to_string(&next).map_err(Error::external)?;
                if text.len() > STORAGE_BYTES {
                    return Err(storage::too_large());
                }
                state.storage = next;
                state.effects.storage = Some(text);
                Ok(())
            })
        })?,
    )?;
    table.set_readonly(true);
    Ok(table)
}

// MARK: - The editor object

/// Empty once the command has ended, so a script that keeps the object cannot
/// believe that a late edit reached the document.
#[derive(Clone)]
pub struct Editor {
    pub state: Arc<Mutex<Option<EditorState>>>,
    pub file_name: String,
    pub language: String,
}

struct Open<'a>(MutexGuard<'a, Option<EditorState>>);

impl Editor {
    fn read<T>(&self, work: impl FnOnce(&EditorState) -> T) -> Result<T> {
        let guard = self
            .state
            .lock()
            .map_err(|_| Error::runtime("the editor is closed"))?;
        guard.as_ref().map(work).ok_or_else(closed)
    }

    fn write(&self) -> Result<Open<'_>> {
        let guard = self
            .state
            .lock()
            .map_err(|_| Error::runtime("the editor is closed"))?;
        match guard.as_ref() {
            None => Err(closed()),
            Some(state) if !state.writable => Err(Error::runtime(
                "an event can read the document but not change it",
            )),
            Some(_) => Ok(Open(guard)),
        }
    }
}

impl Open<'_> {
    fn apply(mut self, adds: usize, work: impl FnOnce(&mut EditorState)) -> Result<()> {
        let Some(state) = self.0.as_mut() else {
            return Err(closed());
        };
        fits(state.text.len().saturating_add(adds))?;
        work(state);
        Ok(())
    }
}

fn closed() -> Error {
    Error::runtime("this editor belongs to a command that has ended")
}

/// Lua's `from, to` (1-based, last byte included) as a byte range. `to = from - 1` is a cursor.
fn range(from: i64, to: i64) -> std::ops::Range<usize> {
    let start = from.max(1) as usize - 1;
    start..(to.max(0) as usize).max(start)
}

fn describe(lua: &Lua, state: &EditorState, range: &std::ops::Range<usize>) -> Result<Table> {
    let table = lua.create_table()?;
    table.set("from", range.start + 1)?;
    table.set("to", range.end)?;
    table.set("text", &state.text[range.clone()])?;
    Ok(table)
}

impl UserData for Editor {
    fn add_fields<F: UserDataFields<Self>>(fields: &mut F) {
        fields.add_field_method_get("file_name", |_, this| Ok(this.file_name.clone()));
        fields.add_field_method_get("language", |_, this| Ok(this.language.clone()));
    }

    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method("text", |lua, this, ()| {
            let text = this.read(|state| state.text.clone())?;
            lua.create_string(text)
        });
        methods.add_method("set_text", |_, this, value: mlua::LuaString| {
            let value = string(&value);
            fits(value.len())?;
            this.write()?.apply(0, |state| state.set_text(value))
        });
        methods.add_method("selection", |lua, this, ()| {
            let state = this.read(EditorState::clone)?;
            describe(lua, &state, &state.selections()[0])
        });
        methods.add_method("selections", |lua, this, ()| {
            let state = this.read(EditorState::clone)?;
            state
                .selections()
                .iter()
                .map(|r| describe(lua, &state, r))
                .collect::<Result<Vec<_>>>()
        });
        methods.add_method("select", |_, this, (from, to): (i64, Option<i64>)| {
            let range = range(from, to.unwrap_or(from - 1));
            this.write()?.apply(0, |state| state.select(vec![range]))
        });
        methods.add_method("select_all", |_, this, list: Vec<Table>| {
            let mut ranges = Vec::with_capacity(list.len());
            for item in list {
                let from: i64 = item.get("from")?;
                ranges.push(range(
                    from,
                    item.get::<Option<i64>>("to")?.unwrap_or(from - 1),
                ));
            }
            if ranges.is_empty() {
                return Ok(());
            }
            this.write()?.apply(0, |state| state.select(ranges))
        });
        methods.add_method(
            "replace",
            |_, this, (from, to, value): (i64, i64, mlua::LuaString)| {
                let value = string(&value);
                this.write()?
                    .apply(value.len(), |state| state.replace(range(from, to), &value))
            },
        );
        methods.add_method("insert", |_, this, value: mlua::LuaString| {
            let value = string(&value);
            let count = this.read(|state| state.selections().len())?;
            fits(value.len().saturating_mul(count))?;
            this.write()?
                .apply(value.len().saturating_mul(count), |state| {
                    state.replace_selections(&vec![value; count], true)
                })
        });
        methods.add_method("replace_selections", |_, this, change: Value| {
            let texts: Vec<String> = this.read(|state| {
                state
                    .selections()
                    .iter()
                    .map(|r| state.text[r.clone()].to_string())
                    .collect()
            })?;
            let mut changed: Vec<String> = Vec::with_capacity(texts.len());
            let mut adds = 0;
            for (index, text) in texts.into_iter().enumerate() {
                changed.push(match &change {
                    Value::Function(run) => {
                        match run.call::<Option<mlua::LuaString>>((text.as_str(), index + 1))? {
                            Some(value) => string(&value),
                            None => text,
                        }
                    }
                    Value::String(value) => string(value),
                    _ => {
                        return Err(Error::runtime(
                            "replace_selections needs a text or a function",
                        ))
                    }
                });
                adds += changed[index].len();
                fits(adds)?;
            }
            // The function may have moved the selections; then the texts no longer belong to them.
            if this.read(|state| state.selections().len())? != changed.len() {
                return Err(Error::runtime(
                    "do not change the selections inside replace_selections",
                ));
            }
            this.write()?
                .apply(adds, |state| state.replace_selections(&changed, false))
        });
        methods.add_method("change_lines", |lua, this, change: Function| {
            change_lines(lua, this, &change)
        });
    }
}

/// Hands each block of selected lines to `change` and writes back the lines it returns.
fn change_lines(lua: &Lua, editor: &Editor, change: &Function) -> Result<()> {
    let state = editor.read(EditorState::clone)?;
    let blocks = state.line_blocks();
    let whole = blocks.len() == 1 && state.selections().iter().all(|r| r.is_empty());
    let mut results: Vec<String> = Vec::with_capacity(blocks.len());
    let mut adds = 0;
    for block in &blocks {
        let text = &state.text[block.clone()];
        let ending = if text.contains("\r\n") { "\r\n" } else { "\n" };
        // The end of the last line is not a line of its own.
        let body = if whole {
            text.strip_suffix('\n').unwrap_or(text)
        } else {
            text
        };
        let lines = lua.create_sequence_from(split_lines(body))?;
        let closing = &text[body.strip_suffix('\r').unwrap_or(body).len()..];
        match change.call::<Option<Vec<mlua::LuaString>>>(lines)? {
            Some(lines) => {
                let lines = strings(lua, &lines, adds)?;
                results.push(lines.join(ending) + closing);
            }
            None => results.push(text.to_string()),
        }
        adds += results[results.len() - 1].len();
        fits(adds)?;
    }
    editor.write()?.apply(adds, |state| {
        let before = state.selections().to_vec();
        state.select(blocks);
        state.replace_selections(&results, false);
        if whole {
            state.select(before);
        }
    })
}

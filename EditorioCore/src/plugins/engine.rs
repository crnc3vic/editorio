// EditorioCore — one running plugin

use std::sync::{Arc, Mutex};
use std::time::Duration;

use mlua::chunk::ChunkMode;
use mlua::{Error, IntoLuaMulti, Lua, LuaOptions, MultiValue, StdLib, Thread};
use serde::{Deserialize, Serialize};

use super::api::{self, Command, Editor, Effects, Phase, Question, State};
use super::editor::{Edit, EditorState};
use super::limits::{Run, Watchdog, MEMORY_BYTES};

#[derive(Debug, Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum Request {
    Command {
        index: usize,
        document: Document,
    },
    Event {
        name: String,
        document: Document,
    },
    /// `call` names the question, so an answer that comes too late reaches nobody.
    Answer {
        call: u64,
        answer: Answer,
    },
}

/// The document without its text, which crosses the border as a buffer of its own.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Document {
    pub selections: Vec<(usize, usize)>,
    pub file_name: String,
    pub language: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Answer {
    Text(String),
    /// Counts from 0.
    Choice(usize),
    Cancel,
}

#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Reply {
    pub commands: Vec<Command>,
    pub events: Vec<String>,
    pub edit: Option<Edit>,
    /// In the resulting text; only when the command ended.
    pub selections: Option<Vec<(usize, usize)>>,
    pub question: Option<Question>,
    pub call: u64,
    #[serde(flatten)]
    pub effects: Effects,
    pub error: Option<String>,
    /// The script ran into the time limit.
    pub timed_out: bool,
}

struct Paused {
    call: u64,
    thread: Thread,
    editor: Editor,
    options: Vec<String>,
}

/// One plugin. Empty after a script that would not stop: the thread that still runs it owns
/// the virtual machine then, and its memory stays taken until the app quits.
pub struct Engine(Option<Machine>);

struct Machine {
    // Fields drop in this order: what lives in the machine goes before the machine.
    paused: Option<Paused>,
    watchdog: Watchdog,
    lua: Lua,
    limit: Duration,
    calls: u64,
    is_lost: bool,
}

impl Engine {
    /// Starts a plugin. Without an engine the reply holds the reason.
    pub fn start(script: &str, storage: &str, limit: Duration) -> (Option<Engine>, Reply) {
        let lua = match machine(storage) {
            Ok(lua) => lua,
            Err(error) => {
                return (
                    None,
                    Reply {
                        error: Some(explain(&error)),
                        ..Reply::default()
                    },
                )
            }
        };
        let mut engine = Machine {
            paused: None,
            watchdog: Watchdog::install(&lua),
            lua,
            limit,
            calls: 0,
            is_lost: false,
        };
        let (lua, script) = (engine.lua.clone(), script.to_string());
        let outcome = engine.watchdog.guard(limit, move || {
            // Text only: compiled Luau bytecode is not checked and could break the machine.
            lua.load(script)
                .set_name("=main.lua")
                .set_mode(ChunkMode::Text)
                .exec()
        });
        let mut reply = engine.reply(outcome);
        if engine.is_lost {
            std::mem::forget(engine);
            return (None, reply);
        }
        if reply.error.is_some() {
            return (None, reply);
        }
        if let Some(state) = engine.lua.app_data_ref::<State>() {
            reply.commands = state
                .commands
                .iter()
                .map(|(command, _)| command.clone())
                .collect();
            reply.events = state.events.iter().map(|(name, _)| name.clone()).collect();
            reply.events.sort();
            reply.events.dedup();
        }
        (Some(Engine(Some(engine))), reply)
    }

    /// Lets a test load a plugin at its ease and then stop it early.
    #[cfg(test)]
    pub fn set_limit(&mut self, limit: Duration) {
        if let Some(machine) = &mut self.0 {
            machine.limit = limit;
        }
    }

    pub fn handle(&mut self, request: Request, text: String) -> Reply {
        let Some(machine) = &mut self.0 else {
            return Reply {
                error: Some("the plugin is closed".into()),
                ..Reply::default()
            };
        };
        let reply = machine.handle(request, text);
        if machine.is_lost {
            std::mem::forget(self.0.take());
        }
        reply
    }
}

impl Machine {
    fn handle(&mut self, request: Request, text: String) -> Reply {
        match request {
            Request::Command { index, document } => self.command(index, document, text),
            Request::Event { name, document } => self.event(&name, document, text),
            Request::Answer { call, answer } => self.answer(call, answer),
        }
    }

    fn command(&mut self, index: usize, document: Document, text: String) -> Reply {
        self.paused = None;
        self.enter(Phase::Command);
        let run = self
            .lua
            .app_data_ref::<State>()
            .and_then(|s| s.commands.get(index).map(|c| c.1.clone()));
        let Some(run) = run else {
            return Reply {
                error: Some("this command no longer exists".into()),
                ..Reply::default()
            };
        };
        let editor = editor(document, text, true);
        match self.lua.create_thread(run) {
            Ok(thread) => {
                let first = editor.clone();
                self.resume(thread, editor, move |lua| first.into_lua_multi(lua))
            }
            Err(error) => Reply {
                error: Some(explain(&error)),
                ..Reply::default()
            },
        }
    }

    fn event(&mut self, name: &str, document: Document, text: String) -> Reply {
        self.enter(Phase::Event);
        let handlers: Vec<_> = self
            .lua
            .app_data_ref::<State>()
            .map(|s| {
                s.events
                    .iter()
                    .filter(|e| e.0 == name)
                    .map(|e| e.1.clone())
                    .collect()
            })
            .unwrap_or_default();
        let editor = editor(document, text, false);
        let given = editor.clone();
        let outcome = self.watchdog.guard(self.limit, move || {
            handlers
                .iter()
                .try_for_each(|run| run.call::<()>(given.clone()))
        });
        if !matches!(outcome, Run::Lost) {
            close(&editor);
        }
        self.reply(outcome)
    }

    fn answer(&mut self, call: u64, answer: Answer) -> Reply {
        let Some(paused) = self.paused.take_if(|paused| paused.call == call) else {
            return Reply::default();
        };
        self.enter(Phase::Command);
        let options = paused.options;
        self.resume(paused.thread, paused.editor, move |lua| match answer {
            Answer::Text(text) => text.into_lua_multi(lua),
            // The text of the option, then its place in the list, counted from 1.
            Answer::Choice(index) => match options.get(index) {
                Some(option) => (option.as_str(), index + 1).into_lua_multi(lua),
                None => Ok(MultiValue::new()),
            },
            Answer::Cancel => Ok(MultiValue::new()),
        })
    }

    fn resume(
        &mut self,
        thread: Thread,
        editor: Editor,
        value: impl FnOnce(&Lua) -> mlua::Result<MultiValue> + Send + 'static,
    ) -> Reply {
        let (lua, running) = (self.lua.clone(), thread.clone());
        let outcome = self.watchdog.guard(self.limit, move || {
            running.resume::<()>(value(&lua)?)?;
            Ok(running.is_resumable())
        });
        if matches!(outcome, Run::Lost) {
            std::mem::forget(thread);
            return self.reply(outcome);
        }
        let waiting = matches!(outcome, Run::Ended(Ok(true), false));
        let question = self
            .lua
            .app_data_mut::<State>()
            .and_then(|mut s| s.question.take());
        let mut reply = self.reply(outcome);
        if reply.error.is_some() {
            close(&editor);
            return reply;
        }
        if waiting {
            let Some(question) = question else {
                close(&editor);
                reply.error =
                    Some("coroutine.yield works only inside a coroutine of your own".into());
                return reply;
            };
            self.calls += 1;
            let options = match &question {
                Question::Choose { options, .. } => options.clone(),
                Question::Ask { .. } => Vec::new(),
            };
            self.paused = Some(Paused {
                call: self.calls,
                thread,
                editor,
                options,
            });
            reply.call = self.calls;
            reply.question = Some(question);
            return reply;
        }
        if let Some(state) = close(&editor) {
            reply.edit = state.edit();
            reply.selections = Some(state.selections_utf16());
        }
        reply
    }

    fn enter(&self, phase: Phase) {
        if let Some(mut state) = self.lua.app_data_mut::<State>() {
            state.phase = phase;
            state.effects = Effects::default();
            state.question = None;
        }
    }

    /// Collects what the script did. After an error only the log and the storage count.
    fn reply<T>(&mut self, outcome: Run<mlua::Result<T>>) -> Reply {
        let mut reply = Reply::default();
        if matches!(outcome, Run::Lost) {
            self.is_lost = true;
        } else if let Some(mut state) = self.lua.app_data_mut::<State>() {
            reply.effects = std::mem::take(&mut state.effects);
        }
        match outcome {
            Run::Failed => reply.error = Some("the plugin engine failed".into()),
            Run::Ended(_, true) | Run::Lost => {
                reply.timed_out = true;
                reply.error = Some("the plugin took too long".into());
            }
            Run::Ended(Err(error), _) => reply.error = Some(explain(&error)),
            Run::Ended(Ok(_), _) => {}
        }
        if reply.error.is_some() {
            reply.effects.copy = None;
            reply.effects.messages.clear();
        }
        reply
    }
}

fn editor(document: Document, text: String, writable: bool) -> Editor {
    Editor {
        state: Arc::new(Mutex::new(Some(EditorState::new(
            text,
            &document.selections,
            writable,
        )))),
        file_name: document.file_name,
        language: document.language,
    }
}

fn close(editor: &Editor) -> Option<EditorState> {
    editor.state.lock().ok()?.take()
}

fn machine(storage: &str) -> mlua::Result<Lua> {
    let lua = Lua::new_with(StdLib::ALL_SAFE, LuaOptions::default())?;
    lua.set_memory_limit(MEMORY_BYTES)?;
    lua.set_app_data(State {
        phase: Phase::Loading,
        commands: Vec::new(),
        events: Vec::new(),
        question: None,
        effects: Effects::default(),
        // A storage file that is damaged starts empty.
        storage: serde_json::from_str(storage).unwrap_or_default(),
    });
    api::install(&lua)?;
    lua.sandbox(true)?;
    Ok(lua)
}

/// One line for the person who writes the plugin: `main.lua:12: what went wrong`.
fn explain(error: &Error) -> String {
    fn place(traceback: &str) -> Option<&str> {
        let start = traceback.find("main.lua:")?;
        let rest = &traceback[start..];
        let digits = rest["main.lua:".len()..]
            .bytes()
            .take_while(u8::is_ascii_digit)
            .count();
        (digits > 0).then(|| &rest[.."main.lua:".len() + digits])
    }
    match error {
        Error::CallbackError { traceback, cause } => {
            let reason = explain(cause);
            match place(traceback) {
                Some(place) if !reason.starts_with("main.lua:") => format!("{place}: {reason}"),
                _ => reason,
            }
        }
        Error::RuntimeError(message) | Error::SyntaxError { message, .. } => message
            .split("\nstack traceback:")
            .next()
            .unwrap_or(message)
            .trim()
            .to_string(),
        Error::MemoryError(_) => "the plugin used more than 256 MB of memory".into(),
        Error::BadArgument { pos, cause, .. } => format!("argument {pos}: {}", explain(cause)),
        Error::WithContext { cause, .. } => explain(cause),
        other => other.to_string(),
    }
}

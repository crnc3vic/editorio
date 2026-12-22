use std::time::{Duration, Instant};

use super::engine::{Answer, Document, Engine, Reply, Request};
use super::text::{natural, word_count};

fn start(script: &str) -> (Engine, Reply) {
    let (engine, reply) = Engine::start(script, "", Duration::from_secs(5));
    (engine.unwrap_or_else(|| panic!("{:?}", reply.error)), reply)
}

fn start_error(script: &str) -> String {
    let (engine, reply) = Engine::start(script, "", Duration::from_secs(5));
    assert!(engine.is_none());
    reply.error.expect("an error")
}

fn document(selections: &[(usize, usize)]) -> Document {
    Document {
        selections: selections.to_vec(),
        file_name: "notes.md".into(),
        language: "markdown".into(),
    }
}

/// Runs `body` as the only command on `text`.
fn run(body: &str, text: &str, selections: &[(usize, usize)]) -> Reply {
    let script =
        format!("editorio.command({{ title = 'T', run = function(editor)\n{body}\nend }})");
    let (mut engine, _) = start(&script);
    engine.handle(
        Request::Command {
            index: 0,
            document: document(selections),
        },
        text.into(),
    )
}

/// The document after the reply is applied the way the app applies it: in UTF-16.
fn applied(text: &str, reply: &Reply) -> String {
    assert_eq!(reply.error, None);
    let Some(edit) = &reply.edit else {
        return text.to_string();
    };
    let mut units: Vec<u16> = text.encode_utf16().collect();
    units.splice(
        edit.start..edit.start + edit.length,
        edit.text.encode_utf16(),
    );
    String::from_utf16(&units).expect("no cut surrogate pair")
}

fn check(body: &str, text: &str, selections: &[(usize, usize)], expected: &str) {
    assert_eq!(
        applied(text, &run(body, text, selections)),
        expected,
        "{body}"
    );
}

// MARK: Loading

#[test]
fn a_plugin_reports_its_commands_and_events() {
    let (_, reply) = start(
        "editorio.command({ title = 'One', shortcut = 'ctrl+alt+o', run = print })
         editorio.command { title = 'Two', run = function() end }
         editorio.on('save', print) editorio.on('save', print) editorio.on('open', print)",
    );
    let titles: Vec<_> = reply.commands.iter().map(|c| c.title.as_str()).collect();
    assert_eq!(titles, ["One", "Two"]);
    assert_eq!(reply.commands[0].shortcut.as_deref(), Some("ctrl+alt+o"));
    assert_eq!(reply.events, ["open", "save"]);
}

#[test]
fn errors_while_loading_name_the_line() {
    assert!(start_error("\n\nlocal x = nil + 1").starts_with("main.lua:3:"));
    assert!(start_error("local = 3").starts_with("main.lua:1:"));
    assert_eq!(start_error("\nerror('no')"), "main.lua:2: no");
    assert_eq!(
        start_error("\neditorio.command({ run = print })"),
        "main.lua:2: a command needs a title"
    );
    assert!(start_error("editorio.command({ title = 'x' })").contains("needs a run function"));
    assert!(start_error("editorio.on('close', print)").contains("no event \"close\""));
    assert!(
        start_error("for i = 1, 2 do editorio.command({ title = 'x', run = print }) end")
            .contains("two commands")
    );
    assert!(start_error("editorio.ask('?')").contains("only a command"));
    assert!(start_error("error({ code = 1 })").len() < 200);
}

#[test]
fn compiled_bytecode_is_refused() {
    let (engine, _) = Engine::start("\u{6}\u{3}\u{1}", "", Duration::from_secs(1));
    assert!(engine.is_none());
}

// MARK: The sandbox

#[test]
fn a_plugin_reaches_no_file_no_process_and_no_loader() {
    for name in [
        "io",
        "require",
        "loadstring",
        "load",
        "loadfile",
        "dofile",
        "package",
        "ffi",
        "collectgarbage",
    ] {
        let (_, reply) = start(&format!("print({name} == nil)"));
        assert_eq!(reply.effects.log, ["true"], "{name}");
    }
    let (_, reply) = start("for _, n in {'execute', 'getenv', 'remove', 'rename', 'exit', 'tmpname'} do print(os[n] == nil) end");
    assert_eq!(reply.effects.log, ["true"; 6]);
}

#[test]
fn a_plugin_cannot_change_the_shared_tables() {
    for body in [
        "string.rep = nil",
        "editorio.ask = nil",
        "editorio.storage.get = nil",
        "text.upper = nil",
        "regex.find = nil",
    ] {
        assert!(start_error(body).contains("readonly"), "{body}");
    }
}

// MARK: Limits

#[test]
fn an_endless_script_stops_at_the_limit() {
    for body in [
        "while true do end",
        "while true do pcall(function() while true do end end) end",
        "while true do regex.replace('a b', '\\\\w', function(s) return s.text end) end",
        "string.find(string.rep('a', 200000), string.rep('a-', 60) .. 'b')",
        "local c = coroutine.wrap(function() while true do end end) c()",
    ] {
        let begin = Instant::now();
        let (engine, reply) = Engine::start(body, "", Duration::from_millis(200));
        assert!(engine.is_none(), "{body}");
        assert!(reply.timed_out, "{body}: {:?}", reply.error);
        assert!(
            begin.elapsed() < Duration::from_secs(3),
            "{body}: {:?}",
            begin.elapsed()
        );
    }
}

#[test]
fn an_engine_works_again_after_a_timeout() {
    let (engine, _) = Engine::start(
        "editorio.command({ title = 'a', run = function() while true do end end })
         editorio.command({ title = 'b', run = function(e) e:set_text('ok') end })",
        "",
        Duration::from_millis(100),
    );
    let mut engine = engine.expect("starts");
    let reply = engine.handle(
        Request::Command {
            index: 0,
            document: document(&[(0, 0)]),
        },
        "x".into(),
    );
    assert!(reply.timed_out && reply.edit.is_none());
    let reply = engine.handle(
        Request::Command {
            index: 1,
            document: document(&[(0, 0)]),
        },
        "x".into(),
    );
    assert_eq!(applied("x", &reply), "ok");
}

#[test]
fn too_much_memory_is_an_error_and_not_a_crash() {
    for body in [
        "local t = {} while true do t[#t + 1] = string.rep('x', 1000000) .. #t end",
        "local s = 'x' while true do s = s .. s end",
        "string.rep('x', 2000000000)",
        "table.create(1000000000)",
    ] {
        let error = start_error(body);
        assert!(error.len() < 300, "{body}: {error}");
    }
}

#[test]
fn deep_recursion_is_an_error_and_not_a_crash() {
    for body in [
        "local function f() return 1 + f() end f()".to_string(),
        "local function f() return (regex.replace('a', 'a', f)) end f()".to_string(),
        format!("local x = {}1{}", "(".repeat(100_000), ")".repeat(100_000)),
        format!("local x = {}{}", "{".repeat(100_000), "}".repeat(100_000)),
        "local t = {} for i = 1, 100000 do t = { t } end editorio.storage.set('t', t)".to_string(),
        "local t = {} t.t = t editorio.storage.set('t', t)".to_string(),
        "string.find(string.rep('a', 300000), string.rep('(a', 300))".to_string(),
    ] {
        let error = start_error(&body);
        assert!(!error.is_empty());
    }
}

#[test]
fn the_document_cannot_grow_without_end() {
    let reply = run(
        "while true do editor:insert(string.rep('x', 10000000)) end",
        "",
        &[(0, 0)],
    );
    assert!(reply.error.expect("error").contains("64 MB"));
    assert!(reply.edit.is_none());
}

// MARK: Editing

#[test]
fn edits_reach_the_text() {
    check(
        "editor:set_text(editor:text():upper())",
        "abc",
        &[(0, 0)],
        "ABC",
    );
    check("editor:insert('X')", "abc", &[(1, 1)], "aXc");
    check(
        "editor:insert('X')",
        "abc",
        &[(0, 0), (1, 0), (3, 0)],
        "XaXbcX",
    );
    check("editor:replace(2, 2, 'é')", "abc", &[(0, 0)], "aéc");
    check("editor:replace(1, 0, '>')", "abc", &[(0, 0)], ">abc");
    check("editor:replace(4, 3, '<')", "abc", &[(0, 0)], "abc<");
    check("editor:replace(-5, 900, '')", "abc", &[(0, 0)], "");
    check(
        "local a, b = editor:text():find('b+') editor:replace(a, b, '-')",
        "abbbc",
        &[(0, 0)],
        "a-c",
    );
    check(
        "editor:replace_selections(function(s, i) return i .. text.upper(s) end)",
        "ab cd",
        &[(0, 2), (3, 2)],
        "1AB 2CD",
    );
    check("editor:replace_selections('')", "ab cd", &[(0, 2)], " cd");
    check(
        "editor:replace_selections(function() end)",
        "ab",
        &[(0, 2)],
        "ab",
    );
}

#[test]
fn an_unchanged_text_gives_no_edit() {
    assert_eq!(
        run("editor:set_text(editor:text())", "a😀", &[(0, 0)]).edit,
        None
    );
    assert_eq!(run("", "a😀", &[(0, 0)]).edit, None);
}

#[test]
fn the_edit_is_as_small_as_it_can_be() {
    let edit = run("editor:set_text('one 2 three')", "one two three", &[(0, 0)])
        .edit
        .expect("edit");
    assert_eq!((edit.start, edit.length, edit.text.as_str()), (4, 3, "2"));
    let edit = run("editor:insert('a')", "aaaa", &[(4, 0)])
        .edit
        .expect("edit");
    assert_eq!((edit.length, edit.text.as_str()), (0, "a"));
}

#[test]
fn an_edit_never_cuts_a_character_or_a_line_ending() {
    // These pairs share their first or last bytes.
    for (from, to) in [
        ("😀", "😁"),
        ("é", "è"),
        ("a\r\n", "a\n"),
        ("\r\n", "\r"),
        ("\r\nb", "\nb"),
        ("a\r\r\n", "a\r\n"),
        ("👩‍👩‍👧", "👩‍👧"),
        ("\0a", "\0b"),
    ] {
        let reply = run(
            "editor:set_text(editorio.storage.get('x', editor.file_name))",
            from,
            &[(0, 0)],
        );
        assert_eq!(reply.error, None);
        let script = "editorio.command({ title = 'T', run = function(e) e:set_text(editorio.storage.get('to')) end })";
        let storage = serde_json::json!({ "to": to }).to_string();
        let (engine, _) = Engine::start(script, &storage, Duration::from_secs(5));
        let reply = engine.expect("starts").handle(
            Request::Command {
                index: 0,
                document: document(&[(0, 0)]),
            },
            from.into(),
        );
        assert_eq!(applied(from, &reply), to, "{from:?}");
        let edit = reply.edit.expect("edit");
        let units: Vec<u16> = from.encode_utf16().collect();
        for cut in [edit.start, edit.start + edit.length] {
            if cut > 0 && cut < units.len() {
                assert!(
                    !(units[cut - 1] == 13 && units[cut] == 10),
                    "{from:?} -> {to:?}"
                );
            }
        }
    }
}

#[test]
fn selections_count_utf16_outside_and_bytes_inside() {
    // "a😀b": the emoji is 2 UTF-16 units and 4 bytes.
    let reply = run(
        "local s = editor:selection() print(s.from, s.to, s.text)",
        "a😀b",
        &[(1, 2)],
    );
    assert_eq!(reply.effects.log, ["2 5 😀"]);
    assert_eq!(reply.selections, Some(vec![(1, 2)]));
    // A selection inside the emoji moves to its start.
    let reply = run("print(editor:selection().from)", "a😀b", &[(2, 0)]);
    assert_eq!(reply.effects.log, ["2"]);
    // Past the end, and a length that would overflow.
    let reply = run("print(editor:selection().text)", "ab", &[(1, usize::MAX)]);
    assert_eq!(reply.effects.log, ["b"]);
    assert_eq!(run("", "ab", &[(9, 9)]).selections, Some(vec![(2, 0)]));
    assert_eq!(run("", "ab", &[]).selections, Some(vec![(0, 0)]));
}

#[test]
fn a_plugin_sets_the_selection() {
    assert_eq!(
        run("editor:select(2, 3)", "abcd", &[(0, 0)]).selections,
        Some(vec![(1, 2)])
    );
    assert_eq!(
        run("editor:select(3)", "abcd", &[(0, 0)]).selections,
        Some(vec![(2, 0)])
    );
    let reply = run(
        "editor:select_all({ {from=3,to=4}, {from=1,to=1}, {from=4,to=4} })",
        "abcd",
        &[(0, 0)],
    );
    assert_eq!(reply.selections, Some(vec![(0, 1), (2, 2)]));
    assert_eq!(
        run("editor:insert('é😀')", "ab", &[(1, 0)]).selections,
        Some(vec![(4, 0)])
    );
    assert_eq!(
        run("editor:replace_selections('xyz')", "ab", &[(0, 1)]).selections,
        Some(vec![(0, 3)])
    );
    // An edit before the cursor moves it.
    assert_eq!(
        run("editor:replace(1, 1, 'xxx')", "abc", &[(2, 0)]).selections,
        Some(vec![(4, 0)])
    );
}

#[test]
fn change_lines_works_on_whole_lines() {
    let sort = "editor:change_lines(text.sort)";
    check(sort, "b\na\n", &[(0, 0)], "a\nb\n");
    check(sort, "b\na", &[(0, 0)], "a\nb");
    check(sort, "b\r\na\r\n", &[(0, 0)], "a\r\nb\r\n");
    check(sort, "c\nb\na\nz", &[(2, 3)], "c\na\nb\nz");
    // The selection ends right after the newline of "b": "a" stays out.
    check(sort, "c\nb\na\n", &[(0, 4)], "b\nc\na\n");
    check(sort, "", &[(0, 0)], "");
    check(
        "editor:change_lines(function(l) return {} end)",
        "a\nb",
        &[(0, 0)],
        "",
    );
    check(
        "editor:change_lines(function(l) end)",
        "a\nb",
        &[(0, 0)],
        "a\nb",
    );
    check(
        "editor:change_lines(function(l) l[#l+1] = 'x' return l end)",
        "a\n\nb\n",
        &[(0, 1), (3, 1)],
        "a\nx\n\nb\nx\n",
    );
}

#[test]
fn an_editor_ends_with_its_command() {
    let (mut engine, _) = start(
        "local kept
         editorio.command({ title = 'a', run = function(e) kept = e end })
         editorio.command({ title = 'b', run = function() kept:insert('x') end })",
    );
    engine.handle(
        Request::Command {
            index: 0,
            document: document(&[(0, 0)]),
        },
        "x".into(),
    );
    let reply = engine.handle(
        Request::Command {
            index: 1,
            document: document(&[(0, 0)]),
        },
        "x".into(),
    );
    assert_eq!(
        reply.error.as_deref(),
        Some("main.lua:3: this editor belongs to a command that has ended")
    );
}

#[test]
fn a_failed_command_changes_nothing() {
    let reply = run(
        "editor:set_text('gone') editorio.copy('c') editorio.message('m') error('stop')",
        "keep",
        &[(0, 0)],
    );
    assert_eq!(reply.error.as_deref(), Some("main.lua:2: stop"));
    assert_eq!((reply.edit, reply.effects.copy), (None, None));
    assert!(reply.effects.messages.is_empty());
    assert!(run(
        "editor:replace_selections(function() editor:select_all({{from=1},{from=2}}) end)",
        "abc",
        &[(0, 1)]
    )
    .error
    .is_some());
}

#[test]
fn a_command_that_is_gone_is_an_error() {
    let (mut engine, _) = start("");
    assert!(engine
        .handle(
            Request::Command {
                index: 3,
                document: document(&[])
            },
            String::new()
        )
        .error
        .is_some());
}

// MARK: Events

#[test]
fn an_event_reads_but_does_not_change() {
    let (mut engine, _) = start(
        "editorio.on('change', function(d) editorio.status(text.words(d:text()) .. ' words') end)
         editorio.on('save', function(d) d:insert('x') end)
         editorio.on('open', function(d) editorio.status(nil) end)",
    );
    let mut event = |name: &str| {
        engine.handle(
            Request::Event {
                name: name.into(),
                document: document(&[]),
            },
            "a b".into(),
        )
    };
    let reply = event("change");
    assert_eq!(reply.effects.status.as_deref(), Some("2 words"));
    assert!(reply.edit.is_none() && reply.selections.is_none());
    assert!(event("save")
        .error
        .expect("error")
        .contains("can read the document"));
    assert_eq!(event("open").effects.status.as_deref(), Some(""));
    assert_eq!(event("nothing").error, None);
}

// MARK: Questions

const ASKING: &str = "editorio.command({ title = 'a', run = function(e)
    local name = editorio.ask('Name?', 'me')
    if not name then return end
    local color, index = editorio.choose('Color?', {'red', 'blue'})
    e:insert(name .. ' ' .. tostring(color) .. ' ' .. tostring(index))
 end })
 editorio.on('change', function() editorio.status('s') end)";

#[test]
fn a_question_pauses_the_command() {
    let (mut engine, _) = start(ASKING);
    let ask = engine.handle(
        Request::Command {
            index: 0,
            document: document(&[(0, 0)]),
        },
        "!".into(),
    );
    assert_eq!(
        serde_json::to_value(&ask.question).expect("json"),
        serde_json::json!({"kind": "ask", "title": "Name?", "initial": "me"})
    );
    assert!(ask.edit.is_none() && ask.selections.is_none());
    // An event in between does not disturb it.
    engine.handle(
        Request::Event {
            name: "change".into(),
            document: document(&[]),
        },
        String::new(),
    );
    let choose = engine.handle(
        Request::Answer {
            call: ask.call,
            answer: Answer::Text("Ana".into()),
        },
        String::new(),
    );
    assert!(choose.question.is_some() && choose.call != ask.call);
    // The same answer twice reaches nobody.
    let late = engine.handle(
        Request::Answer {
            call: ask.call,
            answer: Answer::Text("x".into()),
        },
        String::new(),
    );
    assert!(late.question.is_none() && late.selections.is_none() && late.error.is_none());
    let done = engine.handle(
        Request::Answer {
            call: choose.call,
            answer: Answer::Choice(1),
        },
        String::new(),
    );
    assert_eq!(applied("!", &done), "Ana blue 2!");
}

#[test]
fn a_cancelled_question_gives_nil() {
    let (mut engine, _) = start(ASKING);
    let ask = engine.handle(
        Request::Command {
            index: 0,
            document: document(&[(0, 0)]),
        },
        "!".into(),
    );
    let done = engine.handle(
        Request::Answer {
            call: ask.call,
            answer: Answer::Cancel,
        },
        String::new(),
    );
    assert!(done.edit.is_none() && done.error.is_none() && done.selections.is_some());
}

#[test]
fn a_new_command_drops_the_open_question() {
    let (mut engine, _) = start(ASKING);
    let first = engine.handle(
        Request::Command {
            index: 0,
            document: document(&[(0, 0)]),
        },
        "!".into(),
    );
    let second = engine.handle(
        Request::Command {
            index: 0,
            document: document(&[(0, 0)]),
        },
        "?".into(),
    );
    let late = engine.handle(
        Request::Answer {
            call: first.call,
            answer: Answer::Text("x".into()),
        },
        String::new(),
    );
    assert!(late.question.is_none());
    let next = engine.handle(
        Request::Answer {
            call: second.call,
            answer: Answer::Text("x".into()),
        },
        String::new(),
    );
    assert!(next.question.is_some());
}

#[test]
fn a_question_works_inside_pcall_and_a_stray_yield_is_an_error() {
    let reply = run(
        "local ok, name = pcall(editorio.ask, 'x') editor:insert(tostring(ok))",
        "",
        &[(0, 0)],
    );
    assert!(reply.question.is_some());
    let reply = run("coroutine.yield()", "", &[(0, 0)]);
    assert!(reply.error.expect("error").contains("coroutine.yield"));
    assert!(run("editorio.choose('x', {})", "", &[(0, 0)])
        .error
        .is_some());
}

// MARK: Storage

#[test]
fn storage_keeps_values() {
    let (_, reply) = start("editorio.storage.set('a', { goal = 500, list = { 'x', true } }) editorio.storage.set('b', 1) editorio.storage.set('b', nil)");
    let saved = reply.effects.storage.expect("storage");
    let (engine, reply) = Engine::start(
        "local a = editorio.storage.get('a') print(a.goal, a.list[1], a.list[2], editorio.storage.get('b', 'none'))",
        &saved,
        Duration::from_secs(1),
    );
    assert!(engine.is_some());
    assert_eq!(reply.effects.log, ["500 x true none"]);
    assert_eq!(reply.effects.storage, None);
}

#[test]
fn storage_refuses_what_it_cannot_keep() {
    for value in [
        "print",
        "0/0",
        "1/0",
        "{ 1, a = 2 }",
        "{ [true] = 1 }",
        "{ [5] = 1 }",
        "string.rep('x', 1100000)",
    ] {
        assert!(
            start_error(&format!("editorio.storage.set('k', {value})")).starts_with("main.lua:1:"),
            "{value}"
        );
    }
    let (engine, reply) = Engine::start(
        "print(editorio.storage.get('a', 1))",
        "not json",
        Duration::from_secs(1),
    );
    assert!(engine.is_some());
    assert_eq!(reply.effects.log, ["1"]);
}

// MARK: Text and regex

#[test]
fn the_text_library_knows_unicode() {
    let (_, reply) = start(
        "print(text.upper('straße é'), text.lower('ÀÉ'), text.title(\"don't STOP élan\"))
         print(text.length('a😀é'), text.words(\"don't stop-gap  a_b 12 — ok\"), text.width('日本 a'))
         print(text.trim(' a '), '[' .. text.trim_end(' a ') .. ']', #text.lines('a\\r\\nb\\n'))
         print(table.concat(text.sort({ 'b10', 'B9', 'a' }), ' '), table.concat(text.sort({ '1', '2' }, true), ' '))",
    );
    assert_eq!(
        reply.effects.log,
        [
            "STRASSE É àé Don't Stop Élan",
            "3 5 6",
            "a [ a] 3",
            "a B9 b10 2 1"
        ]
    );
    assert_eq!(word_count(""), 0);
    assert!(
        natural("file2", "file10").is_lt()
            && natural("a007", "a7").is_lt()
            && natural("x", "x").is_eq()
    );
}

#[test]
fn regex_finds_and_replaces() {
    let (_, reply) = start(
        r#"local m = regex.find("a 2026-12-21", "(\\d+)-(\\d+)(x)?")
           print(m.from, m.to, m.text, m[1], m[2], m[3])
           print(regex.find("abc", "z"), regex.find("éa", "a", 2).from, regex.find("a", "a", 99))
           print(#regex.all("a1b2", "\\d"), regex.count("aaa", ""))
           print(regex.replace("John Smith", "(\\w+) (\\w+)", "$2 $1"))
           print(regex.replace("a1b2", "\\d", function(m) if m.text == "1" then return "!" end end))"#,
    );
    assert_eq!(
        reply.effects.log,
        [
            "3 9 2026-12 2026 12 false",
            "nil 3 nil",
            "2 4",
            "Smith John",
            "a!b2"
        ]
    );
    assert!(start_error("regex.find('a', '(')").starts_with("main.lua:1: this regex is not valid"));
}

#[test]
fn bytes_that_are_no_text_do_no_harm() {
    check(
        "editor:insert('\\xff\\xfe')",
        "a",
        &[(0, 0)],
        "\u{fffd}\u{fffd}a",
    );
    let reply = run(
        "print(editor:text():sub(1, 1)) editor:replace(2, 2, 'x')",
        "é",
        &[(0, 0)],
    );
    assert_eq!(reply.error, None);
}

#[test]
fn ten_thousand_cursors_in_a_large_text_are_fast() {
    let text = "word 😀\n".repeat(200_000);
    let cursors: Vec<_> = (0..10_000).map(|i| (i * 8, 0)).collect();
    let (mut engine, _) =
        start("editorio.command({ title = 'T', run = function(e) e:insert('- ') end })");
    let begin = Instant::now();
    let reply = engine.handle(
        Request::Command {
            index: 0,
            document: document(&cursors),
        },
        text,
    );
    assert_eq!(reply.selections.map(|s| s.len()), Some(10_000));
    assert!(
        begin.elapsed() < Duration::from_secs(4),
        "{:?}",
        begin.elapsed()
    );
}

// MARK: The C border

#[test]
fn the_border_carries_nul_and_survives_bad_input() {
    use super::ffi::*;
    unsafe {
        let read = |buffer: FFIBuffer| {
            let json = std::slice::from_raw_parts(buffer.bytes, buffer.len as usize).to_vec();
            editorio_buffer_free(buffer);
            serde_json::from_slice::<serde_json::Value>(&json).expect("json")
        };
        let script = "editorio.command({ title = 'T', run = function(e) e:insert('x') end })";
        let mut first = FFIBuffer {
            bytes: std::ptr::null_mut(),
            len: 0,
            capacity: 0,
        };
        let plugin = editorio_plugin_open(
            script.as_ptr(),
            script.len() as u64,
            std::ptr::null(),
            0,
            1000,
            &mut first,
        );
        assert!(!plugin.is_null());
        assert_eq!(read(first)["commands"][0]["title"], "T");
        let call = |request: &str, text: &str| {
            read(editorio_plugin_call(
                plugin,
                request.as_ptr(),
                request.len() as u64,
                text.as_ptr(),
                text.len() as u64,
            ))
        };
        let request = r#"{"kind":"command","index":0,"document":{"selections":[[3,0]],"fileName":"a","language":"b"}}"#;
        let reply = call(request, "a\0b");
        assert_eq!(
            reply["edit"],
            serde_json::json!({ "start": 3, "length": 0, "text": "x" })
        );
        assert_eq!(call("{", "")["error"], "the request is not valid");
        assert_eq!(
            call(r#"{"kind":"answer","call":7,"answer":"cancel"}"#, "")["error"],
            serde_json::Value::Null
        );
        assert_eq!(
            call(r#"{"kind":"answer","call":7,"answer":{"choice":1}}"#, "")["error"],
            serde_json::Value::Null
        );
        editorio_plugin_close(plugin);
        editorio_plugin_close(std::ptr::null_mut());
        assert_eq!(
            read(editorio_plugin_call(
                std::ptr::null(),
                std::ptr::null(),
                0,
                std::ptr::null(),
                0
            ))["error"],
            "the plugin is closed"
        );
    }
}

#[test]
fn work_in_rust_stops_at_the_limits_too() {
    let try_out = |body: &str| {
        let script =
            format!("editorio.command({{ title = 'T', run = function(editor) {body} end }})");
        let (engine, _) = Engine::start(&script, "", Duration::from_millis(500));
        let begin = Instant::now();
        let reply = engine.expect("a plugin").handle(
            Request::Command {
                index: 0,
                document: document(&[(0, 1), (2, 3)]),
            },
            "a b".into(),
        );
        (reply, begin.elapsed())
    };
    // A search for each of 400,000 matches, and each one runs to the end of the text.
    for call in [
        "regex.count(s, p)",
        "regex.all(s, p)",
        "regex.replace(s, p, 'x')",
        "regex.replace(s, p, function() return 'x' end)",
        "pcall(regex.count, s, p) while true do pcall(regex.count, s, p) end",
        "string.find(string.rep('a', 200000), string.rep('a*', 30) .. 'b')",
        "string.gsub(s, string.rep('.-', 20) .. 'b', '')",
    ] {
        let (reply, time) = try_out(&format!(
            "local s, p = string.rep('A', 400000), '.*[^A-Z]|[A-Z]' {call}"
        ));
        assert!(reply.timed_out, "{call}");
        assert!(time < Duration::from_secs(5), "{call} took {time:?}");
    }
    for call in [
        "regex.replace(string.rep('a', 600), '.', m)",
        "regex.replace(m, '.+', string.rep('$0', 100000))",
        "regex.replace(string.rep('a', 600), '.', function() return m end)",
        "editor:select_all({{from = 1, to = 1}, {from = 3, to = 3}}) editor:replace_selections(m .. string.rep(m, 40))",
        "editor:insert(string.rep(m, 40))",
    ] {
        let (reply, _) = try_out(&format!("local m = string.rep('b', 1000000) {call}"));
        let error = reply.error.unwrap_or_default();
        assert!(error.contains("larger than 64 MB"), "{call}: {error}");
    }
}

#[test]
fn a_search_that_nothing_can_stop_loses_the_plugin() {
    let script = "local text = {}\n\
        for i = 1, 300000 do text[i] = math.random() < 0.5 and 'a' or 'b' end\n\
        text = table.concat(text)\n\
        editorio.command({ title = 'T', run = function() regex.find(text, '[ab]*a[ab]{9000}c') end })";
    let (engine, reply) = Engine::start(script, "", Duration::from_secs(1));
    let mut engine = engine.unwrap_or_else(|| panic!("{:?}", reply.error));
    let command = || Request::Command {
        index: 0,
        document: document(&[(0, 0)]),
    };
    let begin = Instant::now();
    assert!(engine.handle(command(), String::new()).timed_out);
    assert!(engine.handle(command(), String::new()).error.is_some());
    drop(engine);
    assert!(
        begin.elapsed() < Duration::from_secs(6),
        "{:?}",
        begin.elapsed()
    );
}

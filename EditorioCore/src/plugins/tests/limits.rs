// EditorioCore — no script gets past the limits

use super::*;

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

#[test]
fn work_in_rust_stops_at_the_limits_too() {
    let try_out = |limit: u64, body: &str| {
        let script =
            format!("editorio.command({{ title = 'T', run = function(editor) {body} end }})");
        let (engine, _) = Engine::start(&script, "", Duration::from_millis(limit));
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
        let (reply, time) = try_out(
            500,
            &format!("local s, p = string.rep('A', 400000), '.*[^A-Z]|[A-Z]' {call}"),
        );
        assert!(reply.timed_out, "{call}");
        assert!(time < Duration::from_secs(5), "{call} took {time:?}");
    }
    for call in [
        "regex.replace(string.rep('a', 600), '.', m)",
        "regex.replace(m, '.+', string.rep('$0', 100000))",
        "regex.replace(string.rep('a', 600), '.', function() return m end)",
        "editor:select_all({{from = 1, to = 1}, {from = 3, to = 3}}) editor:replace_selections(m .. string.rep(m, 40))",
        "editor:insert(string.rep(m, 40))",
        "local t = table.create(20000, m) editor:change_lines(function() return t end)",
        "text.sort(table.create(20000, m))",
    ] {
        let (reply, _) = try_out(30_000, &format!("local m = string.rep('b', 1000000) {call}"));
        let error = reply.error.unwrap_or_default();
        assert!(error.contains("larger than 64 MB"), "{call}: {error}");
    }
}

#[test]
fn one_text_named_many_times_is_not_copied_without_end() {
    let shared =
        "local m = string.rep('b', 1000000) local t = m for i = 1, 30 do t = { t, t, t, t } end";
    for value in ["table.create(20000, m)", "t", "{ [m] = m }"] {
        let begin = Instant::now();
        let error = start_error(&format!("{shared} editorio.storage.set('t', {value})"));
        assert!(error.contains("at most 1 MB"), "{value}: {error}");
        assert!(begin.elapsed() < Duration::from_secs(2), "{value}");
    }
    let many = "editor:select_all({}) editorio.choose('x', table.create(5000000, 'b'))";
    let error = run(many, "a", &[(0, 0)]).error.expect("error");
    assert!(error.contains("10,000 options"), "{error}");
    let (_, reply) = Engine::start(
        "for i = 1, 200 do
           editorio.command({ title = i .. string.rep('x', 10000000), shortcut = string.rep('y', 10000000), run = print })
         end",
        "",
        Duration::from_secs(60),
    );
    assert_eq!(reply.commands.len(), 200, "{:?}", reply.error);
    assert!(reply
        .commands
        .iter()
        .all(|c| c.title.chars().count() <= 301));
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

// EditorioCore — `regex` for plugins

use super::*;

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
fn many_large_patterns_work_and_do_not_pile_up() {
    let (_, reply) = start(
        r#"local hits = 0
           for size = 60, 90 do hits += regex.count(string.rep("a", size), "\\w{" .. size .. "}") end
           print(hits, (pcall(regex.count, "a", "\\w{5000}")))"#,
    );
    assert_eq!(reply.effects.log, ["31 false"]);
}

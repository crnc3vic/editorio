// Runs the core over every file in test-files/ (see test-files/README.md).
//
// The parser must end in time, never panic, and give byte offsets that lie in the
// file and on character borders. Files over 200 KB are not in git: make them with
// `python3 test-files/generate.py`. A file that is missing is skipped and named.

use editorio_core::document::DocumentError;
use editorio_core::viewport::{query_preview_viewport, query_source_viewport};
use editorio_core::{
    parse_and_serialize, parse_events_for_range, BlockIndex, Document, HighlightSpan, Highlighter,
    ViewportQuery,
};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{channel, RecvTimeoutError};
use std::time::Duration;

/// Slow enough for a debug build on a busy CI machine, quick enough to catch a parser that hangs.
const TIME_PER_FILE: Duration = Duration::from_secs(30);
const TIME_PER_MB: Duration = Duration::from_secs(4);

const MB: usize = 1 << 20;
/// The app has no preview above this size, so it never parses such a file as a whole.
const PREVIEW_LIMIT: usize = 10 * MB;
/// The app colours a large file part by part.
const PART: usize = 100_000;

struct TestFile {
    name: String,
    path: PathBuf,
    /// "text", "damaged" or "refused".
    opens: String,
    utf8: bool,
}

fn manifest() -> Vec<TestFile> {
    let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("../test-files");
    let text = std::fs::read_to_string(folder.join("manifest.json")).expect("manifest.json");
    let json: serde_json::Value = serde_json::from_str(&text).expect("valid manifest.json");
    let field = |file: &serde_json::Value, key: &str| file[key].as_str().expect(key).to_string();
    let rows = json["files"].as_array().expect("files");
    let files: Vec<TestFile> = rows
        .iter()
        .map(|file| TestFile {
            path: folder.join(field(file, "path")),
            name: field(file, "path"),
            opens: field(file, "opens"),
            utf8: field(file, "charset") == "utf-8",
        })
        .collect();

    for (file, row) in files.iter().zip(rows) {
        if row["git"] == true {
            assert!(file.path.exists(), "{:?} must be in git", file.name);
        } else if !file.path.exists() {
            eprintln!(
                "SKIP {:?}: run python3 test-files/generate.py to make it",
                file.name
            );
        }
    }
    files.into_iter().filter(|f| f.path.exists()).collect()
}

type Check = fn(&TestFile, &[u8]) -> Result<(), String>;

/// Runs `check` on each file in a thread of its own, and reports every file that fails or takes too long.
fn on_each_file(check: Check) {
    on_files(manifest(), check);
}

fn on_files(files: Vec<TestFile>, check: Check) {
    let mut faults = Vec::new();
    for file in files {
        let bytes = std::fs::read(&file.path).expect("readable file");
        let limit = TIME_PER_FILE + TIME_PER_MB * (bytes.len() / MB) as u32;
        let name = file.name.clone();
        let (send, receive) = channel();
        // Not joined after a timeout: a thread that hangs cannot be stopped, and the test ends anyway.
        std::thread::spawn(move || send.send(check(&file, &bytes)));
        match receive.recv_timeout(limit) {
            Ok(Ok(())) => {}
            Ok(Err(fault)) => faults.push(format!("{name:?}: {fault}")),
            Err(RecvTimeoutError::Disconnected) => faults.push(format!("{name:?}: panic")),
            Err(RecvTimeoutError::Timeout) => {
                faults.push(format!("{name:?}: not ready after {limit:?}"))
            }
        }
    }
    assert!(faults.is_empty(), "\n{}", faults.join("\n"));
}

/// The start and the end of a text: all of it when it is short.
fn parts(source: &str) -> Vec<(usize, usize)> {
    if source.len() <= 2 * PART {
        return vec![(0, source.len())];
    }
    vec![(0, PART), (source.len() - PART, source.len())]
}

fn check_range(source: &str, start: usize, end: usize, what: &str) -> Result<(), String> {
    if start > end || source.get(start..end).is_none() {
        return Err(format!(
            "{what} {start}..{end} is not valid in {} bytes",
            source.len()
        ));
    }
    Ok(())
}

fn check_spans(source: &str, spans: &[HighlightSpan]) -> Result<(), String> {
    let mut last_end = 0;
    for span in spans {
        check_range(source, span.byte_start, span.byte_end, "highlight")?;
        if span.byte_start < last_end {
            return Err(format!(
                "highlight at {} starts before {last_end}",
                span.byte_start
            ));
        }
        last_end = span.byte_end;
    }
    Ok(())
}

/// The block index takes minutes on this file: see `block_index_ends_on_lines_that_end_in_cr`.
const SLOW: &str = "limits/mapped-cr.md";

fn check_parser(_: &TestFile, bytes: &[u8]) -> Result<(), String> {
    let source = String::from_utf8_lossy(bytes);
    let index = BlockIndex::build(&source);
    let mut last = 0;
    for block in index.entries() {
        check_range(
            &source,
            block.byte_offset,
            block.byte_offset + block.byte_len,
            "block",
        )?;
        if block.byte_offset < last {
            return Err(format!("block at {} comes after {last}", block.byte_offset));
        }
        last = block.byte_offset;
    }
    if source.len() <= PREVIEW_LIMIT {
        parse_events_for_range(&source);
        if parse_and_serialize(&source).is_empty() {
            return Err("no tree".to_string());
        }
    }
    Ok(())
}

#[test]
fn parser_ends_and_gives_valid_offsets() {
    let files = manifest().into_iter().filter(|f| f.name != SLOW).collect();
    on_files(files, check_parser);
}

#[test]
#[ignore = "fault: the time for the block index grows with the square of the size when lines end in CR alone"]
fn block_index_ends_on_lines_that_end_in_cr() {
    let files = manifest().into_iter().filter(|f| f.name == SLOW).collect();
    on_files(files, check_parser);
}

#[test]
fn highlights_have_valid_offsets() {
    on_each_file(|_, bytes| {
        let source = String::from_utf8_lossy(bytes);
        let highlighter = Highlighter::new();
        for (start, end) in parts(&source) {
            check_spans(
                &source,
                &highlighter.highlight_range(&source, start, end, Some("markdown")),
            )?;
        }
        Ok(())
    });
}

#[test]
fn document_holds_all_of_the_text() {
    on_each_file(|file, bytes| {
        let source = match (Document::open(&file.path), std::str::from_utf8(bytes)) {
            (Ok(document), Ok(source)) => {
                if document.byte_len() != source.len() {
                    return Err(format!("{} bytes long", document.byte_len()));
                }
                if document.text_in_byte_range(0, source.len()).ok().as_deref() != Some(source) {
                    return Err("text is not the text of the file".to_string());
                }
                for (start, end) in parts(source) {
                    for offset in (start..end).step_by(997) {
                        let line = document.byte_to_line(offset);
                        let line_start = document.line_to_byte(line);
                        if line_start > offset || document.byte_to_line(line_start) != line {
                            return Err(format!(
                                "byte {offset} is in line {line}, which starts at {line_start}"
                            ));
                        }
                    }
                }
                return Ok(());
            }
            (Err(DocumentError::Utf8Error(_)), Err(_)) => return Ok(()),
            (Ok(_), Err(_)) => "opens, but is not UTF-8",
            (Err(_), _) => "does not open",
        };
        Err(source.to_string())
    });
}

fn check_source_viewport(
    document: &Document,
    source: &str,
    start: usize,
    end: usize,
) -> Result<(), String> {
    let query = ViewportQuery::new(start, end).with_overscan(0);
    let part = query_source_viewport(document, &query);
    let from = part.offset_in_document;
    if source.get(from..from + part.text.len()) != Some(part.text.as_str()) {
        return Err(format!(
            "the text for {start}..{end} is not at its offset {from}"
        ));
    }
    check_spans(&part.text, &part.highlights)
}

#[test]
fn viewports_have_valid_offsets() {
    let files = manifest().into_iter().filter(|f| f.name != SLOW).collect();
    on_files(files, |file, bytes| {
        let Ok(source) = std::str::from_utf8(bytes) else {
            return Ok(());
        };
        let document = Document::open(&file.path).map_err(|e| e.to_string())?;
        document.build_block_index();
        for (start, end) in parts(source) {
            let start = (start..=end)
                .find(|i| source.is_char_boundary(*i))
                .unwrap_or(end);
            check_source_viewport(&document, source, start, end)?;
            for block in query_preview_viewport(&document, &ViewportQuery::new(start, end)).blocks {
                let from = block.entry.byte_offset;
                if source.get(from..from + block.entry.byte_len) != Some(block.source.as_str()) {
                    return Err(format!("the text of the block at {from} is not its source"));
                }
            }
        }
        Ok(())
    });
}

#[test]
#[ignore = "fault: a source viewport that starts inside a character reports an offset inside that character"]
fn viewport_that_starts_inside_a_character_has_a_valid_offset() {
    let files = manifest()
        .into_iter()
        .filter(|f| f.name == "writing-systems/japanese.md")
        .collect();
    on_files(files, |file, bytes| {
        let source = std::str::from_utf8(bytes).map_err(|e| e.to_string())?;
        let document = Document::open(&file.path).map_err(|e| e.to_string())?;
        (0..8).try_for_each(|start| check_source_viewport(&document, source, start, source.len()))
    });
}

#[test]
fn manifest_says_what_is_utf8() {
    on_each_file(|file, bytes| {
        let valid = std::str::from_utf8(bytes).is_ok();
        match (file.opens.as_str(), file.utf8, valid) {
            ("text", true, false) => Err("is not valid UTF-8".to_string()),
            ("damaged", true, true) => Err("is not damaged".to_string()),
            _ => Ok(()),
        }
    });
}

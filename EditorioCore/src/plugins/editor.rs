// EditorioCore — the document as a plugin sees it
//
// A copy of the text plus its selections, in bytes. Lua counts from 1 and includes
// the last byte; `api` converts, so the ranges that `string.find` returns fit as they are.

use std::ops::Range;

/// The replacement that turns the original text into the result, in UTF-16 units.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize)]
pub struct Edit {
    pub start: usize,
    pub length: usize,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct EditorState {
    original: String,
    pub text: String,
    /// Sorted, never overlapping, never empty as a list, always on character boundaries.
    selections: Vec<Range<usize>>,
    pub writable: bool,
    changed: bool,
}

impl EditorState {
    /// `selections` are UTF-16 `[start, length]` pairs, as AppKit counts them.
    pub fn new(text: String, selections: &[(usize, usize)], writable: bool) -> Self {
        let mut points: Vec<usize> = selections
            .iter()
            .flat_map(|&(start, length)| [start, start.saturating_add(length)])
            .collect();
        points.sort_unstable();
        points.dedup();
        let bytes = utf16_to_bytes(&text, &points);
        let at = |point: usize| points.binary_search(&point).map_or(0, |i| bytes[i]);
        let ranges = selections
            .iter()
            .map(|&(start, length)| at(start)..at(start.saturating_add(length)))
            .collect();
        let mut state = EditorState {
            original: text.clone(),
            text,
            selections: Vec::new(),
            writable,
            changed: false,
        };
        state.select(ranges);
        state
    }

    pub fn selections(&self) -> &[Range<usize>] {
        &self.selections
    }

    /// Takes any ranges and keeps the promise on `selections`.
    pub fn select(&mut self, ranges: Vec<Range<usize>>) {
        let mut clean: Vec<Range<usize>> = ranges
            .into_iter()
            .map(|r| {
                let start = self.snap(r.start);
                start..self.snap(r.end).max(start)
            })
            .collect();
        clean.sort_unstable_by_key(|r| (r.start, r.end));
        let mut merged: Vec<Range<usize>> = Vec::with_capacity(clean.len().max(1));
        for range in clean {
            match merged.last_mut() {
                Some(last) if range.start < last.end || range == *last => {
                    last.end = last.end.max(range.end)
                }
                _ => merged.push(range),
            }
        }
        if merged.is_empty() {
            merged.push(0..0);
        }
        self.selections = merged;
    }

    /// The nearest character boundary at or before `index`.
    pub fn snap(&self, index: usize) -> usize {
        let mut index = index.min(self.text.len());
        while !self.text.is_char_boundary(index) {
            index -= 1;
        }
        index
    }

    pub fn replace(&mut self, range: Range<usize>, with: &str) {
        let start = self.snap(range.start);
        let end = self.snap(range.end).max(start);
        self.text.replace_range(start..end, with);
        self.changed = true;
        let (removed, added) = (end - start, with.len());
        let moved = |point: usize| {
            if point <= start {
                point
            } else if point >= end {
                point - removed + added
            } else {
                start + added
            }
        };
        let ranges = self
            .selections
            .iter()
            .map(|r| moved(r.start)..moved(r.end))
            .collect();
        self.select(ranges);
    }

    pub fn set_text(&mut self, text: String) {
        let ranges = self.selections.clone();
        self.text = text;
        self.changed = true;
        self.select(ranges);
    }

    /// Replaces every selection at once. In linear time, so ten thousand cursors stay fast.
    pub fn replace_selections(&mut self, with: &[String], caret_after: bool) {
        let added: usize = with.iter().map(String::len).sum();
        let mut result = String::with_capacity(self.text.len() + added);
        let mut selections = Vec::with_capacity(self.selections.len());
        let mut last = 0;
        for (range, value) in self.selections.iter().zip(with) {
            result.push_str(&self.text[last..range.start]);
            let start = result.len();
            result.push_str(value);
            selections.push(if caret_after { result.len() } else { start }..result.len());
            last = range.end;
        }
        result.push_str(&self.text[last..]);
        self.text = result;
        self.changed = true;
        self.select(selections);
    }

    /// The whole lines that the selections touch; the whole text when nothing is selected.
    pub fn line_blocks(&self) -> Vec<Range<usize>> {
        if self.selections.iter().all(|r| r.is_empty()) {
            let all = 0..self.text.len();
            return vec![all];
        }
        let mut blocks: Vec<Range<usize>> = Vec::new();
        for range in &self.selections {
            let start = self.text[..range.start].rfind('\n').map_or(0, |i| i + 1);
            // A selection that ends right after a newline does not touch the next line.
            let probe = if range.end > range.start && self.text[..range.end].ends_with('\n') {
                range.end - 1
            } else {
                range.end
            };
            let end = self.text[probe..]
                .find('\n')
                .map_or(self.text.len(), |i| probe + i);
            match blocks.last_mut() {
                Some(last) if start <= last.end => last.end = last.end.max(end),
                _ => blocks.push(start..end),
            }
        }
        blocks
    }

    /// Nil when the text is what it was.
    pub fn edit(&self) -> Option<Edit> {
        if !self.changed || self.text == self.original {
            return None;
        }
        let (old, new) = (self.original.as_bytes(), self.text.as_bytes());
        let shared = old.len().min(new.len());
        let mut head = old.iter().zip(new).take_while(|(a, b)| a == b).count();
        let mut tail = old
            .iter()
            .rev()
            .zip(new.iter().rev())
            .take(shared - head)
            .take_while(|(a, b)| a == b)
            .count();
        let split = |text: &str, at: usize| {
            !text.is_char_boundary(at)
                || (at > 0
                    && text.as_bytes()[at - 1] == b'\r'
                    && text.as_bytes().get(at) == Some(&b'\n'))
        };
        while split(&self.original, head) || split(&self.text, head) {
            head -= 1;
        }
        while split(&self.original, old.len() - tail) || split(&self.text, new.len() - tail) {
            tail -= 1;
        }
        Some(Edit {
            start: utf16_len(&self.original[..head]),
            length: utf16_len(&self.original[head..old.len() - tail]),
            text: self.text[head..new.len() - tail].to_string(),
        })
    }

    /// UTF-16 `[start, length]` pairs in the resulting text.
    pub fn selections_utf16(&self) -> Vec<(usize, usize)> {
        let mut result = Vec::with_capacity(self.selections.len());
        let (mut byte, mut unit) = (0, 0);
        for range in &self.selections {
            unit += utf16_len(&self.text[byte..range.start]);
            let length = utf16_len(&self.text[range.clone()]);
            result.push((unit, length));
            unit += length;
            byte = range.end;
        }
        result
    }
}

fn utf16_len(text: &str) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    text.chars().map(char::len_utf16).sum()
}

/// Byte offsets for ascending UTF-16 offsets. Past the end becomes the end; the middle of a
/// surrogate pair becomes the start of its character.
fn utf16_to_bytes(text: &str, points: &[usize]) -> Vec<usize> {
    if text.is_ascii() {
        return points.iter().map(|&p| p.min(text.len())).collect();
    }
    let mut result = Vec::with_capacity(points.len());
    let mut chars = text.char_indices();
    let mut current = chars.next();
    let mut unit = 0;
    for &point in points {
        while let Some((_, c)) = current {
            if unit + c.len_utf16() > point {
                break;
            }
            unit += c.len_utf16();
            current = chars.next();
        }
        result.push(current.map_or(text.len(), |(byte, _)| byte));
    }
    result
}

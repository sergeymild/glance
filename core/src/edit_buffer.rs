use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use similar::{capture_diff_slices_deadline, Algorithm, DiffOp};
use tree_sitter::{InputEdit, Parser, Point, Query, QueryCursor, StreamingIterator, Tree};

use crate::diff::split_lines;
use crate::markdown::{self, Parsed};
use crate::models::{SyntaxToken, TextRange, TokenKind};
use crate::syntax;

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineChangeKind {
    Added,
    Modified,
    Deleted,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct LineChange {
    pub line: u32,
    pub count: u32,
    pub kind: LineChangeKind,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct MdRun {
    pub range: TextRange,
    pub style: u32,
    pub token: Option<TokenKind>,
    pub pad: u32,
}

struct Md {
    parsed: Parsed,
    window: Option<(usize, usize, usize)>,
    unread: Vec<(usize, usize)>,
}

fn merged(mut ranges: Vec<(usize, usize)>) -> Vec<(usize, usize)> {
    ranges.sort_unstable();
    let mut out: Vec<(usize, usize)> = Vec::with_capacity(ranges.len());
    for (a, b) in ranges {
        match out.last_mut() {
            Some(last) if a <= last.1 => last.1 = last.1.max(b),
            _ => out.push((a, b)),
        }
    }
    out
}

#[derive(Clone, Copy)]
struct LineStart {
    byte: usize,
    unit: usize,
}

struct State {
    text: String,
    lines: Vec<LineStart>,
    tree: Option<Tree>,
    version: u64,
    log: Vec<(u64, InputEdit)>,
    query: Option<&'static Query>,
    kinds: Vec<Option<TokenKind>>,
    cursor: QueryCursor,
    base: String,
    md: Option<Md>,
}

#[derive(uniffi::Object)]
pub struct EditBuffer {
    state: Mutex<State>,
    parser: Mutex<Parser>,
}

fn utf16_len(text: &str) -> usize {
    if text.is_ascii() {
        text.len()
    } else {
        text.chars().map(char::len_utf16).sum()
    }
}

fn index_lines(text: &str) -> Vec<LineStart> {
    let mut lines = vec![LineStart { byte: 0, unit: 0 }];
    push_lines(&mut lines, text, 0, 0);
    lines
}

fn push_lines(lines: &mut Vec<LineStart>, text: &str, byte: usize, unit: usize) {
    if text.is_ascii() {
        for (i, b) in text.bytes().enumerate() {
            if b == b'\n' {
                lines.push(LineStart {
                    byte: byte + i + 1,
                    unit: unit + i + 1,
                });
            }
        }
        return;
    }
    let mut units = unit;
    for (i, c) in text.char_indices() {
        units += c.len_utf16();
        if c == '\n' {
            lines.push(LineStart {
                byte: byte + i + 1,
                unit: units,
            });
        }
    }
}

pub(crate) fn kinds_of(query: &Query) -> Vec<Option<TokenKind>> {
    query
        .capture_names()
        .iter()
        .map(|name| {
            let parts: Vec<&str> = name.split('.').collect();
            let mut best = None;
            let mut best_len = 0;
            for (known, kind) in syntax::NAMES {
                let known: Vec<&str> = known.split('.').collect();
                if known.iter().all(|p| parts.contains(p)) && known.len() > best_len {
                    best = Some(*kind);
                    best_len = known.len();
                }
            }
            best
        })
        .collect()
}

fn changed_ranges(old: &Tree, new: &Tree, text: &str, lines: &[LineStart]) -> Vec<TextRange> {
    let unit_of = |byte: usize| {
        let byte = byte.min(text.len());
        let line = lines[lines.partition_point(|l| l.byte <= byte) - 1];
        line.unit + utf16_len(&text[line.byte..byte])
    };
    old.changed_ranges(new)
        .filter_map(|r| {
            let a = unit_of(r.start_byte);
            let b = unit_of(r.end_byte);
            (b > a).then(|| TextRange {
                start: a as u32,
                length: (b - a) as u32,
            })
        })
        .collect()
}

fn normalized(text: String) -> String {
    let text = text.strip_prefix('\u{feff}').map(str::to_string).unwrap_or(text);
    if text.contains('\r') {
        text.replace("\r\n", "\n")
    } else {
        text
    }
}

impl State {
    fn line_of_unit(&self, unit: usize) -> usize {
        self.lines.partition_point(|l| l.unit <= unit) - 1
    }

    fn line_of_byte(&self, byte: usize) -> usize {
        self.lines.partition_point(|l| l.byte <= byte) - 1
    }

    fn byte_of(&self, unit: usize) -> usize {
        let line = self.lines[self.line_of_unit(unit)];
        let rest = &self.text[line.byte..];
        let mut units = line.unit;
        for (i, c) in rest.char_indices() {
            if units >= unit {
                return line.byte + i;
            }
            units += c.len_utf16();
        }
        self.text.len()
    }

    fn unit_of(&self, byte: usize) -> usize {
        let line = self.lines[self.line_of_byte(byte)];
        line.unit + utf16_len(&self.text[line.byte..byte])
    }

    fn ranges_of(&self, changed: Vec<(usize, usize)>) -> Vec<TextRange> {
        changed
            .into_iter()
            .map(|(a, b)| {
                let a = self.unit_of(a.min(self.text.len()));
                let b = self.unit_of(b.min(self.text.len()));
                TextRange {
                    start: a as u32,
                    length: (b - a) as u32,
                }
            })
            .collect()
    }

    fn point_of(&self, byte: usize) -> Point {
        let row = self.line_of_byte(byte);
        Point {
            row,
            column: byte - self.lines[row].byte,
        }
    }

    fn apply(&mut self, start: usize, length: usize, new_text: &str) -> TextRange {
        let start_byte = self.byte_of(start);
        let old_end_byte = self.byte_of(start + length);
        let start_position = self.point_of(start_byte);
        let old_end_position = self.point_of(old_end_byte);
        let first = start_position.row;
        let last = old_end_position.row;
        self.text.replace_range(start_byte..old_end_byte, new_text);
        let new_end_byte = start_byte + new_text.len();
        let byte_delta = new_end_byte as isize - old_end_byte as isize;
        let unit_delta = utf16_len(new_text) as isize - length as isize;
        let tail: Vec<LineStart> = self.lines[last + 1..]
            .iter()
            .map(|l| LineStart {
                byte: (l.byte as isize + byte_delta) as usize,
                unit: (l.unit as isize + unit_delta) as usize,
            })
            .collect();
        self.lines.truncate(first + 1);
        push_lines(&mut self.lines, new_text, start_byte, start);
        self.lines.extend(tail);
        let new_end_position = self.point_of(new_end_byte);
        let input = InputEdit {
            start_byte,
            old_end_byte,
            new_end_byte,
            start_position,
            old_end_position,
            new_end_position,
        };
        self.version += 1;
        if let Some(md) = self.md.as_mut() {
            md.unread = md
                .unread
                .iter()
                .map(|&(a, b)| {
                    if b <= start_byte {
                        (a, b)
                    } else if a >= old_end_byte {
                        ((a as isize + byte_delta) as usize, (b as isize + byte_delta) as usize)
                    } else {
                        let end = if b > old_end_byte { (b as isize + byte_delta) as usize } else { new_end_byte };
                        (a.min(start_byte), end.max(new_end_byte))
                    }
                })
                .collect();
            md.window = Some(match md.window {
                None => (start_byte, old_end_byte, new_end_byte),
                Some((lo, hi_old, hi_new)) => {
                    let end = hi_new.max(old_end_byte);
                    (
                        lo.min(start_byte),
                        hi_old + (end - hi_new),
                        (end as isize + byte_delta) as usize,
                    )
                }
            });
        }
        if let Some(tree) = self.tree.as_mut() {
            tree.edit(&input);
            self.log.push((self.version, input));
        }
        let from = self.lines[first].unit;
        let to = self
            .lines
            .get(new_end_position.row + 1)
            .map(|l| l.unit)
            .unwrap_or_else(|| self.unit_of(self.text.len()));
        TextRange {
            start: from as u32,
            length: (to - from) as u32,
        }
    }

    fn highlights(&mut self, start: usize, length: usize) -> Vec<SyntaxToken> {
        let (Some(query), Some(tree)) = (self.query, self.tree.as_ref()) else {
            return Vec::new();
        };
        let from = self.byte_of(start);
        let to = self.byte_of(start + length);
        if from >= to {
            return Vec::new();
        }
        let mut best: HashMap<usize, (usize, usize, usize, TokenKind)> = HashMap::new();
        self.cursor.set_byte_range(from..to);
        let mut captures = self
            .cursor
            .captures(query, tree.root_node(), self.text.as_bytes());
        while let Some((m, index)) = captures.next() {
            let capture = m.captures()[*index];
            let Some(kind) = self.kinds[capture.index as usize] else {
                continue;
            };
            let range = capture.node.byte_range();
            let a = range.start.max(from);
            let b = range.end.min(to);
            if a >= b {
                continue;
            }
            let entry = best.entry(capture.node.id()).or_insert((m.pattern_index, a, b, kind));
            if m.pattern_index >= entry.0 {
                *entry = (m.pattern_index, a, b, kind);
            }
        }
        let mut spans: Vec<(usize, usize, TokenKind)> = best.into_values().map(|v| (v.1, v.2, v.3)).collect();
        spans.sort_by(|x, y| x.0.cmp(&y.0).then(y.1.cmp(&x.1)));
        let mut paint: Vec<Option<TokenKind>> = vec![None; to - from];
        for (a, b, kind) in spans {
            for slot in &mut paint[a - from..b - from] {
                *slot = Some(kind);
            }
        }
        let mut tokens = Vec::new();
        let mut unit = self.unit_of(from);
        let mut run: Option<(usize, TokenKind)> = None;
        let close = |run: &mut Option<(usize, TokenKind)>, unit: usize, tokens: &mut Vec<SyntaxToken>| {
            if let Some((begin, kind)) = run.take() {
                tokens.push(SyntaxToken {
                    range: TextRange {
                        start: begin as u32,
                        length: (unit - begin) as u32,
                    },
                    kind,
                });
            }
        };
        for (i, c) in self.text[from..to].char_indices() {
            let kind = paint[i];
            if run.map(|r| Some(r.1)) != Some(kind) {
                close(&mut run, unit, &mut tokens);
                if let Some(kind) = kind {
                    run = Some((unit, kind));
                }
            }
            unit += c.len_utf16();
        }
        close(&mut run, unit, &mut tokens);
        tokens
    }
}

#[uniffi::export]
impl EditBuffer {
    #[uniffi::constructor]
    pub fn new(path: String, text: String) -> Arc<Self> {
        let mut parser = Parser::new();
        let config = syntax::config_for(&path);
        let query = config.map(|c| &c.query);
        if let Some(config) = config {
            let _ = parser.set_language(&config.language);
        }
        let kinds = query.map(kinds_of).unwrap_or_default();
        let lines = index_lines(&text);
        let tree = if query.is_some() {
            parser.parse(&text, None)
        } else {
            None
        };
        let state = State {
            text,
            lines,
            tree,
            version: 0,
            log: Vec::new(),
            query,
            kinds,
            cursor: QueryCursor::new(),
            base: String::new(),
            md: None,
        };
        Arc::new(EditBuffer {
            state: Mutex::new(state),
            parser: Mutex::new(parser),
        })
    }

    #[uniffi::constructor]
    pub fn markdown(text: String) -> Arc<Self> {
        let lines = index_lines(&text);
        let parsed = markdown::parse(&text);
        let state = State {
            text,
            lines,
            tree: None,
            version: 0,
            log: Vec::new(),
            query: None,
            kinds: Vec::new(),
            cursor: QueryCursor::new(),
            base: String::new(),
            md: Some(Md {
                parsed,
                window: None,
                unread: Vec::new(),
            }),
        };
        Arc::new(EditBuffer {
            state: Mutex::new(state),
            parser: Mutex::new(Parser::new()),
        })
    }

    pub fn markdown_runs(&self, start: u32, length: u32) -> Option<Vec<MdRun>> {
        let state = self.lock();
        let md = state.md.as_ref()?;
        if md.window.is_some() {
            return None;
        }
        let from = state.byte_of(start as usize);
        let to = state.byte_of((start + length) as usize);
        let runs = md.parsed.runs(&state.text, from, to);
        Some(
            runs.into_iter()
                .map(|r| {
                    let a = state.unit_of(r.start);
                    let b = state.unit_of(r.end);
                    MdRun {
                        range: TextRange {
                            start: a as u32,
                            length: (b - a) as u32,
                        },
                        style: r.style,
                        token: r.token,
                        pad: r.pad,
                    }
                })
                .collect(),
        )
    }

    pub fn markdown_link(&self, offset: u32) -> Option<String> {
        let state = self.lock();
        let md = state.md.as_ref()?;
        let at = state.byte_of(offset as usize);
        markdown::link_target(&state.text, at, &md.parsed, md.window.is_some())
    }

    pub fn markdown_heading_line(&self, anchor: String) -> Option<u32> {
        let state = self.lock();
        markdown::heading_line(&state.text, &anchor)
    }

    pub fn markdown_ack_dirty(&self) {
        if let Some(md) = self.lock().md.as_mut() {
            md.unread.clear();
        }
    }

    pub fn markdown_anchor(&self, offset: u32) -> u32 {
        let state = self.lock();
        let Some(md) = state.md.as_ref() else { return 0 };
        let mut limit = state.byte_of(offset as usize);
        if let Some((lo, _, _)) = md.window {
            limit = limit.min(lo);
        }
        let known = md.parsed.blocks.partition_point(|b| b.0 <= limit);
        let Some(block) = known.checked_sub(1).map(|i| md.parsed.blocks[i]) else { return 0 };
        let at = state.text[..block.0.min(state.text.len())].rfind('\n').map(|i| i + 1).unwrap_or(0);
        state.unit_of(at) as u32
    }

    pub fn edit(&self, start: u32, length: u32, text: String) -> Vec<TextRange> {
        let mut state = self.lock();
        let edited = state.apply(start as usize, length as usize, &text);
        state.log.clear();
        let old = state.tree.take();
        let new = self
            .parser
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .parse(&state.text, old.as_ref());
        let mut dirty = vec![edited];
        if let (Some(old), Some(new)) = (old.as_ref(), new.as_ref()) {
            dirty.extend(changed_ranges(old, new, &state.text, &state.lines));
        }
        state.tree = new;
        dirty
    }

    pub fn edit_deferred(&self, start: u32, length: u32, text: String) -> TextRange {
        self.lock().apply(start as usize, length as usize, &text)
    }

    pub fn reparse(&self) -> Option<Vec<TextRange>> {
        if self.lock().md.is_some() {
            return self.reparse_markdown();
        }
        let (text, lines, old, version) = {
            let state = self.lock();
            state.query?;
            (state.text.clone(), state.lines.clone(), state.tree.clone(), state.version)
        };
        let mut new = self
            .parser
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .parse(&text, old.as_ref())?;
        let mut state = self.lock();
        let dirty = old
            .as_ref()
            .map(|old| changed_ranges(old, &new, &text, &lines))
            .unwrap_or_default();
        let fresh = state.version == version;
        for (v, input) in &state.log {
            if *v > version {
                new.edit(input);
            }
        }
        state.log.retain(|(v, _)| *v > version);
        state.tree = Some(new);
        fresh.then_some(dirty)
    }

    pub fn highlights(&self, start: u32, length: u32) -> Vec<SyntaxToken> {
        self.lock().highlights(start as usize, length as usize)
    }

    pub fn line_count(&self) -> u32 {
        self.lock().lines.len() as u32
    }

    pub fn line_of(&self, offset: u32) -> u32 {
        self.lock().line_of_unit(offset as usize) as u32
    }

    pub fn line_start(&self, line: u32) -> u32 {
        let state = self.lock();
        state
            .lines
            .get(line as usize)
            .map(|l| l.unit as u32)
            .unwrap_or_else(|| utf16_len(&state.text) as u32)
    }

    pub fn text(&self) -> String {
        self.lock().text.clone()
    }

    pub fn set_base(&self, text: String) {
        self.lock().base = normalized(text);
    }

    pub fn changed_lines(&self) -> Vec<LineChange> {
        let (base, text) = {
            let state = self.lock();
            (state.base.clone(), state.text.clone())
        };
        let old = split_lines(&base);
        let new = split_lines(&text);
        let ops = capture_diff_slices_deadline(
            Algorithm::Myers,
            &old,
            &new,
            Some(Instant::now() + Duration::from_millis(200)),
        );
        let mut out = Vec::new();
        for op in ops {
            match op {
                DiffOp::Equal { .. } => {}
                DiffOp::Insert {
                    new_index, new_len, ..
                } => out.push(LineChange {
                    line: new_index as u32,
                    count: new_len as u32,
                    kind: LineChangeKind::Added,
                }),
                DiffOp::Delete { new_index, .. } => out.push(LineChange {
                    line: new_index as u32,
                    count: 0,
                    kind: LineChangeKind::Deleted,
                }),
                DiffOp::Replace {
                    new_index, new_len, ..
                } => out.push(LineChange {
                    line: new_index as u32,
                    count: new_len as u32,
                    kind: LineChangeKind::Modified,
                }),
            }
        }
        out
    }
}

impl EditBuffer {
    fn reparse_markdown(&self) -> Option<Vec<TextRange>> {
        let (text, version, window) = {
            let mut guard = self.lock();
            let state = &mut *guard;
            let md = state.md.as_mut()?;
            let Some(window) = md.window else {
                let unread = md.unread.clone();
                return Some(state.ranges_of(unread));
            };
            if let Some(changed) = md.parsed.patch(&state.text, window) {
                md.window = None;
                md.unread.extend(changed);
                md.unread = merged(std::mem::take(&mut md.unread));
                let unread = md.unread.clone();
                return Some(state.ranges_of(unread));
            }
            (state.text.clone(), state.version, window)
        };
        let parsed = markdown::parse(&text);
        let mut state = self.lock();
        if state.version != version {
            return None;
        }
        let md = state.md.as_mut()?;
        let changed = markdown::changed_marks(&md.parsed.marks, &parsed.marks, window);
        md.parsed = parsed;
        md.window = None;
        md.unread.extend(changed);
        md.unread = merged(std::mem::take(&mut md.unread));
        let unread = md.unread.clone();
        Some(state.ranges_of(unread))
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fresh(path: &str, text: &str, start: u32, length: u32) -> Vec<SyntaxToken> {
        EditBuffer::new(path.into(), text.into()).highlights(start, length)
    }

    #[test]
    fn incremental_matches_fresh() {
        let text = "const a = 1\n// note é\nfunction f(x: string) { return `t ${x}` }\n";
        let buffer = EditBuffer::new("a.ts".into(), text.into());
        buffer.edit(6, 1, "bb".into());
        buffer.edit(12, 0, "let q = \"s\"\n".into());
        buffer.edit(30, 3, "".into());
        let now = buffer.text();
        let units = now.encode_utf16().count() as u32;
        assert_eq!(buffer.highlights(0, units), fresh("a.ts", &now, 0, units));
        assert_eq!(buffer.highlights(5, 20), fresh("a.ts", &now, 5, 20));
        assert_eq!(buffer.line_count(), now.split('\n').count() as u32);
    }

    fn per_unit(text: &str, tokens: &[(usize, usize, TokenKind)]) -> Vec<Option<TokenKind>> {
        let mut out = vec![None; text.encode_utf16().count()];
        for &(start, length, kind) in tokens {
            for slot in &mut out[start..start + length] {
                *slot = Some(kind);
            }
        }
        for (i, u) in text.encode_utf16().enumerate() {
            if u == b'\n' as u16 {
                out[i] = None;
            }
        }
        out
    }

    #[test]
    fn same_as_highlighter() {
        let samples = [
            ("a.ts", "export function handler1(input: string, count: number): Promise<Result> {\n  const value1: Record<string, number> = { key: 1, other: \"text 1\" }\n  // step 2 of the pipeline\n  return await service.run(input, value1, `template ${count}`)\n}\nconst X_Y = this.a?.b ?? null; let r = /ab+c/g; class A extends B { #p = 1; get q() { return super.q } }\n"),
            ("a.swift", "import AppKit\n@MainActor\nfinal class A: NSView {\n  private let x = 1 // c\n  func f(_ y: Int) async throws -> String { \"\\(y)\" }\n}\n"),
            ("a.rs", "use std::fmt;\n#[derive(Debug)]\npub struct S<'a> { x: &'a str }\nfn main() { let v = vec![1, 2]; println!(\"{}\", v.len()); }\n"),
        ];
        for (path, text) in samples {
            let units = text.encode_utf16().count() as u32;
            let ours: Vec<_> = fresh(path, text, 0, units)
                .iter()
                .map(|t| (t.range.start as usize, t.range.length as usize, t.kind))
                .collect();
            let lines = syntax::highlight(path, text).unwrap();
            let mut theirs = Vec::new();
            let mut offset = 0;
            for (line, tokens) in text.split_inclusive('\n').zip(lines) {
                for t in tokens {
                    theirs.push((offset + t.range.start as usize, t.range.length as usize, t.kind));
                }
                offset += line.encode_utf16().count();
            }
            assert_eq!(per_unit(text, &ours), per_unit(text, &theirs), "{path}");
        }
    }

    #[test]
    fn deferred_matches_fresh() {
        let text = "const a = 1\n// note\nfunction f(x: string) { return `t ${x}` }\n";
        let buffer = EditBuffer::new("a.ts".into(), text.into());
        buffer.edit_deferred(6, 1, "bb".into());
        buffer.edit_deferred(12, 0, "/* ".into());
        assert!(buffer.reparse().is_some());
        buffer.edit_deferred(14, 3, "".into());
        let now = buffer.text();
        let units = now.encode_utf16().count() as u32;
        buffer.reparse();
        assert_eq!(buffer.highlights(0, units), fresh("a.ts", &now, 0, units));
    }

    #[test]
    fn deferred_series_matches_fresh() {
        let text = "import x from 'y'\n// café note\nexport function f(a: number) {\n  return `v ${a}` + \"s\"\n}\n";
        let buffer = EditBuffer::new("a.ts".into(), text.into());
        let edits: [(u32, u32, &str); 8] = [
            (0, 0, "/* "),
            (20, 0, " */"),
            (40, 2, "é\n"),
            (5, 3, ""),
            (12, 0, "\nconst q = 'x'\n"),
            (30, 6, "let"),
            (2, 0, "\""),
            (2, 1, ""),
        ];
        for (i, (start, length, inserted)) in edits.iter().enumerate() {
            buffer.edit_deferred(*start, *length, inserted.to_string());
            if i % 3 == 2 {
                buffer.reparse();
            }
        }
        buffer.reparse();
        let now = buffer.text();
        let units = now.encode_utf16().count() as u32;
        assert_eq!(buffer.highlights(0, units), fresh("a.ts", &now, 0, units));
        assert_eq!(buffer.line_count(), now.split('\n').count() as u32);
    }

    #[test]
    fn emoji_and_cjk_match_fresh() {
        let text = "const s = \"日本語 😀 text\"\n// 注释 👍🏽 note\nfunction f(x: string) { return `漢字 ${x} 🎉` }\n";
        let buffer = EditBuffer::new("a.ts".into(), text.into());
        let edits: [(u32, u32, &str); 6] = [
            (11, 0, "中文"),
            (16, 3, "🚀"),
            (25, 0, "/* 😀 "),
            (41, 0, " */"),
            (2, 0, "汉"),
            (2, 1, ""),
        ];
        for (i, (start, length, inserted)) in edits.iter().enumerate() {
            buffer.edit_deferred(*start, *length, inserted.to_string());
            if i % 2 == 1 {
                buffer.reparse();
            }
        }
        buffer.reparse();
        let now = buffer.text();
        let units = now.encode_utf16().count() as u32;
        assert_eq!(buffer.highlights(0, units), fresh("a.ts", &now, 0, units));
        assert_eq!(buffer.highlights(13, 30), fresh("a.ts", &now, 13, 30));
        assert_eq!(buffer.line_count(), now.split('\n').count() as u32);
    }

    #[test]
    fn changed_lines_does_not_hold_the_lock() {
        let mut text = String::new();
        for i in 0..20000 {
            text.push_str(&format!("line {i}\n"));
        }
        let buffer = EditBuffer::new("a.txt".into(), text.clone());
        buffer.set_base(text.replace("line 1", "LINE 1"));
        let shared = Arc::clone(&buffer);
        let worker = std::thread::spawn(move || shared.changed_lines());
        let mut waits = Vec::new();
        for _ in 0..200 {
            let t = Instant::now();
            buffer.edit_deferred(0, 0, "x".into());
            waits.push(t.elapsed());
        }
        worker.join().unwrap();
        waits.sort();
        assert!(waits[waits.len() - 1] < Duration::from_millis(20), "{:?}", waits.last());
    }

    #[test]
    fn plain_text_has_no_log() {
        let buffer = EditBuffer::new("notes.txt".into(), "a\nb".into());
        for _ in 0..10 {
            buffer.edit_deferred(0, 0, "x".into());
        }
        assert!(buffer.reparse().is_none());
        assert!(buffer.lock().log.is_empty());
        assert!(buffer.highlights(0, 3).is_empty());
    }

    #[test]
    fn base_ignores_crlf_and_bom() {
        let buffer = EditBuffer::new("a.txt".into(), "a\nb\n".into());
        buffer.set_base("\u{feff}a\r\nb\r\n".into());
        assert!(buffer.changed_lines().is_empty());
    }

    #[test]
    fn join_lines() {
        let buffer = EditBuffer::new("a.ts".into(), "a\nb\nc".into());
        buffer.edit(1, 1, "".into());
        assert_eq!(buffer.text(), "ab\nc");
        assert_eq!(buffer.line_count(), 2);
        assert_eq!(buffer.line_start(1), 3);
    }

    #[test]
    fn changes_vs_base() {
        let buffer = EditBuffer::new("a.ts".into(), "a\nb\nc\n".into());
        buffer.set_base("a\nb\nc\n".into());
        buffer.edit(2, 1, "B".into());
        buffer.edit(6, 0, "d\n".into());
        let changes = buffer.changed_lines();
        assert_eq!(changes.len(), 2);
        assert_eq!(changes[0].kind, LineChangeKind::Modified);
        assert_eq!(changes[1].kind, LineChangeKind::Added);
    }

    #[test]
    fn markdown_incremental_matches_fresh() {
        let text = "# Title\n\nSome **bold** and `code`.\n\n- [ ] task\n- item é\n\n```ts\nconst a = 1\n```\n";
        let buffer = EditBuffer::markdown(text.into());
        let edits: [(u32, u32, &str); 5] = [(9, 0, "x"), (0, 1, "##"), (40, 0, "\n```\n"), (20, 2, ""), (2, 0, "*")];
        for (start, length, inserted) in edits {
            buffer.edit_deferred(start, length, inserted.to_string());
            assert!(buffer.markdown_runs(0, 5).is_none());
            let dirty = buffer.reparse().unwrap();
            assert!(!dirty.is_empty());
            let now = buffer.text();
            let units = now.encode_utf16().count() as u32;
            assert_eq!(
                buffer.markdown_runs(0, units),
                EditBuffer::markdown(now.clone()).markdown_runs(0, units)
            );
        }
    }

    #[test]
    fn markdown_dirty_covers_fence() {
        let text = "a\n\nb **c**\n\nd *e*\n";
        let buffer = EditBuffer::markdown(text.into());
        buffer.edit_deferred(0, 0, "```\n".into());
        let dirty = buffer.reparse().unwrap();
        let end = dirty.iter().map(|r| r.start + r.length).max().unwrap();
        assert!(end as usize >= buffer.text().len() - 2, "{dirty:?}");
        buffer.markdown_ack_dirty();
        buffer.edit_deferred(14, 0, "x".into());
        let dirty = buffer.reparse().unwrap();
        assert!(dirty.iter().all(|r| r.start + r.length <= 20), "{dirty:?}");
    }

    #[test]
    fn markdown_unread_dirty_survives_until_acked() {
        let text = "a\n\nb **c**\n\nd *e*\n\nf `g`\n";
        let buffer = EditBuffer::markdown(text.into());
        buffer.edit_deferred(3, 0, "x".into());
        let first = buffer.reparse().unwrap();
        assert!(!first.is_empty());
        buffer.edit_deferred(0, 0, "yy\n".into());
        let second = buffer.reparse().unwrap();
        for r in &first {
            assert!(
                second.iter().any(|n| n.start <= r.start + 3 && n.start + n.length >= r.start + r.length + 3),
                "{first:?} -> {second:?}"
            );
        }
        buffer.markdown_ack_dirty();
        assert!(buffer.reparse().unwrap().is_empty());
    }

    #[test]
    fn markdown_heading_line_of_a_buffer() {
        let buffer = EditBuffer::markdown("# One\n\n## Two\n".into());
        assert_eq!(buffer.markdown_heading_line("two".into()), Some(3));
        buffer.edit_deferred(0, 0, "intro\n\n".into());
        assert_eq!(buffer.markdown_heading_line("two".into()), Some(5));
    }

    #[test]
    fn markdown_anchor_is_a_block_start() {
        let text = "# One\n\npara\n\n```\ncode\n\nmore\n```\n\nlast\n";
        let buffer = EditBuffer::markdown(text.into());
        assert_eq!(buffer.markdown_anchor(0), 0);
        assert_eq!(buffer.markdown_anchor(10), 7);
        assert_eq!(buffer.markdown_anchor(20), 13);
        assert_eq!(buffer.markdown_anchor(35), 33);
        buffer.edit_deferred(20, 0, "zz".into());
        assert_eq!(buffer.markdown_anchor(35), 13);
        buffer.reparse().unwrap();
        assert_eq!(buffer.markdown_anchor(37), 35);
    }

    fn markdown_doc(lines: usize) -> String {
        let mut text = String::new();
        let mut i = 0;
        while text.matches('\n').count() < lines {
            text.push_str(&format!(
                "## Section {i}\n\nPlain **bold** and *italic* with `code` and a [link](https://example.com/{i}) or [ref][r{i}].\nSecond line of the paragraph {i}.\n\n- bullet one\n- [ ] open task {i}\n  - nested [x] item\n1. numbered one\n2. numbered two\n\n> quoted text {i}\n> > nested quote\n\n```swift\nlet value{i} = {i}\nprint(value{i})\n```\n\n| Name | Value |\n| --- | --- |\n| a{i} | {i} |\n\n[r{i}]: https://example.com/ref/{i}\n\n"
            ));
            i += 1;
        }
        text
    }

    #[test]
    fn markdown_reparse_stays_local() {
        let mut medians = Vec::new();
        for lines in [200, 5_000, 50_000] {
            let text = markdown_doc(lines);
            let mut edit = Vec::new();
            for _ in 0..9 {
                let buffer = EditBuffer::markdown(text.clone());
                let line = buffer.line_count() / 2;
                let at = buffer.line_start(line);
                let span = buffer.line_start(line + 60) - at;
                let t = Instant::now();
                buffer.edit_deferred(at, 0, "x".into());
                let dirty = buffer.reparse().unwrap();
                edit.push(t.elapsed());
                assert!(dirty.iter().map(|r| r.length).sum::<u32>() < 200, "{lines}: {dirty:?}");
                assert!(!buffer.markdown_runs(at, span).unwrap().is_empty());
            }
            edit.sort();
            println!("{lines} lines: reparse {:?}", edit[4]);
            medians.push(edit[4]);
        }
        assert!(medians[2] < Duration::from_millis(30), "{medians:?}");
    }

    #[test]
    #[ignore]
    fn markdown_memory() {
        let text = markdown_doc(50_000);
        let footprint = || {
            let mut info: libc::rusage_info_v2 = unsafe { std::mem::zeroed() };
            unsafe {
                libc::proc_pid_rusage(
                    libc::getpid(),
                    libc::RUSAGE_INFO_V2,
                    &mut info as *mut _ as *mut libc::rusage_info_t,
                )
            };
            info.ri_phys_footprint / 1_048_576
        };
        let start = footprint();
        for _ in 0..20 {
            let n = pulldown_cmark::Parser::new_ext(&text, pulldown_cmark::Options::empty()).count();
            assert!(n > 0);
        }
        println!("pulldown x20: {start} -> {} MB", footprint());
        let buffer = EditBuffer::markdown(text);
        let at = buffer.line_start(25013);
        let start = footprint();
        for k in 0..20 {
            buffer.edit_deferred(at + k, 0, "x".into());
            buffer.reparse().unwrap();
        }
        println!("reparse x20: {start} -> {} MB", footprint());
    }

    #[test]
    #[ignore]
    fn huge_timing() {
        let mut text = String::new();
        for i in 0..20000 {
            let line = match i % 5 {
                0 => format!("export function handler{i}(input: string, count: number): Promise<Result> {{"),
                1 => format!("  const value{i}: Record<string, number> = {{ key: {i}, other: \"text {i}\" }}"),
                2 => format!("  // step {i} of the pipeline"),
                3 => format!("  return await service.run(input, value{}, `template ${{count}}`)", i - 2),
                _ => "}".to_string(),
            };
            text.push_str(&line);
            text.push('\n');
        }
        let t = Instant::now();
        let buffer = EditBuffer::new("huge.ts".into(), text.clone());
        println!("open {:?}", t.elapsed());
        buffer.set_base(text);
        let at = buffer.line_start(10000) + 25;
        let window = buffer.line_start(10030) - buffer.line_start(9970);
        let mut times = Vec::new();
        for k in 0..50 {
            let t = Instant::now();
            buffer.edit(at + k, 0, "x".into());
            let tokens = buffer.highlights(buffer.line_start(9970), window);
            times.push(t.elapsed());
            assert!(!tokens.is_empty());
        }
        times.sort();
        println!("edit+hl p50 {:?} p95 {:?}", times[25], times[47]);
        let t = Instant::now();
        let changes = buffer.changed_lines();
        println!("changed_lines {:?} {}", t.elapsed(), changes.len());
    }
}

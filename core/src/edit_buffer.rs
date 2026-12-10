use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use similar::{capture_diff_slices_deadline, Algorithm, DiffOp};
use tree_sitter::{InputEdit, Parser, Point, Query, QueryCursor, StreamingIterator, Tree};

use crate::diff::split_lines;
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

fn kinds_of(query: &Query) -> Vec<Option<TokenKind>> {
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
        };
        Arc::new(EditBuffer {
            state: Mutex::new(state),
            parser: Mutex::new(parser),
        })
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

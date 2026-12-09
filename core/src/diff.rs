use std::time::{Duration, Instant};

use similar::{capture_diff_slices_deadline, group_diff_ops, Algorithm, ChangeTag};

use crate::models::*;
use crate::syntax;

pub const LINE_DEADLINE: Duration = Duration::from_secs(1);
const WORD_DEADLINE: Duration = Duration::from_millis(50);
const WORD_BUDGET: Duration = Duration::from_millis(200);
const CONTEXT: usize = 3;
const FUNC_CONTEXT_MAX: usize = 80;
const TOKEN_MAX_DIFF_LINES: usize = 5000;
pub const MAX_DIFF_BYTES: u64 = 5 * 1024 * 1024;

pub fn is_binary(bytes: &[u8]) -> bool {
    bytes[..bytes.len().min(8000)].contains(&0)
}

pub fn too_large_diff(path: String, old_path: Option<String>) -> FileDiff {
    FileDiff {
        path,
        old_path,
        is_binary: true,
        too_large: true,
        old_line_count: 0,
        new_line_count: 0,
        hunks: Vec::new(),
    }
}

pub fn split_lines(text: &str) -> Vec<&str> {
    text.split_inclusive('\n').collect()
}

pub fn build_file_diff(
    path: String,
    old_path: Option<String>,
    old: &[u8],
    new: &[u8],
) -> FileDiff {
    build_file_diff_at(path, old_path, old, new, Instant::now())
}

fn build_file_diff_at(
    path: String,
    old_path: Option<String>,
    old: &[u8],
    new: &[u8],
    start: Instant,
) -> FileDiff {
    if is_binary(old) || is_binary(new) {
        return FileDiff {
            path,
            old_path,
            is_binary: true,
            too_large: false,
            old_line_count: 0,
            new_line_count: 0,
            hunks: Vec::new(),
        };
    }
    let old_text = String::from_utf8_lossy(old);
    let new_text = String::from_utf8_lossy(new);
    let old_lines = split_lines(&old_text);
    let new_lines = split_lines(&new_text);
    let ops = capture_diff_slices_deadline(
        Algorithm::Myers,
        &old_lines,
        &new_lines,
        Some(Instant::now() + LINE_DEADLINE),
    );
    let word_budget = start + WORD_BUDGET;
    let mut hunks = Vec::new();
    for group in group_diff_ops(ops, CONTEXT) {
        let (Some(first), Some(last)) = (group.first(), group.last()) else {
            continue;
        };
        let old_from = first.old_range().start;
        let old_to = last.old_range().end;
        let new_from = first.new_range().start;
        let new_to = last.new_range().end;
        let mut lines = Vec::new();
        for op in &group {
            for change in op.iter_changes(&old_lines, &new_lines) {
                let text = change.value().strip_suffix('\n').unwrap_or(change.value());
                let (kind, old_no, new_no) = match change.tag() {
                    ChangeTag::Equal => (
                        LineKind::Context,
                        change.old_index().map(|i| i as u32 + 1),
                        change.new_index().map(|i| i as u32 + 1),
                    ),
                    ChangeTag::Delete => (
                        LineKind::Removed,
                        change.old_index().map(|i| i as u32 + 1),
                        None,
                    ),
                    ChangeTag::Insert => (
                        LineKind::Added,
                        None,
                        change.new_index().map(|i| i as u32 + 1),
                    ),
                };
                let no_newline = !change.value().ends_with('\n');
                lines.push(DiffLine {
                    kind,
                    old_no,
                    new_no,
                    text: text.to_string(),
                    highlights: Vec::new(),
                    tokens: Vec::new(),
                    no_newline,
                });
            }
        }
        add_highlights(&mut lines, word_budget, Instant::now);
        let old_len = old_to - old_from;
        let new_len = new_to - new_from;
        let old_start = if old_len == 0 { old_from } else { old_from + 1 };
        let new_start = if new_len == 0 { new_from } else { new_from + 1 };
        let mut header = format!(
            "@@ -{} +{} @@",
            range(old_start, old_len),
            range(new_start, new_len)
        );
        if let Some(context) = function_context(&old_lines, old_from) {
            header.push(' ');
            header.push_str(&context);
        }
        hunks.push(Hunk {
            header,
            old_start: old_start as u32,
            old_lines: old_len as u32,
            new_start: new_start as u32,
            new_lines: new_len as u32,
            lines,
        });
    }
    add_tokens(&path, &mut hunks, &old_text, &new_text);
    FileDiff {
        path,
        old_path,
        is_binary: false,
        too_large: false,
        old_line_count: old_lines.len() as u32,
        new_line_count: new_lines.len() as u32,
        hunks,
    }
}

fn add_tokens(path: &str, hunks: &mut [Hunk], old_text: &str, new_text: &str) {
    let total: usize = hunks.iter().map(|h| h.lines.len()).sum();
    if total == 0 || total > TOKEN_MAX_DIFF_LINES || !syntax::supports(path) {
        return;
    }
    let all = || hunks.iter().flat_map(|h| h.lines.iter());
    let want_old = all().any(|l| l.kind == LineKind::Removed);
    let want_new = all().any(|l| l.kind != LineKind::Removed);
    let old = if want_old { syntax::highlight(path, old_text) } else { None };
    let new = if want_new { syntax::highlight(path, new_text) } else { None };
    for line in hunks.iter_mut().flat_map(|h| h.lines.iter_mut()) {
        let (side, number) = match line.kind {
            LineKind::Removed => (&old, line.old_no),
            _ => (&new, line.new_no),
        };
        let found = side
            .as_ref()
            .zip(number)
            .and_then(|(lines, n)| lines.get(n as usize - 1));
        if let Some(tokens) = found {
            line.tokens = tokens.clone();
        }
    }
}

fn range(start: usize, len: usize) -> String {
    if len == 1 {
        start.to_string()
    } else {
        format!("{start},{len}")
    }
}

fn function_context(old_lines: &[&str], before: usize) -> Option<String> {
    let line = old_lines[..before.min(old_lines.len())]
        .iter()
        .rev()
        .find(|line| {
            line.bytes()
                .next()
                .is_some_and(|b| b.is_ascii_alphabetic() || b == b'_' || b == b'$')
        })?;
    let mut text = line.trim_end();
    if text.len() > FUNC_CONTEXT_MAX {
        let mut end = FUNC_CONTEXT_MAX;
        while !text.is_char_boundary(end) {
            end -= 1;
        }
        text = text[..end].trim_end();
    }
    Some(text.to_string())
}

fn add_highlights(
    lines: &mut [DiffLine],
    budget: Instant,
    mut now: impl FnMut() -> Instant,
) {
    let mut i = 0;
    while i < lines.len() {
        if lines[i].kind != LineKind::Removed {
            i += 1;
            continue;
        }
        let removed_start = i;
        while i < lines.len() && lines[i].kind == LineKind::Removed {
            i += 1;
        }
        let added_start = i;
        while i < lines.len() && lines[i].kind == LineKind::Added {
            i += 1;
        }
        let pairs = (added_start - removed_start).min(i - added_start);
        for k in 0..pairs {
            if now() >= budget {
                return;
            }
            let (old_ranges, new_ranges) = word_ranges(
                &lines[removed_start + k].text,
                &lines[added_start + k].text,
                budget,
            );
            lines[removed_start + k].highlights = old_ranges;
            lines[added_start + k].highlights = new_ranges;
        }
    }
}

fn token_class(c: char) -> u8 {
    if c.is_alphanumeric() || c == '_' {
        1
    } else if c.is_whitespace() {
        2
    } else {
        3
    }
}

fn tokens(text: &str) -> Vec<(&str, u32)> {
    let mut out = Vec::new();
    let mut start = 0;
    let mut start_class = 0u8;
    let mut units = 0u32;
    let mut start_units = 0u32;
    for (index, c) in text.char_indices() {
        let class = token_class(c);
        if index > start && (class != start_class || class == 3) {
            out.push((&text[start..index], start_units));
            start = index;
            start_units = units;
        }
        start_class = class;
        units += c.len_utf16() as u32;
    }
    if start < text.len() {
        out.push((&text[start..], start_units));
    }
    out
}

fn utf16_len(text: &str) -> u32 {
    text.chars().map(|c| c.len_utf16() as u32).sum()
}

fn push_range(ranges: &mut Vec<TextRange>, start: u32, length: u32) {
    if length == 0 {
        return;
    }
    if let Some(last) = ranges.last_mut() {
        if last.start + last.length == start {
            last.length += length;
            return;
        }
    }
    ranges.push(TextRange { start, length });
}

fn word_ranges(old: &str, new: &str, budget: Instant) -> (Vec<TextRange>, Vec<TextRange>) {
    let old_tokens = tokens(old);
    let new_tokens = tokens(new);
    let old_words: Vec<&str> = old_tokens.iter().map(|t| t.0).collect();
    let new_words: Vec<&str> = new_tokens.iter().map(|t| t.0).collect();
    let mut old_marked = vec![true; old_words.len()];
    let mut new_marked = vec![true; new_words.len()];
    let ops = capture_diff_slices_deadline(
        Algorithm::Myers,
        &old_words,
        &new_words,
        Some((Instant::now() + WORD_DEADLINE).min(budget)),
    );
    for op in ops {
        if let similar::DiffOp::Equal {
            old_index,
            new_index,
            len,
        } = op
        {
            for k in 0..len {
                old_marked[old_index + k] = false;
                new_marked[new_index + k] = false;
            }
        }
    }
    let collect = |tokens: &[(&str, u32)], marked: &[bool]| {
        let mut ranges = Vec::new();
        for (token, flag) in tokens.iter().zip(marked) {
            if *flag {
                push_range(&mut ranges, token.1, utf16_len(token.0));
            }
        }
        ranges
    };
    (
        collect(&old_tokens, &old_marked),
        collect(&new_tokens, &new_marked),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pair() -> Vec<DiffLine> {
        let line = |kind, text: &str| DiffLine {
            kind,
            old_no: None,
            new_no: None,
            text: text.to_string(),
            highlights: Vec::new(),
            tokens: Vec::new(),
            no_newline: false,
        };
        vec![
            line(LineKind::Removed, "let value = first_name;"),
            line(LineKind::Added, "let value = second_name;"),
        ]
    }

    #[test]
    fn expired_deadline_leaves_no_highlights() {
        let mut lines = pair();
        add_highlights(
            &mut lines,
            Instant::now() - Duration::from_millis(1),
            Instant::now,
        );
        assert!(lines.iter().all(|l| l.highlights.is_empty()));
    }

    #[test]
    fn generous_deadline_adds_highlights() {
        let mut lines = pair();
        add_highlights(
            &mut lines,
            Instant::now() + Duration::from_secs(60),
            Instant::now,
        );
        assert!(lines.iter().all(|l| !l.highlights.is_empty()));
    }

    #[test]
    fn deadline_expiring_mid_block_keeps_earlier_pairs_only() {
        let line = |kind, text: &str| DiffLine {
            kind,
            old_no: None,
            new_no: None,
            text: text.to_string(),
            highlights: Vec::new(),
            tokens: Vec::new(),
            no_newline: false,
        };
        let mut lines = vec![
            line(LineKind::Removed, "let a = first_name;"),
            line(LineKind::Removed, "let b = first_name;"),
            line(LineKind::Removed, "let c = first_name;"),
            line(LineKind::Added, "let a = second_name;"),
            line(LineKind::Added, "let b = second_name;"),
            line(LineKind::Added, "let c = second_name;"),
        ];
        let start = Instant::now();
        let budget = start + Duration::from_millis(100);
        let mut calls = 0;
        add_highlights(&mut lines, budget, || {
            calls += 1;
            if calls < 2 {
                start
            } else {
                budget
            }
        });
        let marked: Vec<bool> = lines.iter().map(|l| !l.highlights.is_empty()).collect();
        assert_eq!(marked, [true, false, false, true, false, false]);
    }

    #[test]
    fn file_diff_uses_word_budget() {
        let old = b"let value = first_name;\n";
        let new = b"let value = second_name;\n";
        let highlighted = |start: Instant| {
            let diff = build_file_diff_at("f".into(), None, old, new, start);
            diff.hunks[0].lines.iter().all(|l| !l.highlights.is_empty())
        };
        let now = Instant::now();
        assert!(highlighted(now));
        assert!(!highlighted(now - WORD_BUDGET - Duration::from_millis(1)));
    }
}

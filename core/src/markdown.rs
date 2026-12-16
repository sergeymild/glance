use std::collections::HashMap;

use pulldown_cmark::{BrokenLink, CodeBlockKind, CowStr, Event, HeadingLevel, LinkType, Options, Parser as MdParser, Tag, TagEnd};
use tree_sitter::{Parser, QueryCursor, StreamingIterator};
use unicase::UniCase;

use crate::models::TokenKind;
use crate::syntax;

pub const STRONG: u32 = 1;
pub const EMPHASIS: u32 = 1 << 1;
pub const STRIKE: u32 = 1 << 2;
pub const CODE: u32 = 1 << 3;
pub const LINK: u32 = 1 << 4;
pub const URL: u32 = 1 << 5;
pub const HIDE: u32 = 1 << 6;
pub const MARKER: u32 = 1 << 7;
pub const GHOST: u32 = 1 << 8;
pub const BULLET: u32 = 1 << 9;
pub const TASK: u32 = 1 << 10;
pub const CHECKED: u32 = 1 << 11;
pub const DONE: u32 = 1 << 12;
pub const QUOTE: u32 = 1 << 13;
pub const CODE_BLOCK: u32 = 1 << 14;
pub const RULE: u32 = 1 << 15;
pub const TABLE: u32 = 1 << 16;
pub const TABLE_HEAD: u32 = 1 << 17;
pub const NUMBER: u32 = 1 << 18;
pub const HEADING_SHIFT: u32 = 20;
const FLAG_BITS: usize = 23;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Mark {
    pub start: usize,
    pub end: usize,
    pub style: u32,
    pub pad: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Fence {
    pub start: usize,
    pub end: usize,
    pub lang: String,
}

pub(crate) type Dests = HashMap<UniCase<String>, String>;

#[derive(Default, Debug, PartialEq, Eq)]
pub(crate) struct Defs {
    pub dests: Dests,
    pub spans: Vec<(usize, usize)>,
}

#[derive(Default, Debug)]
pub(crate) struct Parsed {
    pub marks: Vec<Mark>,
    pub reach: Vec<usize>,
    pub fences: Vec<Fence>,
    pub blocks: Vec<(usize, usize)>,
    pub defs: Defs,
}

pub(crate) struct Run {
    pub start: usize,
    pub end: usize,
    pub style: u32,
    pub token: Option<TokenKind>,
    pub pad: u32,
}

struct Builder<'a> {
    text: &'a str,
    marks: Vec<Mark>,
    fences: Vec<Fence>,
}

fn line_end(text: &str, at: usize) -> usize {
    text[at..].find('\n').map(|i| at + i).unwrap_or(text.len())
}

fn line_start(text: &str, at: usize) -> usize {
    text[..at].rfind('\n').map(|i| i + 1).unwrap_or(0)
}

fn lines_in(text: &str, start: usize, end: usize) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    let mut at = line_start(text, start);
    while at < end.max(at + 1) && at <= text.len() {
        let stop = line_end(text, at);
        out.push((at, stop));
        if stop >= text.len() || stop + 1 >= end {
            break;
        }
        at = stop + 1;
    }
    out
}

fn run_of(text: &str, at: usize, ch: u8) -> usize {
    text.as_bytes()[at..].iter().take_while(|b| **b == ch).count()
}

impl Builder<'_> {
    fn mark(&mut self, start: usize, end: usize, style: u32) {
        if end > start {
            self.marks.push(Mark {
                start,
                end,
                style,
                pad: 0,
            });
        }
    }

    fn delimited(&mut self, start: usize, end: usize, width: usize, style: u32) {
        let width = width.min((end - start) / 2);
        self.mark(start, start + width, HIDE);
        self.mark(end - width, end, HIDE);
        self.mark(start, end, style);
    }

    fn heading(&mut self, start: usize, end: usize, level: u32) {
        let text = self.text;
        let end = if text[..end].ends_with('\n') { end - 1 } else { end };
        let indent = text.as_bytes()[start..end].iter().take_while(|b| **b == b' ').count();
        let at = start + indent;
        let hashes = run_of(text, at, b'#');
        if hashes > 0 {
            let spaces = text.as_bytes()[at + hashes..end].iter().take_while(|b| **b == b' ').count();
            self.mark(start, at + hashes + spaces, MARKER);
        } else {
            let under = line_start(text, end.saturating_sub(1).max(start));
            self.mark(under, end, MARKER);
        }
        self.mark(start, end, level << HEADING_SHIFT);
    }

    fn quote(&mut self, start: usize, end: usize) {
        let text = self.text;
        for (a, b) in lines_in(text, start, end) {
            let bytes = text.as_bytes();
            let mut at = a;
            while at < b && bytes[at] == b' ' {
                at += 1;
            }
            if at < b && bytes[at] == b'>' {
                let mut stop = at + 1;
                while stop < b && (bytes[stop] == b'>' || bytes[stop] == b' ') {
                    stop += 1;
                }
                self.mark(a, stop, HIDE);
            }
            self.mark(a, b, QUOTE);
        }
    }

    fn item(&mut self, start: usize) {
        let text = self.text;
        let bytes = text.as_bytes();
        let Some(&first) = bytes.get(start) else { return };
        if matches!(first, b'-' | b'*' | b'+') {
            let rest = text[start + 1..].trim_start_matches([' ', '\t']);
            let task = rest.starts_with("[ ]") || rest.starts_with("[x]") || rest.starts_with("[X]");
            self.mark(start, start + 1, if task { GHOST } else { BULLET });
            return;
        }
        let digits = bytes[start..].iter().take_while(|b| b.is_ascii_digit()).count();
        if digits > 0 && matches!(bytes.get(start + digits), Some(b'.') | Some(b')')) {
            self.mark(start, start + digits + 1, MARKER | NUMBER);
        }
    }

    fn code_block(&mut self, start: usize, end: usize, lang: Option<String>) {
        let text = self.text;
        let lines = lines_in(text, start, end);
        let Some(&(first_a, first_b)) = lines.first() else { return };
        let mut content = (first_a, lines.last().map(|l| l.1).unwrap_or(first_b));
        if lang.is_some() {
            self.mark(first_a, first_b, MARKER);
            content.0 = (first_b + 1).min(text.len());
            if lines.len() > 1 {
                let (a, b) = lines[lines.len() - 1];
                let trimmed = text[a..b].trim_start();
                if trimmed.starts_with("```") || trimmed.starts_with("~~~") {
                    self.mark(a, b, MARKER);
                    content.1 = a.saturating_sub(1).max(content.0);
                }
            }
        }
        self.mark(first_a, lines.last().map(|l| l.1).unwrap_or(first_b), CODE_BLOCK);
        if let Some(lang) = lang.filter(|l| !l.is_empty()) {
            if content.1 > content.0 {
                self.fences.push(Fence {
                    start: content.0,
                    end: content.1,
                    lang,
                });
            }
        }
    }

    fn table(&mut self, start: usize, end: usize, head: Option<(usize, usize)>) {
        let text = self.text;
        let lines = lines_in(text, start, end);
        let mut rows: Vec<Vec<(usize, usize)>> = Vec::new();
        for &(a, b) in &lines {
            self.mark(a, b, TABLE);
            let bytes = text.as_bytes();
            let mut cells = Vec::new();
            let mut cell = a;
            let mut ticks = false;
            for i in a..b {
                match bytes[i] {
                    b'`' => ticks = !ticks,
                    b'|' if !ticks && (i == a || bytes[i - 1] != b'\\') => {
                        self.mark(i, i + 1, MARKER);
                        cells.push((cell, i));
                        cell = i + 1;
                    }
                    _ => {}
                }
            }
            if cell < b {
                cells.push((cell, b));
            }
            rows.push(cells);
        }
        if let Some((a, b)) = head {
            self.mark(a, b, TABLE_HEAD);
        }
        if lines.len() > 1 {
            let (a, b) = lines[1];
            self.mark(a, b, MARKER);
        }
        let mut widths: Vec<usize> = Vec::new();
        for row in &rows {
            for (i, &(a, b)) in row.iter().enumerate() {
                let w = text[a..b].chars().count();
                if i >= widths.len() {
                    widths.push(w);
                } else {
                    widths[i] = widths[i].max(w);
                }
            }
        }
        for row in &rows {
            for (i, &(a, b)) in row.iter().enumerate() {
                let w = text[a..b].chars().count();
                if b > a && w < widths[i] && i + 1 < row.len() {
                    let last = text[a..b].char_indices().last().map(|(j, _)| a + j).unwrap_or(a);
                    self.marks.push(Mark {
                        start: last,
                        end: b,
                        style: 0,
                        pad: (widths[i] - w) as u32,
                    });
                }
            }
        }
    }
}

fn level(level: HeadingLevel) -> u32 {
    match level {
        HeadingLevel::H1 => 1,
        HeadingLevel::H2 => 2,
        HeadingLevel::H3 => 3,
        HeadingLevel::H4 => 4,
        HeadingLevel::H5 => 5,
        HeadingLevel::H6 => 6,
    }
}

pub(crate) fn parse(text: &str) -> Parsed {
    scan(text, None)
}

fn options() -> Options {
    let mut options = Options::empty();
    options.insert(Options::ENABLE_TABLES);
    options.insert(Options::ENABLE_STRIKETHROUGH);
    options.insert(Options::ENABLE_TASKLISTS);
    options
}

fn resolver<'k, 'i>(known: Option<&'k Dests>) -> Option<impl FnMut(BrokenLink<'i>) -> Option<(CowStr<'i>, CowStr<'i>)> + 'k> {
    known.filter(|k| !k.is_empty()).map(|k| {
        move |link: BrokenLink<'i>| {
            k.get(&UniCase::new(link.reference.to_string()))
                .map(|dest| (CowStr::from(dest.clone()), CowStr::from(String::new())))
        }
    })
}

fn scan(text: &str, known: Option<&Dests>) -> Parsed {
    let mut b = Builder {
        text,
        marks: Vec::new(),
        fences: Vec::new(),
    };
    let mut links: Vec<(usize, usize, LinkType, String, bool)> = Vec::new();
    let mut head: Option<(usize, usize)> = None;
    let mut table: Option<usize> = None;
    let mut task_line: Option<usize> = None;
    let mut blocks: Vec<(usize, usize)> = Vec::new();
    let mut depth = 0usize;
    let mut events = MdParser::new_with_broken_link_callback(text, options(), resolver(known)).into_offset_iter();
    while let Some((event, range)) = events.next() {
        let (start, end) = (range.start, range.end);
        match &event {
            Event::Start(_) => {
                if depth == 0 {
                    blocks.push((start, end));
                }
                depth += 1;
            }
            Event::End(_) => depth = depth.saturating_sub(1),
            Event::Rule if depth == 0 => {
                blocks.push((start, end));
            }
            _ => {}
        }
        if let Some(link) = links.last_mut() {
            if start >= link.0 && !matches!(event, Event::End(TagEnd::Link) | Event::End(TagEnd::Image)) {
                link.1 = link.1.max(end);
            }
        }
        match event {
            Event::Start(Tag::Heading { level: l, .. }) => b.heading(start, end, level(l)),
            Event::Start(Tag::Emphasis) => b.delimited(start, end, 1, EMPHASIS),
            Event::Start(Tag::Strong) => b.delimited(start, end, 2, STRONG),
            Event::Start(Tag::Strikethrough) => {
                let width = run_of(text, start, b'~');
                b.delimited(start, end, width, STRIKE)
            }
            Event::Code(_) => {
                let width = run_of(text, start, b'`');
                b.mark(start, start + width, HIDE);
                b.mark(end.saturating_sub(width).max(start + width), end, HIDE);
                b.mark(start + width, end.saturating_sub(width).max(start + width), CODE);
            }
            Event::Start(Tag::Link { link_type, dest_url, .. }) => {
                links.push((start, start, link_type, dest_url.to_string(), false));
            }
            Event::Start(Tag::Image { link_type, dest_url, .. }) => {
                links.push((start, start, link_type, dest_url.to_string(), true));
            }
            Event::End(TagEnd::Link) | Event::End(TagEnd::Image) => {
                let Some((s, inner, kind, url, image)) = links.pop() else { continue };
                let end = range.end;
                let open = if image { 2 } else { 1 };
                match kind {
                    LinkType::Autolink | LinkType::Email => {
                        b.mark(s, s + 1, HIDE);
                        b.mark(end - 1, end, HIDE);
                        b.mark(s + 1, end - 1, LINK | URL);
                    }
                    _ => {
                        let text_end = inner.max(s + open).min(end);
                        b.mark(s, s + open, HIDE);
                        b.mark(text_end, end, HIDE);
                        b.mark(s + open, text_end, LINK);
                        let inline = matches!(kind, LinkType::Inline);
                        if let Some(at) = text[text_end..end].find(url.as_str()).filter(|_| inline && !url.is_empty()) {
                            b.mark(text_end + at, text_end + at + url.len(), URL);
                        }
                    }
                }
                if let Some(parent) = links.last_mut() {
                    parent.1 = parent.1.max(end);
                }
            }
            Event::Start(Tag::BlockQuote(_)) => b.quote(start, end),
            Event::Start(Tag::Item) => b.item(start),
            Event::TaskListMarker(checked) => {
                b.mark(start, end, TASK | GHOST | if checked { CHECKED } else { 0 });
                if checked {
                    task_line = Some(end);
                }
            }
            Event::Start(Tag::CodeBlock(kind)) => {
                let lang = match kind {
                    CodeBlockKind::Fenced(info) => Some(info.split_whitespace().next().unwrap_or("").to_string()),
                    CodeBlockKind::Indented => None,
                };
                b.code_block(start, end, lang);
            }
            Event::Rule => {
                let stop = line_end(text, start);
                b.mark(start, stop, RULE | GHOST);
            }
            Event::Start(Tag::Table(_)) => {
                table = Some(start);
            }
            Event::Start(Tag::TableHead) => {
                head = Some((start, line_end(text, start)));
            }
            Event::End(TagEnd::Table) => {
                if let Some(s) = table.take() {
                    b.table(s, end, head.take());
                }
            }
            Event::Html(_) | Event::InlineHtml(_) => b.mark(start, end, MARKER),
            Event::End(TagEnd::Item) | Event::End(TagEnd::Paragraph) => {
                if let Some(from) = task_line.take() {
                    b.mark(from, line_end(text, from), DONE);
                }
            }
            _ => {}
        }
    }
    let mut marks = b.marks;
    marks.sort_unstable_by_key(|m| (m.start, m.end, m.style, m.pad));
    let mut reach = Vec::with_capacity(marks.len());
    let mut far = 0;
    for m in &marks {
        far = far.max(m.end);
        reach.push(far);
    }
    let mut fences = b.fences;
    fences.sort_unstable_by_key(|f| f.start);
    let mut defs = Defs::default();
    for (label, def) in events.reference_definitions().iter() {
        defs.dests.insert(UniCase::new(label.to_string()), def.dest.to_string());
        defs.spans.push((def.span.start, def.span.end));
    }
    defs.spans.sort_unstable();
    Parsed {
        marks,
        reach,
        fences,
        blocks,
        defs,
    }
}

pub(crate) fn moved(pos: usize, window: (usize, usize, usize)) -> usize {
    let (lo, hi_old, hi_new) = window;
    if pos < lo {
        pos
    } else if pos >= hi_old {
        pos - hi_old + hi_new
    } else {
        hi_new.max(lo)
    }
}

pub(crate) fn changed_marks(old: &[Mark], new: &[Mark], window: (usize, usize, usize)) -> Vec<(usize, usize)> {
    let mut out = vec![(window.0, window.2)];
    let (mut i, mut j) = (0, 0);
    while i < old.len() || j < new.len() {
        let o = old.get(i).map(|m| Mark {
            start: moved(m.start, window),
            end: moved(m.end, window),
            ..*m
        });
        match (o, new.get(j)) {
            (Some(o), Some(n)) if o == *n => {
                i += 1;
                j += 1;
            }
            (Some(o), Some(n)) if (o.start, o.end, o.style, o.pad) <= (n.start, n.end, n.style, n.pad) => {
                out.push((o.start, o.end));
                i += 1;
            }
            (Some(o), None) => {
                out.push((o.start, o.end));
                i += 1;
            }
            (_, Some(n)) => {
                out.push((n.start, n.end));
                j += 1;
            }
            (None, None) => break,
        }
    }
    out.sort_unstable();
    let mut merged: Vec<(usize, usize)> = Vec::new();
    for (a, b) in out {
        match merged.last_mut() {
            Some(last) if a <= last.1 => last.1 = last.1.max(b),
            _ => merged.push((a, b)),
        }
    }
    merged
}

fn ext_of(lang: &str) -> Option<&'static str> {
    Some(match lang.to_ascii_lowercase().as_str() {
        "swift" => "swift",
        "ts" | "typescript" => "ts",
        "tsx" => "tsx",
        "js" | "javascript" | "jsx" | "mjs" => "js",
        "rust" | "rs" => "rs",
        "json" | "jsonc" => "json",
        "py" | "python" => "py",
        "rb" | "ruby" => "rb",
        "go" | "golang" => "go",
        "kotlin" | "kt" | "kts" => "kt",
        "java" => "java",
        "c" | "h" => "c",
        "cpp" | "c++" | "cc" | "hpp" => "cpp",
        "objc" | "objective-c" | "m" | "mm" => "m",
        "css" => "css",
        "scss" => "scss",
        "html" | "xml" | "svg" => "html",
        "yaml" | "yml" => "yaml",
        "sh" | "bash" | "zsh" | "shell" | "console" => "sh",
        _ => return None,
    })
}

pub(crate) fn code_tokens(lang: &str, code: &str) -> Vec<(usize, usize, TokenKind)> {
    let Some(config) = ext_of(lang).and_then(|ext| syntax::config_for(&format!("x.{ext}"))) else {
        return Vec::new();
    };
    let mut parser = Parser::new();
    if parser.set_language(&config.language).is_err() {
        return Vec::new();
    }
    let Some(tree) = parser.parse(code, None) else {
        return Vec::new();
    };
    let kinds = crate::edit_buffer::kinds_of(&config.query);
    let mut cursor = QueryCursor::new();
    let mut best: HashMap<usize, (usize, usize, usize, TokenKind)> = HashMap::new();
    let mut captures = cursor.captures(&config.query, tree.root_node(), code.as_bytes());
    while let Some((m, index)) = captures.next() {
        let capture = m.captures()[*index];
        let Some(kind) = kinds[capture.index as usize] else {
            continue;
        };
        let range = capture.node.byte_range();
        let entry = best
            .entry(capture.node.id())
            .or_insert((m.pattern_index, range.start, range.end, kind));
        if m.pattern_index >= entry.0 {
            *entry = (m.pattern_index, range.start, range.end, kind);
        }
    }
    let mut spans: Vec<(usize, usize, TokenKind)> = best.into_values().map(|v| (v.1, v.2, v.3)).collect();
    spans.sort_by(|x, y| x.0.cmp(&y.0).then(y.1.cmp(&x.1)));
    let mut paint: Vec<Option<TokenKind>> = vec![None; code.len()];
    for (a, b, kind) in spans {
        for slot in &mut paint[a..b] {
            *slot = Some(kind);
        }
    }
    let mut out: Vec<(usize, usize, TokenKind)> = Vec::new();
    for (i, kind) in paint.into_iter().enumerate() {
        let Some(kind) = kind else { continue };
        match out.last_mut() {
            Some(last) if last.1 == i && last.2 == kind => last.1 = i + 1,
            _ => out.push((i, i + 1, kind)),
        }
    }
    out
}

fn slug(heading: &str) -> String {
    heading
        .trim()
        .to_lowercase()
        .chars()
        .filter_map(|c| match c {
            '-' | '_' => Some(c),
            c if c.is_whitespace() => Some('-'),
            c if c.is_alphanumeric() => Some(c),
            _ => None,
        })
        .collect()
}

fn unique_slug(base: String, seen: &mut HashMap<String, usize>) -> String {
    let mut name = base.clone();
    while seen.contains_key(&name) {
        let count = seen.entry(base.clone()).or_insert(0);
        *count += 1;
        name = format!("{base}-{count}");
    }
    seen.insert(name.clone(), 0);
    name
}

pub(crate) fn heading_line(text: &str, anchor: &str) -> Option<u32> {
    let want = anchor.to_lowercase();
    let mut seen: HashMap<String, usize> = HashMap::new();
    let mut open: Option<(usize, String)> = None;
    let mut images = 0usize;
    for (event, range) in MdParser::new_ext(text, options()).into_offset_iter() {
        match event {
            Event::Start(Tag::Heading { .. }) => open = Some((range.start, String::new())),
            Event::Start(Tag::Image { .. }) => images += 1,
            Event::End(TagEnd::Image) => images -= 1,
            Event::Text(t) | Event::Code(t) if images == 0 => {
                if let Some((_, plain)) = open.as_mut() {
                    plain.push_str(&t);
                }
            }
            Event::SoftBreak | Event::HardBreak if images == 0 => {
                if let Some((_, plain)) = open.as_mut() {
                    plain.push(' ');
                }
            }
            Event::End(TagEnd::Heading(_)) => {
                let Some((start, plain)) = open.take() else { continue };
                let name = unique_slug(slug(&plain), &mut seen);
                if name == want {
                    return Some(text[..start].matches('\n').count() as u32 + 1);
                }
            }
            _ => {}
        }
    }
    None
}

pub(crate) fn link_target(text: &str, at: usize, parsed: &Parsed, stale: bool) -> Option<String> {
    let (from, to, known) = if stale || parsed.blocks.is_empty() {
        (0, text.len(), None)
    } else {
        let (a, b) = parsed.blocks[parsed.blocks.partition_point(|b| b.0 <= at).checked_sub(1)?];
        let from = line_start(text, a);
        let to = line_end(text, b.saturating_sub(1).max(a).min(text.len()));
        (from, to, Some(&parsed.defs.dests))
    };
    if at < from || at >= to {
        return None;
    }
    let slice = &text[from..to];
    let mut found = None;
    for (event, range) in MdParser::new_with_broken_link_callback(slice, options(), resolver(known)).into_offset_iter() {
        let (Event::Start(Tag::Link { link_type, dest_url, .. }) | Event::Start(Tag::Image { link_type, dest_url, .. })) = event else {
            continue;
        };
        if range.start <= at - from && at - from < range.end {
            found = Some(match link_type {
                LinkType::Email => format!("mailto:{dest_url}"),
                _ => dest_url.to_string(),
            });
        }
    }
    found.filter(|t| !t.is_empty())
}

const AHEAD: usize = 8;

fn shifted(value: usize, delta: isize) -> usize {
    (value as isize + delta) as usize
}

impl Parsed {
    pub(crate) fn patch(&mut self, text: &str, window: (usize, usize, usize)) -> Option<Vec<(usize, usize)>> {
        if self.blocks.is_empty() {
            return None;
        }
        let (lo, hi_old, hi_new) = window;
        let delta = hi_new as isize - hi_old as isize;
        let count = self.blocks.len();
        let touched = self.blocks.partition_point(|b| b.1 < lo);
        let first = touched.saturating_sub(1);
        let begin = if touched == 0 { 0 } else { line_start(text, self.blocks[first].0) };
        let from = self.blocks.partition_point(|b| b.0 <= hi_old);
        let mut next = from;
        let (fresh, cut, next) = loop {
            let (cut, look, anchor) = if next >= count {
                (text.len(), text.len(), None)
            } else {
                let at = shifted(self.blocks[next].0, delta);
                let cut = line_start(text, at);
                if cut <= hi_new {
                    return None;
                }
                let end = shifted(self.blocks[next].1, delta).min(text.len());
                let look = if end == text.len() || text.as_bytes()[end - 1] == b'\n' {
                    end
                } else {
                    (line_end(text, end) + 1).min(text.len())
                };
                (cut, look, Some(at))
            };
            let slice = &text[begin..look];
            let mut fresh = scan(slice, Some(&self.defs.dests));
            if !fresh.defs.spans.is_empty() {
                return None;
            }
            let Some(at) = anchor else {
                break (fresh, cut, next);
            };
            if fresh.blocks.binary_search_by_key(&(at - begin), |b| b.0).is_ok() {
                let keep = fresh.blocks.partition_point(|b| b.0 < at - begin);
                fresh.blocks.truncate(keep);
                break (fresh, cut, next);
            }
            next += 1;
            if next > from + AHEAD {
                return None;
            }
        };
        let cut_old = shifted(cut, -delta);
        let guard = line_start(text, begin.saturating_sub(1));
        let first_def = self.defs.spans.partition_point(|s| s.1 + 1 <= guard);
        if self.defs.spans.get(first_def).is_some_and(|s| s.0 < cut_old) {
            return None;
        }
        let lo_i = self.marks.partition_point(|m| m.start < begin);
        let hi_i = self.marks.partition_point(|m| m.start < cut_old);
        let keep = fresh.marks.partition_point(|m| m.start < cut - begin);
        let mut marks = fresh.marks;
        marks.truncate(keep);
        for m in &mut marks {
            m.start += begin;
            m.end += begin;
        }
        let dirty = changed_marks(&self.marks[lo_i..hi_i], &marks, window);
        let added = marks.len();
        self.marks.splice(lo_i..hi_i, marks);
        self.reach.splice(lo_i..hi_i, std::iter::repeat(0).take(added));
        let mut far = if lo_i == 0 { 0 } else { self.reach[lo_i - 1] };
        for i in lo_i..self.marks.len() {
            if i >= lo_i + added {
                self.marks[i].start = shifted(self.marks[i].start, delta);
                self.marks[i].end = shifted(self.marks[i].end, delta);
            }
            far = far.max(self.marks[i].end);
            self.reach[i] = far;
        }
        let lo_f = self.fences.partition_point(|f| f.start < begin);
        let hi_f = self.fences.partition_point(|f| f.start < cut_old);
        let mut fences = fresh.fences;
        fences.retain(|f| f.start < cut - begin);
        for f in &mut fences {
            f.start += begin;
            f.end += begin;
        }
        let added = fences.len();
        self.fences.splice(lo_f..hi_f, fences);
        for f in &mut self.fences[lo_f + added..] {
            f.start = shifted(f.start, delta);
            f.end = shifted(f.end, delta);
        }
        for s in &mut self.defs.spans[first_def..] {
            s.0 = shifted(s.0, delta);
            s.1 = shifted(s.1, delta);
        }
        let mut blocks = fresh.blocks;
        for b in &mut blocks {
            b.0 += begin;
            b.1 += begin;
        }
        let added = blocks.len();
        self.blocks.splice(first..next, blocks);
        for b in &mut self.blocks[first + added..] {
            b.0 = shifted(b.0, delta);
            b.1 = shifted(b.1, delta);
        }
        Some(dirty)
    }

    pub(crate) fn runs(&self, text: &str, from: usize, to: usize) -> Vec<Run> {
        let mut picked: Vec<Mark> = Vec::new();
        let upto = self.marks.partition_point(|m| m.start < to);
        let mut i = upto;
        while i > 0 && self.reach[i - 1] > from {
            i -= 1;
            let m = self.marks[i];
            if m.end > from {
                picked.push(Mark {
                    start: m.start.max(from),
                    end: m.end.min(to),
                    ..m
                });
            }
        }
        let mut tokens: Vec<(usize, usize, TokenKind)> = Vec::new();
        let first = self.fences.partition_point(|f| f.end <= from);
        for fence in self.fences[first..].iter().take_while(|f| f.start < to) {
            for (a, b, kind) in code_tokens(&fence.lang, &text[fence.start..fence.end]) {
                let (a, b) = ((fence.start + a).max(from), (fence.start + b).min(to));
                if b > a {
                    tokens.push((a, b, kind));
                }
            }
        }
        let mut edges: Vec<(usize, bool, usize)> = Vec::with_capacity(picked.len() * 2 + tokens.len() * 2);
        for (k, m) in picked.iter().enumerate() {
            edges.push((m.start, true, k));
            edges.push((m.end, false, k));
        }
        let base = picked.len();
        for (k, t) in tokens.iter().enumerate() {
            edges.push((t.0, true, base + k));
            edges.push((t.1, false, base + k));
        }
        edges.sort_unstable_by_key(|e| (e.0, e.1));
        let mut counts = [0u32; FLAG_BITS];
        let mut token: Option<TokenKind> = None;
        let mut pad = 0u32;
        let mut runs: Vec<Run> = Vec::new();
        let mut at = from;
        for (pos, open, k) in edges {
            if pos > at {
                let style = counts
                    .iter()
                    .enumerate()
                    .fold(0u32, |acc, (bit, n)| if *n > 0 { acc | 1 << bit } else { acc });
                if style != 0 || token.is_some() || pad != 0 {
                    match runs.last_mut() {
                        Some(last) if last.end == at && last.style == style && last.token == token && pad == 0 && last.pad == 0 => {
                            last.end = pos
                        }
                        _ => runs.push(Run {
                            start: at,
                            end: pos,
                            style,
                            token,
                            pad,
                        }),
                    }
                }
                at = pos;
            }
            if k >= base {
                token = if open { Some(tokens[k - base].2) } else { None };
                continue;
            }
            let m = picked[k];
            if m.pad > 0 {
                pad = if open { m.pad } else { 0 };
            }
            for (bit, n) in counts.iter_mut().enumerate() {
                if m.style & (1 << bit) != 0 {
                    if open {
                        *n += 1;
                    } else {
                        *n -= 1;
                    }
                }
            }
        }
        runs
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn styles(text: &str) -> Vec<(String, u32)> {
        parse(text)
            .runs(text, 0, text.len())
            .iter()
            .map(|r| (text[r.start..r.end].to_string(), r.style))
            .collect()
    }

    #[test]
    fn inline_delimiters_are_hidden() {
        let runs = styles("a **b** *c* `d` ~~e~~ [f](http://x)\n");
        assert!(runs.contains(&("**".into(), HIDE | STRONG)));
        assert!(runs.contains(&("b".into(), STRONG)));
        assert!(runs.contains(&("c".into(), EMPHASIS)));
        assert!(runs.contains(&("d".into(), CODE)));
        assert!(runs.contains(&("e".into(), STRIKE)));
        assert!(runs.contains(&("f".into(), LINK)));
        assert!(runs.contains(&("http://x".into(), HIDE | URL)));
    }

    #[test]
    fn blocks() {
        let text = "# Title\n\n- [x] done\n- two\n\n> quote\n\n```swift\nlet a = 1\n```\n\n---\n\n| a | bb |\n|---|---|\n| ccc | d |\n";
        let runs = styles(text);
        assert!(runs.contains(&("# ".into(), MARKER | 1 << HEADING_SHIFT)));
        assert!(runs.contains(&("Title".into(), 1 << HEADING_SHIFT)));
        assert!(runs.iter().any(|r| r.0 == "[x]" && r.1 & CHECKED != 0));
        assert!(runs.contains(&("-".into(), BULLET)));
        assert!(runs.contains(&("> ".into(), HIDE | QUOTE)));
        assert!(runs.contains(&("```swift".into(), MARKER | CODE_BLOCK)));
        assert!(runs.contains(&("---".into(), RULE | GHOST)));
        let parsed = parse(text);
        let all = parsed.runs(text, 0, text.len());
        assert!(all.iter().any(|r| r.token == Some(TokenKind::Keyword)));
        assert!(all.iter().any(|r| r.pad == 2));
    }

    #[test]
    fn window_matches_whole() {
        let text = "para **bold\nstill** x\n\n```rust\nfn a() {}\n```\n";
        let parsed = parse(text);
        let whole = parsed.runs(text, 0, text.len());
        let part = parsed.runs(text, 5, 30);
        let clip: Vec<(usize, usize, u32)> = whole
            .iter()
            .filter(|r| r.end > 5 && r.start < 30)
            .map(|r| (r.start.max(5), r.end.min(30), r.style))
            .collect();
        let got: Vec<(usize, usize, u32)> = part.iter().map(|r| (r.start, r.end, r.style)).collect();
        assert_eq!(got, clip);
    }

    struct Rng(u64);

    impl Rng {
        fn next(&mut self, bound: usize) -> usize {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            (self.0 % bound as u64) as usize
        }
    }

    const FIXTURES: [&str; 7] = [
        "# Title\n\nSome **bold** and `code` é text.\nsecond line\n\n- [ ] task\n- item 😀\n  - nested\n\n1. one\n2. two\n\n> quote\n> more\n\n```swift\nlet a = 1\n\nlet b = 2\n```\n\n| a | bb |\n|---|---|\n| c | d |\n\n---\n\nlast paragraph\n",
        "Setext\n======\n\n    indented\n\n    code\n\n<div>\nhtml block\n</div>\n\npara <b>inline</b> html\n\n<!-- comment\n\nstill comment -->\n\n~~~\ntilde fence\n~~~\n\n* a\n\n  continued\n* b\n\nfoo\n---\n\n[link](http://x) and ![img](y.png)\n",
        "- a\n- b\n\n  para in b\n\n  ```rust\n  fn x() {}\n  ```\n\n- c\n\n> - quoted list\n>\n> ```\n> code\n> ```\n\nplain\ntext\n\n## H2 ##\n\n<https://auto.link> **a *b* c** ~~x~~\n",
        "intro\n\n```\ncode\n```\n\nmid\n\n````md\n```\nnested\n```\n````\n\n| x |\n|---|\n| `a|b` |\n\n1) a\n2) b\n\nend",
        "[a]: http://example.com\n\nsee [a] and [b][a]\n\n# H\n",
        "# Refs\n\nSee [one], [two][b] and [three][] plus [x][a].\n\n[one]: http://one.example \"One\"\n[B]: <http://two.example/a b>\n[three]: /three\n  'multi\n  line'\n\nMore text with [ONE] and ![img][three].\n\n- item [one]\n  - nested [two][B]\n\n> quote [three]\n>\n> [q]: http://q\n\nend [q]\n",
        "para [a][b] and [a]\n\n[a]: x\n[a]: y\n\n```\n[a]: not a def\n```\n\n    [c]: indented\n\n1. [d]: in list\n   [d]\n\nlast [d] [a] **[a]**\n\n| [a] | b |\n|---|---|\n| [a][a] | c |\n\n[ a  b ]: /spaced\n\ntext [A B] and [a\nb]\n",
    ];

    const FIRST_DEF_FIXTURE: usize = 4;

    const SNIPPETS: &[&str] = &[
        "x", "\n", "\n\n", "```\n", "```", "~~~\n", "# ", "- ", "    ", "> ", "---\n", "===\n", "|", "<!--", "-->", "<div>\n", "\t", "**", "`", "[a](b)", "1. ", "\n\n    code\n", "<pre>\n", "</pre>\n", "é", "[z]: u\n", "\n  ", "  ", "1) ", "* ", "|---|\n", "~~~~", "\\\n", "<script>\n", "</script>\n", "<?x", "?>", "<![CDATA[", "]]>", "\n\n- ", ">\n", ">> ", "  - ", "- [x] ", "[a]", "[b][a]", "[a][]", "[a]: u\n", "[b]: v \"t\"\n", "]: ", "[A]: /x\n", "\"title\"\n", "[one]", " [two][B]", "[q]: ", "[a b]: /w\n",
    ];

    fn boundary(text: &str, mut at: usize) -> usize {
        while !text.is_char_boundary(at) {
            at -= 1;
        }
        at
    }

    fn same(left: &Parsed, right: &Parsed) -> bool {
        left.marks == right.marks
            && left.reach == right.reach
            && left.fences == right.fences
            && left.blocks == right.blocks
            && left.defs == right.defs
    }

    #[test]
    fn windowed_matches_full() {
        let mut rng = Rng(0x2545F4914F6CDD1D);
        let (mut windowed, mut full) = (0, 0);
        let (mut windowed_defs, mut full_defs) = (0, 0);
        for round in 0..6000 {
            let mut text = FIXTURES[round % FIXTURES.len()].repeat(1 + round % 3);
            let mut parsed = parse(&text);
            for _ in 0..4 {
                let mut window: Option<(usize, usize, usize)> = None;
                for _ in 0..1 + rng.next(3) {
                    let start = boundary(&text, rng.next(text.len() + 1));
                    let cut = if rng.next(3) == 0 { 0 } else { rng.next(12) };
                    let end = boundary(&text, (start + cut).min(text.len()));
                    let piece = if rng.next(4) == 0 { "" } else { SNIPPETS[rng.next(SNIPPETS.len())] };
                    let new_end = start + piece.len();
                    let delta = new_end as isize - end as isize;
                    text.replace_range(start..end, piece);
                    window = Some(match window {
                        None => (start, end, new_end),
                        Some((lo, hi_old, hi_new)) => {
                            let top = hi_new.max(end);
                            (lo.min(start), hi_old + (top - hi_new), (top as isize + delta) as usize)
                        }
                    });
                }
                let fresh = parse(&text);
                match parsed.patch(&text, window.unwrap()) {
                    Some(_) => {
                        if round % FIXTURES.len() >= FIRST_DEF_FIXTURE {
                            windowed_defs += 1;
                        } else {
                            windowed += 1;
                        }
                        assert!(same(&parsed, &fresh), "round {round} window {window:?}\n{text:?}");
                    }
                    None => {
                        if round % FIXTURES.len() >= FIRST_DEF_FIXTURE {
                            full_defs += 1;
                        } else {
                            full += 1;
                        }
                        parsed = fresh;
                    }
                }
            }
        }
        println!("windowed {windowed} full {full} with definitions: windowed {windowed_defs} full {full_defs}");
        assert!(windowed > full * 10, "windowed {windowed} full {full}");
        assert!(windowed_defs * 8 > full_defs, "windowed {windowed_defs} full {full_defs}");
    }

    #[test]
    fn definitions_use_the_window() {
        let mut text = String::new();
        text.push_str("[one]: http://one.example\n[two]: /two\n\n");
        for i in 0..200 {
            text.push_str(&format!("## H{i}\n\npara [one] and [two][] {i}\n\n- a\n- b [one]\n\n"));
        }
        text.push_str("[tail]: /tail\n\nend [tail]\n");
        let mut parsed = parse(&text);
        let at = text.find("para [one] and [two][] 100").unwrap() + 5;
        text.insert(at, 'x');
        let dirty = parsed.patch(&text, (at, at, at + 1)).unwrap();
        assert!(dirty.iter().all(|r| r.0 >= at - 40 && r.1 <= at + 60), "{dirty:?}");
        assert!(same(&parsed, &parse(&text)));
        let at = text.find("[tail]: /tail").unwrap();
        text.insert_str(at, "x");
        assert!(parsed.patch(&text, (at, at, at + 1)).is_none());
        parsed = parse(&text);
        let at = text.find("one.example").unwrap();
        text.insert(at, 'y');
        assert!(parsed.patch(&text, (at, at, at + 1)).is_none());
        let at = text.find("para [one] and [two][] 50").unwrap();
        text.insert_str(at, "[new]: /new\n");
        assert!(parsed.patch(&text, (at, at, at + 12)).is_none());
    }

    fn target(text: &str, needle: &str) -> Option<String> {
        link_target(text, text.find(needle).unwrap(), &parse(text), false)
    }

    #[test]
    fn heading_lines() {
        let text = "# Title\n\nSetext one\n===\n\nSetext two\n---\n\n> ## In quote\n\n- item\n\n  ### In list\n\n```\n# not a heading\n```\n\n## Dup\n## Dup\n## Dup\n\n## Ünïcode Ключ 日本\n\n## [Link](x) `code` **bold**\n";
        let line = |a: &str| heading_line(text, a);
        assert_eq!(line("title"), Some(1));
        assert_eq!(line("setext-one"), Some(3));
        assert_eq!(line("setext-two"), Some(6));
        assert_eq!(line("in-quote"), Some(9));
        assert_eq!(line("in-list"), Some(13));
        assert_eq!(line("not-a-heading"), None);
        assert_eq!(line("dup"), Some(19));
        assert_eq!(line("dup-1"), Some(20));
        assert_eq!(line("dup-2"), Some(21));
        assert_eq!(line("dup-3"), None);
        assert_eq!(line("ünïcode-ключ-日本"), Some(23));
        assert_eq!(line("ÜNÏCODE-КЛЮЧ-日本"), Some(23));
        assert_eq!(line("link-code-bold"), Some(25));
    }

    #[test]
    fn heading_lines_with_crlf() {
        let text = "# One\r\n\r\ntext\r\n\r\n## Two words\r\n";
        assert_eq!(heading_line(text, "two-words"), Some(5));
    }

    #[test]
    fn heading_slugs_skip_taken_names_like_github() {
        let text = "## A\n\n## A\n\n## A-1\n";
        assert_eq!(heading_line(text, "a"), Some(1));
        assert_eq!(heading_line(text, "a-1"), Some(3));
        assert_eq!(heading_line(text, "a-1-1"), Some(5));
    }

    #[test]
    fn heading_slug_ignores_image_alt() {
        let text = "## ![logo](l.png) Setup\n";
        assert_eq!(heading_line(text, "setup"), Some(1));
        assert_eq!(heading_line(text, "logo-setup"), None);
    }

    #[test]
    fn link_targets() {
        let text = "[a](http://x/a \"t\") <https://auto.example/p> <me@mail.example>\n\n[b][r] [c][] [r] [none]\n\n[plan](plan.md) [up](<../x y.md#top>)\n\n[r]: http://ref.example\n[c]: ./c.md\n";
        assert_eq!(target(text, "a]("), Some("http://x/a".into()));
        assert_eq!(target(text, "auto"), Some("https://auto.example/p".into()));
        assert_eq!(target(text, "me@"), Some("mailto:me@mail.example".into()));
        assert_eq!(target(text, "b]["), Some("http://ref.example".into()));
        assert_eq!(target(text, "c]["), Some("./c.md".into()));
        assert_eq!(target(text, "r] ["), Some("http://ref.example".into()));
        assert_eq!(target(text, "none"), None);
        assert_eq!(target("![shot](img/a.png) and ![ref][r]\n\n[r]: doc.pdf\n", "shot"), Some("img/a.png".into()));
        assert_eq!(target("![shot](img/a.png) and ![ref][r]\n\n[r]: doc.pdf\n", "ref]["), Some("doc.pdf".into()));
        assert_eq!(target(text, "plan"), Some("plan.md".into()));
        assert_eq!(target(text, "up]"), Some("../x y.md#top".into()));
        let parsed = parse(text);
        assert_eq!(link_target(text, text.find("b][").unwrap(), &parsed, true), Some("http://ref.example".into()));
    }

    #[test]
    fn window_dirty_is_local() {
        let mut text = String::new();
        for i in 0..400 {
            text.push_str(&format!("## H{i}\n\npara **{i}** text\n\n- a\n- b\n\n"));
        }
        let mut parsed = parse(&text);
        let at = text.find("para **200**").unwrap();
        text.insert(at, 'x');
        let dirty = parsed.patch(&text, (at, at, at + 1)).unwrap();
        assert!(dirty.iter().all(|r| r.0 >= at - 40 && r.1 <= at + 60), "{dirty:?}");
        assert!(same(&parsed, &parse(&text)));
    }
}

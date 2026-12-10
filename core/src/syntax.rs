use std::sync::OnceLock;

use tree_sitter::Language;
use tree_sitter_highlight::{HighlightConfiguration, HighlightEvent, Highlighter};

use crate::models::{SyntaxToken, TextRange, TokenKind};

pub const MAX_LINE_BYTES: usize = 1000;
pub const MAX_FILE_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_FILE_LINES: usize = 20000;

pub(crate) const NAMES: &[(&str, TokenKind)] = &[
    ("keyword", TokenKind::Keyword),
    ("conditional", TokenKind::Keyword),
    ("repeat", TokenKind::Keyword),
    ("include", TokenKind::Keyword),
    ("exception", TokenKind::Keyword),
    ("string", TokenKind::String),
    ("character", TokenKind::String),
    ("escape", TokenKind::String),
    ("comment", TokenKind::Comment),
    ("number", TokenKind::Number),
    ("float", TokenKind::Number),
    ("type", TokenKind::Type),
    ("constructor", TokenKind::Type),
    ("module", TokenKind::Type),
    ("namespace", TokenKind::Type),
    ("function", TokenKind::Function),
    ("method", TokenKind::Function),
    ("variable", TokenKind::Variable),
    ("parameter", TokenKind::Variable),
    ("constant", TokenKind::Constant),
    ("boolean", TokenKind::Constant),
    ("operator", TokenKind::Operator),
    ("punctuation", TokenKind::Punctuation),
    ("delimiter", TokenKind::Punctuation),
    ("tag", TokenKind::Tag),
    ("attribute", TokenKind::Attribute),
    ("label", TokenKind::Attribute),
    ("property", TokenKind::Property),
    ("field", TokenKind::Property),
    ("variable.member", TokenKind::Property),
    ("string.special.key", TokenKind::Property),
    ("punctuation.special", TokenKind::Operator),
    ("function.macro", TokenKind::Keyword),
    ("constant.macro", TokenKind::Constant),
    ("text.title", TokenKind::Keyword),
    ("markup.heading", TokenKind::Keyword),
    ("text.literal", TokenKind::String),
    ("markup.raw", TokenKind::String),
    ("text.uri", TokenKind::String),
    ("markup.link.url", TokenKind::String),
    ("text.reference", TokenKind::Function),
    ("markup.link", TokenKind::Function),
];

#[derive(Clone, Copy)]
enum Lang {
    JavaScript,
    TypeScript,
    Tsx,
    Json,
    Swift,
    Kotlin,
    Java,
    Rust,
    Python,
    Ruby,
    Go,
    Css,
    Scss,
    Html,
    Markdown,
    Yaml,
    Bash,
    ObjC,
    C,
    Cpp,
}

const LANG_COUNT: usize = 20;

const ALL: [Lang; LANG_COUNT] = [
    Lang::JavaScript,
    Lang::TypeScript,
    Lang::Tsx,
    Lang::Json,
    Lang::Swift,
    Lang::Kotlin,
    Lang::Java,
    Lang::Rust,
    Lang::Python,
    Lang::Ruby,
    Lang::Go,
    Lang::Css,
    Lang::Scss,
    Lang::Html,
    Lang::Markdown,
    Lang::Yaml,
    Lang::Bash,
    Lang::ObjC,
    Lang::C,
    Lang::Cpp,
];

fn lang_of(path: &str) -> Option<Lang> {
    let name = path.rsplit('/').next().unwrap_or(path);
    let ext = name.rsplit_once('.')?.1.to_ascii_lowercase();
    Some(match ext.as_str() {
        "js" | "jsx" | "mjs" | "cjs" => Lang::JavaScript,
        "ts" | "mts" | "cts" => Lang::TypeScript,
        "tsx" => Lang::Tsx,
        "json" => Lang::Json,
        "swift" => Lang::Swift,
        "kt" | "kts" => Lang::Kotlin,
        "java" => Lang::Java,
        "rs" => Lang::Rust,
        "py" => Lang::Python,
        "rb" => Lang::Ruby,
        "go" => Lang::Go,
        "css" => Lang::Css,
        "scss" => Lang::Scss,
        "html" | "htm" => Lang::Html,
        "md" | "markdown" => Lang::Markdown,
        "yml" | "yaml" => Lang::Yaml,
        "sh" | "bash" | "zsh" => Lang::Bash,
        "m" | "mm" | "h" => Lang::ObjC,
        "c" => Lang::C,
        "cpp" | "cc" | "cxx" | "hpp" | "hh" => Lang::Cpp,
        _ => return None,
    })
}

#[derive(uniffi::Enum, Clone, Debug, PartialEq, Eq)]
pub enum CommentStyle {
    Line { token: String },
    Block { open: String, close: String },
}

pub fn comment_style(path: &str) -> Option<CommentStyle> {
    let line = |token: &str| CommentStyle::Line {
        token: token.to_string(),
    };
    let block = |open: &str, close: &str| CommentStyle::Block {
        open: open.to_string(),
        close: close.to_string(),
    };
    Some(match lang_of(path)? {
        Lang::JavaScript
        | Lang::TypeScript
        | Lang::Tsx
        | Lang::Swift
        | Lang::Kotlin
        | Lang::Java
        | Lang::Rust
        | Lang::Go
        | Lang::Scss
        | Lang::ObjC
        | Lang::C
        | Lang::Cpp => line("//"),
        Lang::Python | Lang::Ruby | Lang::Yaml | Lang::Bash => line("#"),
        Lang::Css => block("/*", "*/"),
        Lang::Html | Lang::Markdown => block("<!--", "-->"),
        Lang::Json => return None,
    })
}

fn build(lang: Lang) -> Option<HighlightConfiguration> {
    let (language, query): (Language, String) = match lang {
        Lang::JavaScript => (
            tree_sitter_javascript::LANGUAGE.into(),
            format!(
                "{}\n{}",
                tree_sitter_javascript::HIGHLIGHT_QUERY,
                tree_sitter_javascript::JSX_HIGHLIGHT_QUERY
            ),
        ),
        Lang::TypeScript => (
            tree_sitter_typescript::LANGUAGE_TYPESCRIPT.into(),
            format!(
                "{}\n{}",
                tree_sitter_javascript::HIGHLIGHT_QUERY,
                tree_sitter_typescript::HIGHLIGHTS_QUERY
            ),
        ),
        Lang::Tsx => (
            tree_sitter_typescript::LANGUAGE_TSX.into(),
            format!(
                "{}\n{}\n{}",
                tree_sitter_javascript::HIGHLIGHT_QUERY,
                tree_sitter_javascript::JSX_HIGHLIGHT_QUERY,
                tree_sitter_typescript::HIGHLIGHTS_QUERY
            ),
        ),
        Lang::Json => (
            tree_sitter_json::LANGUAGE.into(),
            tree_sitter_json::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Swift => (
            tree_sitter_swift::LANGUAGE.into(),
            tree_sitter_swift::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Kotlin => (
            tree_sitter_kotlin_ng::LANGUAGE.into(),
            include_str!("../queries/kotlin.scm").to_string(),
        ),
        Lang::Java => (
            tree_sitter_java::LANGUAGE.into(),
            tree_sitter_java::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Rust => (
            tree_sitter_rust::LANGUAGE.into(),
            tree_sitter_rust::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Python => (
            tree_sitter_python::LANGUAGE.into(),
            tree_sitter_python::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Ruby => (
            tree_sitter_ruby::LANGUAGE.into(),
            tree_sitter_ruby::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Go => (
            tree_sitter_go::LANGUAGE.into(),
            tree_sitter_go::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Css => (
            tree_sitter_css::LANGUAGE.into(),
            tree_sitter_css::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Scss => (
            tree_sitter_scss::language(),
            tree_sitter_scss::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Html => (
            tree_sitter_html::LANGUAGE.into(),
            tree_sitter_html::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Markdown => (
            tree_sitter_md::LANGUAGE.into(),
            tree_sitter_md::HIGHLIGHT_QUERY_BLOCK.to_string(),
        ),
        Lang::Yaml => (
            tree_sitter_yaml::LANGUAGE.into(),
            tree_sitter_yaml::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::Bash => (
            tree_sitter_bash::LANGUAGE.into(),
            tree_sitter_bash::HIGHLIGHT_QUERY.to_string(),
        ),
        Lang::ObjC => (
            tree_sitter_objc::LANGUAGE.into(),
            tree_sitter_objc::HIGHLIGHTS_QUERY.to_string(),
        ),
        Lang::C => (
            tree_sitter_c::LANGUAGE.into(),
            tree_sitter_c::HIGHLIGHT_QUERY.to_string(),
        ),
        Lang::Cpp => (
            tree_sitter_cpp::LANGUAGE.into(),
            format!(
                "{}\n{}",
                tree_sitter_c::HIGHLIGHT_QUERY,
                tree_sitter_cpp::HIGHLIGHT_QUERY
            ),
        ),
    };
    let query = query.replace(" @spell", "").replace(" @nospell", "");
    let mut config = HighlightConfiguration::new(language, "glance", &query, "", "").ok()?;
    let names: Vec<&str> = NAMES.iter().map(|n| n.0).collect();
    config.configure(&names);
    Some(config)
}

fn config(lang: Lang) -> Option<&'static HighlightConfiguration> {
    const EMPTY: OnceLock<Option<HighlightConfiguration>> = OnceLock::new();
    static CONFIGS: [OnceLock<Option<HighlightConfiguration>>; LANG_COUNT] = [EMPTY; LANG_COUNT];
    CONFIGS[lang as usize].get_or_init(|| build(lang)).as_ref()
}

pub fn warm_up() {
    for lang in ALL {
        config(lang);
    }
}

pub(crate) fn config_for(path: &str) -> Option<&'static HighlightConfiguration> {
    lang_of(path).and_then(config)
}

pub fn supports(path: &str) -> bool {
    lang_of(path).and_then(config).is_some()
}

fn line_starts(text: &str) -> Vec<usize> {
    let mut starts = vec![0];
    for (i, b) in text.bytes().enumerate() {
        if b == b'\n' && i + 1 < text.len() {
            starts.push(i + 1);
        }
    }
    starts
}

fn push_token(tokens: &mut Vec<SyntaxToken>, start: u32, length: u32, kind: TokenKind) {
    if let Some(last) = tokens.last_mut() {
        if last.kind == kind && last.range.start + last.range.length == start {
            last.range.length += length;
            return;
        }
    }
    tokens.push(SyntaxToken {
        range: TextRange { start, length },
        kind,
    });
}

fn units(text: &str, ascii: bool) -> u32 {
    if ascii {
        text.len() as u32
    } else {
        text.chars().map(|c| c.len_utf16() as u32).sum()
    }
}

pub fn highlight(path: &str, text: &str) -> Option<Vec<Vec<SyntaxToken>>> {
    if text.len() > MAX_FILE_BYTES {
        return None;
    }
    let config = lang_of(path).and_then(config)?;
    let starts = line_starts(text);
    if starts.len() > MAX_FILE_LINES {
        return None;
    }
    let mut lines: Vec<Vec<SyntaxToken>> = vec![Vec::new(); starts.len()];
    let mut highlighter = Highlighter::new();
    let events = highlighter
        .highlight(config, text.as_bytes(), None, None, |_| None)
        .ok()?;
    let mut stack: Vec<TokenKind> = Vec::new();
    for event in events {
        match event.ok()? {
            HighlightEvent::HighlightStart(h) => stack.push(NAMES[h.0].1),
            HighlightEvent::HighlightEnd => {
                stack.pop();
            }
            HighlightEvent::Source { start, end } => {
                let Some(&kind) = stack.last() else {
                    continue;
                };
                let mut line = starts.partition_point(|&s| s <= start) - 1;
                while line < starts.len() {
                    let from = starts[line];
                    if from >= end {
                        break;
                    }
                    let to = starts.get(line + 1).copied().unwrap_or(text.len());
                    let content_end = if text[..to].ends_with('\n') { to - 1 } else { to };
                    let seg_start = start.max(from);
                    let seg_end = end.min(content_end);
                    if seg_start < seg_end && content_end - from <= MAX_LINE_BYTES {
                        let content = &text[from..content_end];
                        let ascii = content.is_ascii();
                        let begin = units(&text[from..seg_start], ascii);
                        let length = units(&text[seg_start..seg_end], ascii);
                        push_token(&mut lines[line], begin, length, kind);
                    }
                    if to > end {
                        break;
                    }
                    line += 1;
                }
            }
        }
    }
    Some(lines)
}

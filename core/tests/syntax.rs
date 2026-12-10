mod common;

use common::*;
use glance_core::{
    comment_style, CommentStyle, DiffLine, FileDiff, LineKind, Side, SyntaxToken, TokenKind,
};

fn lines(diff: &FileDiff) -> Vec<&DiffLine> {
    diff.hunks.iter().flat_map(|h| h.lines.iter()).collect()
}

fn slice(line: &DiffLine, token: &SyntaxToken) -> String {
    let units: Vec<u16> = line.text.encode_utf16().collect();
    let start = token.range.start as usize;
    String::from_utf16(&units[start..start + token.range.length as usize]).unwrap()
}

fn texts(line: &DiffLine, kind: TokenKind) -> Vec<String> {
    line.tokens
        .iter()
        .filter(|t| t.kind == kind)
        .map(|t| slice(line, t))
        .collect()
}

fn find<'a>(diff: &'a FileDiff, text: &str) -> &'a DiffLine {
    lines(diff)
        .into_iter()
        .find(|l| l.text.contains(text))
        .unwrap_or_else(|| panic!("no line with {text}"))
}

#[test]
fn typescript_diff_has_keyword_string_comment_tokens() {
    let dir = init();
    write(dir.path(), "a.ts", "const a = 1;\n");
    commit_all(dir.path(), "base");
    write(
        dir.path(),
        "a.ts",
        "const a = 1;\nconst title = \"héllo\"; // ключ\nfunction go(n: number): string { return 'x' }\n",
    );
    let diff = open(dir.path()).working_diff("a.ts".into()).unwrap();
    let line = find(&diff, "title");
    assert_eq!(line.kind, LineKind::Added);
    assert_eq!(texts(line, TokenKind::Keyword), ["const"]);
    assert_eq!(texts(line, TokenKind::String), ["\"héllo\""]);
    assert_eq!(texts(line, TokenKind::Comment), ["// ключ"]);
    let string = line.tokens.iter().find(|t| t.kind == TokenKind::String).unwrap();
    assert_eq!(string.range.start, 14);
    assert_eq!(string.range.length, 7);
    let func = find(&diff, "function");
    assert_eq!(texts(func, TokenKind::Keyword), ["function", "return"]);
    assert_eq!(texts(func, TokenKind::Type), ["number", "string"]);
}

#[test]
fn swift_diff_has_tokens_with_non_ascii_offsets() {
    let dir = init();
    write(dir.path(), "A.swift", "let a = 1\n");
    commit_all(dir.path(), "base");
    write(
        dir.path(),
        "A.swift",
        "let a = 1\nlet 名前 = \"日本 😀\" // note\nstruct Box { var value: Int }\n",
    );
    let diff = open(dir.path()).working_diff("A.swift".into()).unwrap();
    let line = find(&diff, "名前");
    assert_eq!(texts(line, TokenKind::Keyword), ["let"]);
    assert_eq!(texts(line, TokenKind::String), ["\"日本 😀\""]);
    assert_eq!(texts(line, TokenKind::Comment), ["// note"]);
    let string = line.tokens.iter().find(|t| t.kind == TokenKind::String).unwrap();
    assert_eq!(string.range.start, 9);
    assert_eq!(string.range.length, 7);
    let decl = find(&diff, "struct");
    assert_eq!(texts(decl, TokenKind::Keyword), ["struct", "var"]);
    assert_eq!(texts(decl, TokenKind::Type), ["Box", "Int"]);
}

#[test]
fn kotlin_and_tsx_have_core_kinds() {
    let dir = init();
    write(dir.path(), "seed.txt", "x\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "A.kt", "class Box { fun go(n: Int): String = \"s\" } // c\n");
    write(dir.path(), "B.tsx", "const a = <div className=\"x\">hi</div>; // c\n");
    let repo = open(dir.path());
    let kt = repo.working_diff("A.kt".into()).unwrap();
    let line = find(&kt, "class");
    assert_eq!(texts(line, TokenKind::Keyword), ["class", "fun"]);
    assert_eq!(texts(line, TokenKind::String), ["\"s\""]);
    assert_eq!(texts(line, TokenKind::Comment), ["// c"]);
    assert_eq!(texts(line, TokenKind::Type), ["Box", "Int", "String"]);
    assert_eq!(texts(line, TokenKind::Function), ["go"]);
    let tsx = repo.working_diff("B.tsx".into()).unwrap();
    let line = find(&tsx, "const");
    assert_eq!(texts(line, TokenKind::Keyword), ["const"]);
    assert_eq!(texts(line, TokenKind::Tag), ["div", "div"]);
    assert_eq!(texts(line, TokenKind::Comment), ["// c"]);
}

#[test]
fn removed_lines_use_old_side_and_state_carries_across_lines() {
    let dir = init();
    write(dir.path(), "a.js", "/*\n inside\n*/\nconst x = 1\nlet keep = 2\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "a.js", "/*\n inside\n*/\nconst y = 1\nlet keep = 2\n");
    let diff = open(dir.path()).working_diff("a.js".into()).unwrap();
    let context = find(&diff, "inside");
    assert_eq!(context.kind, LineKind::Context);
    assert_eq!(texts(context, TokenKind::Comment), [" inside"]);
    let removed = find(&diff, "const x");
    assert_eq!(removed.kind, LineKind::Removed);
    assert_eq!(texts(removed, TokenKind::Keyword), ["const"]);
}

#[test]
fn commit_file_diff_has_tokens() {
    let dir = init();
    write(dir.path(), "m.py", "x = 1\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "m.py", "x = 1\ndef run():\n    return \"s\"\n");
    let id = commit_all(dir.path(), "second");
    let diff = open(dir.path()).file_diff(id, "m.py".into()).unwrap();
    assert_eq!(texts(find(&diff, "def"), TokenKind::Keyword), ["def"]);
    assert_eq!(texts(find(&diff, "return"), TokenKind::String), ["\"s\""]);
}

#[test]
fn unknown_extension_and_long_lines_have_no_tokens() {
    let dir = init();
    write(dir.path(), "a.txt", "x\n");
    write(dir.path(), "b.js", "x\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "a.txt", "const a = 1\n");
    let long = format!("const s = \"{}\"\nconst t = 1\n", "a".repeat(1200));
    write(dir.path(), "b.js", &long);
    let repo = open(dir.path());
    let plain = repo.working_diff("a.txt".into()).unwrap();
    assert!(lines(&plain).iter().all(|l| l.tokens.is_empty()));
    let diff = repo.working_diff("b.js".into()).unwrap();
    assert!(find(&diff, "aaaa").tokens.is_empty());
    assert!(!find(&diff, "const t").tokens.is_empty());
}

#[test]
fn diff_over_five_thousand_lines_has_no_tokens() {
    let dir = init();
    write(dir.path(), "big.js", "x\n");
    commit_all(dir.path(), "base");
    let body: String = (0..5001).map(|i| format!("const v{i} = {i}\n")).collect();
    write(dir.path(), "big.js", &body);
    let diff = open(dir.path()).working_diff("big.js".into()).unwrap();
    assert!(lines(&diff).iter().all(|l| l.tokens.is_empty()));
    write(dir.path(), "big.js", &body.lines().take(100).collect::<Vec<_>>().join("\n"));
    let small = open(dir.path()).working_diff("big.js".into()).unwrap();
    assert!(lines(&small).iter().any(|l| !l.tokens.is_empty()));
}

#[test]
fn every_supported_extension_produces_tokens() {
    let samples: &[(&str, &str)] = &[
        ("a.ts", "const a: number = 1; // c\n"),
        ("a.tsx", "const a = <div className=\"x\">hi</div>; // c\n"),
        ("a.js", "const a = 'x'; // c\n"),
        ("a.jsx", "const a = <div className=\"x\">hi</div>; // c\n"),
        ("a.json", "{\"a\": 1, \"b\": \"x\"}\n"),
        ("a.swift", "let a = \"x\" // c\n"),
        ("a.kt", "val a = \"x\" // c\n"),
        ("a.java", "class A { int a = 1; String s = \"x\"; } // c\n"),
        ("a.rs", "fn main() { let a = \"x\"; } // c\n"),
        ("a.py", "def f(): return \"x\"  # c\n"),
        ("a.rb", "def f; \"x\"; end # c\n"),
        ("a.go", "package main\nfunc main() { a := \"x\" } // c\n"),
        ("a.css", ".a { color: red; } /* c */\n"),
        ("a.scss", "$a: 1; .a { color: red; } // c\n"),
        ("a.html", "<div class=\"a\">x</div><!-- c -->\n"),
        ("a.md", "# Title\n\n```js\nconst a = 1\n```\n"),
        ("a.yml", "a: 'x' # c\nb: 1\n"),
        ("a.yaml", "a: 'x' # c\nb: 1\n"),
        ("a.sh", "if [ -f a ]; then echo \"x\"; fi # c\n"),
        ("a.m", "@interface A : NSObject\n@end // c\nint a = 1;\n"),
        ("a.h", "#include <a.h>\nint a = 1; // c\n"),
        ("a.c", "int main() { return 1; } // c\n"),
        ("a.cpp", "class A { int a = 1; }; // c\n"),
    ];
    let dir = init();
    write(dir.path(), "seed.txt", "x\n");
    commit_all(dir.path(), "base");
    let repo = open(dir.path());
    for (name, body) in samples {
        write(dir.path(), name, body);
        let diff = repo.working_diff((*name).into()).unwrap();
        let tokens: usize = lines(&diff).iter().map(|l| l.tokens.len()).sum();
        assert!(tokens > 0, "{name} produced no tokens");
    }
}

fn file_repo() -> (tempfile::TempDir, String, String) {
    let dir = init();
    write(dir.path(), "f.ts", "const a = 1\nconst b = \"é\"\nconst c = 3\n");
    let first = commit_all(dir.path(), "first");
    write(dir.path(), "f.ts", "const a = 1\nconst b = \"é\"\nconst c = 3\nconst d = 4\n");
    let second = commit_all(dir.path(), "second");
    (dir, first, second)
}

#[test]
fn file_lines_at_commit_and_parent() {
    let (dir, _, second) = file_repo();
    let repo = open(dir.path());
    let new = repo
        .file_lines(Some(second.clone()), "f.ts".into(), Side::New, 2, 2)
        .unwrap();
    assert_eq!(new.total, 4);
    let texts: Vec<&str> = new.lines.iter().map(|l| l.text.as_str()).collect();
    assert_eq!(texts, ["const b = \"é\"", "const c = 3"]);
    assert!(new.lines[0].tokens.iter().any(|t| t.kind == TokenKind::Keyword));
    let string = new.lines[0]
        .tokens
        .iter()
        .find(|t| t.kind == TokenKind::String)
        .unwrap();
    assert_eq!((string.range.start, string.range.length), (10, 3));
    let old = repo
        .file_lines(Some(second), "f.ts".into(), Side::Old, 1, 100)
        .unwrap();
    assert_eq!(old.total, 3);
    assert_eq!(old.lines.len(), 3);
}

#[test]
fn file_lines_in_working_copy_and_head() {
    let (dir, _, _) = file_repo();
    write(dir.path(), "f.ts", "const a = 1\nlet z = 0\n");
    let repo = open(dir.path());
    let new = repo
        .file_lines(None, "f.ts".into(), Side::New, 1, 10)
        .unwrap();
    assert_eq!(new.total, 2);
    assert_eq!(new.lines[1].text, "let z = 0");
    let old = repo
        .file_lines(None, "f.ts".into(), Side::Old, 4, 1)
        .unwrap();
    assert_eq!(old.total, 4);
    assert_eq!(old.lines[0].text, "const d = 4");
}

#[test]
fn file_lines_bounds_and_missing_files() {
    let (dir, first, _) = file_repo();
    let repo = open(dir.path());
    let past = repo
        .file_lines(Some(first.clone()), "f.ts".into(), Side::New, 4, 20)
        .unwrap();
    assert_eq!((past.total, past.lines.len()), (3, 0));
    let zero = repo
        .file_lines(Some(first.clone()), "f.ts".into(), Side::New, 0, 2)
        .unwrap();
    assert_eq!(zero.lines.len(), 2);
    assert_eq!(zero.lines[0].text, "const a = 1");
    let tail = repo
        .file_lines(Some(first.clone()), "f.ts".into(), Side::New, 3, 20)
        .unwrap();
    assert_eq!(tail.lines.len(), 1);
    let added_old = repo
        .file_lines(Some(first), "f.ts".into(), Side::Old, 1, 5)
        .unwrap();
    assert_eq!((added_old.total, added_old.lines.len()), (0, 0));
    let missing = repo
        .file_lines(None, "nope.ts".into(), Side::New, 1, 5)
        .unwrap();
    assert_eq!(missing.total, 0);
}

#[test]
fn warm_up_is_repeatable() {
    glance_core::warm_up_highlighting();
    glance_core::warm_up_highlighting();
}

#[test]
fn comment_style_follows_the_detected_language() {
    let line = |token: &str| {
        Some(CommentStyle::Line {
            token: token.to_string(),
        })
    };
    let block = |open: &str, close: &str| {
        Some(CommentStyle::Block {
            open: open.to_string(),
            close: close.to_string(),
        })
    };
    assert_eq!(comment_style("src/a.ts".into()), line("//"));
    assert_eq!(comment_style("App.Swift".into()), line("//"));
    assert_eq!(comment_style("x/run.py".into()), line("#"));
    assert_eq!(comment_style("ci.yml".into()), line("#"));
    assert_eq!(comment_style("s.css".into()), block("/*", "*/"));
    assert_eq!(comment_style("index.html".into()), block("<!--", "-->"));
    assert_eq!(comment_style("package.json".into()), None);
    assert_eq!(comment_style("notes.txt".into()), None);
    assert_eq!(comment_style("Makefile".into()), None);
}

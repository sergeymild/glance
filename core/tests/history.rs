use std::path::Path;
use std::process::Command;

use glance_core::{CoreError, FileStatus, LineKind, Repo, TextRange};
use tempfile::TempDir;

fn git(dir: &Path, args: &[&str]) -> String {
    let output = Command::new("git")
        .args(args)
        .current_dir(dir)
        .env("GIT_AUTHOR_NAME", "Ann Author")
        .env("GIT_AUTHOR_EMAIL", "ann@example.com")
        .env("GIT_COMMITTER_NAME", "Ann Author")
        .env("GIT_COMMITTER_EMAIL", "ann@example.com")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_SYSTEM", "/dev/null")
        .output()
        .expect("git runs");
    assert!(
        output.status.success(),
        "git {args:?}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}

fn init() -> TempDir {
    let dir = tempfile::tempdir().unwrap();
    git(dir.path(), &["init", "-q", "-b", "main"]);
    dir
}

fn write(dir: &Path, name: &str, content: &[u8]) {
    let path = dir.join(name);
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).unwrap();
    }
    std::fs::write(path, content).unwrap();
}

fn commit_all(dir: &Path, message: &str, time: &str) -> String {
    git(dir, &["add", "-A"]);
    let output = Command::new("git")
        .args(["commit", "-q", "-m", message])
        .current_dir(dir)
        .env("GIT_AUTHOR_NAME", "Ann Author")
        .env("GIT_AUTHOR_EMAIL", "ann@example.com")
        .env("GIT_COMMITTER_NAME", "Ann Author")
        .env("GIT_COMMITTER_EMAIL", "ann@example.com")
        .env("GIT_AUTHOR_DATE", time)
        .env("GIT_COMMITTER_DATE", time)
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_SYSTEM", "/dev/null")
        .output()
        .unwrap();
    assert!(output.status.success());
    git(dir, &["rev-parse", "HEAD"])
}

fn open(dir: &TempDir) -> std::sync::Arc<Repo> {
    Repo::open(dir.path().to_string_lossy().into_owned()).unwrap()
}

#[test]
fn log_order_summary_and_head() {
    let dir = init();
    write(dir.path(), "a.txt", b"one\n");
    let first = commit_all(dir.path(), "first commit", "2024-01-01T10:00:00+00:00");
    write(dir.path(), "a.txt", b"two\n");
    let second = commit_all(
        dir.path(),
        "second commit\n\nlong body\nsecond line",
        "2024-01-02T10:00:00+00:00",
    );
    write(dir.path(), "a.txt", b"three\n");
    let third = commit_all(dir.path(), "third commit", "2024-01-03T10:00:00+00:00");

    let repo = open(&dir);
    let log = repo.log(0, 10).unwrap();
    let ids: Vec<_> = log.iter().map(|c| c.id.clone()).collect();
    assert_eq!(ids, vec![third.clone(), second.clone(), first.clone()]);
    assert_eq!(log[0].summary, "third commit");
    assert_eq!(log[1].summary, "second commit");
    assert_eq!(log[0].short_id, &third[..7]);
    assert_eq!(log[0].author_name, "Ann Author");
    assert_eq!(log[0].author_email, "ann@example.com");
    assert_eq!(log[2].time_unix, 1704103200);

    let page = repo.log(1, 1).unwrap();
    assert_eq!(page.len(), 1);
    assert_eq!(page[0].id, second);

    let head = repo.head().unwrap();
    assert_eq!(head.sha, third);
    assert_eq!(head.branch.as_deref(), Some("main"));
    assert_eq!(repo.name(), dir.path().file_name().unwrap().to_string_lossy());
}

#[test]
fn commit_detail_body_and_short_id_lookup() {
    let dir = init();
    write(dir.path(), "a.txt", b"one\n");
    let id = commit_all(
        dir.path(),
        "subject line\n\n  body text\nmore body\n\n",
        "2024-01-01T10:00:00+00:00",
    );
    let repo = open(&dir);
    let detail = repo.commit(id[..8].to_string()).unwrap();
    assert_eq!(detail.id, id);
    assert_eq!(detail.summary, "subject line");
    assert_eq!(detail.body, "body text\nmore body");
}

#[test]
fn root_commit_has_only_added_files() {
    let dir = init();
    write(dir.path(), "b.txt", b"b\n");
    write(dir.path(), "dir/a.txt", b"a\nb\n");
    let id = commit_all(dir.path(), "root", "2024-01-01T10:00:00+00:00");
    let repo = open(&dir);
    let detail = repo.commit(id.clone()).unwrap();
    let files: Vec<_> = detail
        .files
        .iter()
        .map(|f| (f.path.as_str(), f.status))
        .collect();
    assert_eq!(
        files,
        vec![("b.txt", FileStatus::Added), ("dir/a.txt", FileStatus::Added)]
    );
    let stats = repo.commit_stats(id.clone()).unwrap();
    assert_eq!((stats.additions, stats.deletions), (3, 0));
    let diff = repo.file_diff(id, "dir/a.txt".into()).unwrap();
    assert_eq!(diff.hunks.len(), 1);
    assert_eq!(diff.hunks[0].header, "@@ -0,0 +1,2 @@");
    assert_eq!(diff.hunks[0].old_start, 0);
    assert_eq!(diff.hunks[0].new_lines, 2);
    assert!(diff.hunks[0].lines.iter().all(|l| l.kind == LineKind::Added));
}

#[test]
fn statuses_added_modified_deleted_renamed() {
    let dir = init();
    let body: String = (1..=30).map(|i| format!("line number {i}\n")).collect();
    write(dir.path(), "keep.txt", b"keep\n");
    write(dir.path(), "gone.txt", b"gone\n");
    write(dir.path(), "old_name.txt", body.as_bytes());
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");

    write(dir.path(), "keep.txt", b"keep\nmore\n");
    std::fs::remove_file(dir.path().join("gone.txt")).unwrap();
    std::fs::remove_file(dir.path().join("old_name.txt")).unwrap();
    let renamed = body.replace("line number 7\n", "line number seven\n");
    write(dir.path(), "sub/new_name.txt", renamed.as_bytes());
    write(dir.path(), "fresh.txt", b"fresh\n");
    let id = commit_all(dir.path(), "changes", "2024-01-02T10:00:00+00:00");

    let repo = open(&dir);
    let detail = repo.commit(id.clone()).unwrap();
    let files: Vec<_> = detail
        .files
        .iter()
        .map(|f| (f.path.as_str(), f.old_path.as_deref(), f.status))
        .collect();
    assert_eq!(
        files,
        vec![
            ("fresh.txt", None, FileStatus::Added),
            ("gone.txt", None, FileStatus::Deleted),
            ("keep.txt", None, FileStatus::Modified),
            (
                "sub/new_name.txt",
                Some("old_name.txt"),
                FileStatus::Renamed
            ),
        ]
    );
    let diff = repo.file_diff(id, "sub/new_name.txt".into()).unwrap();
    assert_eq!(diff.old_path.as_deref(), Some("old_name.txt"));
    assert_eq!(diff.hunks.len(), 1);
}

#[test]
fn file_diff_numbers_hunks_and_header_text() {
    let dir = init();
    let mut lines: Vec<String> = Vec::new();
    lines.push("fn alpha() {".into());
    for i in 1..=40 {
        lines.push(format!("    let v{i} = {i};"));
    }
    lines.push("}".into());
    lines.push("fn beta() {".into());
    for i in 1..=40 {
        lines.push(format!("    let w{i} = {i};"));
    }
    lines.push("}".into());
    let original = lines.join("\n") + "\n";
    write(dir.path(), "code.rs", original.as_bytes());
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");

    let mut changed = lines.clone();
    changed[5] = "    let v5 = 500;".into();
    changed.insert(8, "    let inserted = true;".into());
    changed[60] = "    let w18 = 1800;".into();
    let updated = changed.join("\n") + "\n";
    write(dir.path(), "code.rs", updated.as_bytes());
    let id = commit_all(dir.path(), "edit", "2024-01-02T10:00:00+00:00");

    let repo = open(&dir);
    let diff = repo.file_diff(id.clone(), "code.rs".into()).unwrap();
    assert!(!diff.is_binary);
    assert_eq!(diff.hunks.len(), 2);

    let first = &diff.hunks[0];
    assert_eq!(first.header, "@@ -3,9 +3,10 @@ fn alpha() {");
    assert_eq!((first.old_start, first.old_lines), (3, 9));
    assert_eq!((first.new_start, first.new_lines), (3, 10));
    assert_eq!(first.lines[0].kind, LineKind::Context);
    assert_eq!((first.lines[0].old_no, first.lines[0].new_no), (Some(3), Some(3)));
    assert_eq!(first.lines[0].text, "    let v2 = 2;");
    let removed = first
        .lines
        .iter()
        .find(|l| l.kind == LineKind::Removed)
        .unwrap();
    assert_eq!(removed.text, "    let v5 = 5;");
    assert_eq!((removed.old_no, removed.new_no), (Some(6), None));
    let inserted = first
        .lines
        .iter()
        .find(|l| l.text == "    let inserted = true;")
        .unwrap();
    assert_eq!(inserted.kind, LineKind::Added);
    assert_eq!((inserted.old_no, inserted.new_no), (None, Some(9)));

    let second = &diff.hunks[1];
    assert!(second.header.starts_with("@@ -"));
    assert!(second.header.ends_with("@@ fn beta() {"), "{}", second.header);
    let counts = |h: &glance_core::Hunk| {
        let old = h.lines.iter().filter(|l| l.kind != LineKind::Added).count();
        let new = h.lines.iter().filter(|l| l.kind != LineKind::Removed).count();
        (old as u32, new as u32)
    };
    assert_eq!(counts(first), (first.old_lines, first.new_lines));
    assert_eq!(counts(second), (second.old_lines, second.new_lines));

    let expected = git(
        dir.path(),
        &["diff", "-U3", &format!("{id}~1"), &id, "--", "code.rs"],
    );
    let git_headers: Vec<_> = expected
        .lines()
        .filter(|l| l.starts_with("@@"))
        .collect();
    assert_eq!(git_headers.len(), 2);
    for (ours, theirs) in diff.hunks.iter().zip(&git_headers) {
        let context = theirs.splitn(3, "@@").nth(2).unwrap().trim();
        let our_context = ours.header.splitn(3, "@@").nth(2).unwrap().trim();
        assert_eq!(our_context, context);
    }
}

#[test]
fn word_highlights_in_utf16_units() {
    let dir = init();
    write(dir.path(), "t.txt", "привет мир 🙂 end\nsame\n".as_bytes());
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");
    write(dir.path(), "t.txt", "привет земля 🙂 end\nsame\n".as_bytes());
    let id = commit_all(dir.path(), "edit", "2024-01-02T10:00:00+00:00");

    let repo = open(&dir);
    let diff = repo.file_diff(id, "t.txt".into()).unwrap();
    let lines = &diff.hunks[0].lines;
    let removed = lines.iter().find(|l| l.kind == LineKind::Removed).unwrap();
    let added = lines.iter().find(|l| l.kind == LineKind::Added).unwrap();
    assert_eq!(removed.highlights, vec![TextRange { start: 7, length: 3 }]);
    assert_eq!(added.highlights, vec![TextRange { start: 7, length: 5 }]);

    let emoji_dir = init();
    write(emoji_dir.path(), "e.txt", "🙂 a b\n".as_bytes());
    commit_all(emoji_dir.path(), "base", "2024-01-01T10:00:00+00:00");
    write(emoji_dir.path(), "e.txt", "🙂 a c\n".as_bytes());
    let id = commit_all(emoji_dir.path(), "edit", "2024-01-02T10:00:00+00:00");
    let diff = open(&emoji_dir).file_diff(id, "e.txt".into()).unwrap();
    let added = diff.hunks[0]
        .lines
        .iter()
        .find(|l| l.kind == LineKind::Added)
        .unwrap();
    assert_eq!(added.highlights, vec![TextRange { start: 5, length: 1 }]);
}

#[test]
fn binary_file_has_no_hunks() {
    let dir = init();
    write(dir.path(), "img.bin", &[0, 1, 2, 3, 0, 255]);
    write(dir.path(), "t.txt", b"text\n");
    let id = commit_all(dir.path(), "bin", "2024-01-01T10:00:00+00:00");
    let repo = open(&dir);
    let diff = repo.file_diff(id.clone(), "img.bin".into()).unwrap();
    assert!(diff.is_binary);
    assert!(diff.hunks.is_empty());
    let stats = repo.commit_stats(id).unwrap();
    assert_eq!((stats.additions, stats.deletions), (1, 0));
}

#[test]
fn commit_stats_counts_additions_and_deletions() {
    let dir = init();
    write(dir.path(), "a.txt", b"1\n2\n3\n4\n");
    write(dir.path(), "b.txt", b"x\ny\n");
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");
    write(dir.path(), "a.txt", b"1\n2 changed\n3\n4\n5\n");
    std::fs::remove_file(dir.path().join("b.txt")).unwrap();
    let id = commit_all(dir.path(), "edit", "2024-01-02T10:00:00+00:00");
    let stats = open(&dir).commit_stats(id.clone()).unwrap();
    let expected = git(dir.path(), &["diff", "--numstat", &format!("{id}~1"), &id]);
    let (mut add, mut del) = (0u32, 0u32);
    for line in expected.lines() {
        let mut parts = line.split('\t');
        add += parts.next().unwrap().parse::<u32>().unwrap();
        del += parts.next().unwrap().parse::<u32>().unwrap();
    }
    assert_eq!((stats.additions, stats.deletions), (add, del));
    assert_eq!((add, del), (2, 3));
}

#[test]
fn errors_are_git_errors() {
    let dir = init();
    write(dir.path(), "a.txt", b"one\n");
    let id = commit_all(dir.path(), "one", "2024-01-01T10:00:00+00:00");
    let repo = open(&dir);
    assert!(matches!(
        repo.commit("deadbeef".into()),
        Err(CoreError::Git { .. })
    ));
    assert!(matches!(
        repo.file_diff(id, "missing.txt".into()),
        Err(CoreError::Git { .. })
    ));
    let missing = tempfile::tempdir().unwrap();
    assert!(Repo::open(missing.path().to_string_lossy().into_owned()).is_err());
}

fn git_headers(dir: &Path, id: &str, file: &str) -> Vec<String> {
    git(
        dir,
        &["diff", "-U3", &format!("{id}~1"), id, "--", file],
    )
    .lines()
    .filter(|l| l.starts_with("@@"))
    .map(str::to_string)
    .collect()
}

#[test]
fn headers_match_git_including_one_line_hunks() {
    let dir = init();
    write(dir.path(), "one.txt", b"old\n");
    let many: String = (1..=40).map(|i| format!("row {i}\n")).collect();
    write(dir.path(), "many.txt", many.as_bytes());
    write(dir.path(), "gone.txt", b"x\n");
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");

    write(dir.path(), "one.txt", b"new\n");
    let edited = many
        .replace("row 3\n", "row three\n")
        .replace("row 20\n", "row 20\nrow 20b\n")
        .replace("row 40\n", "");
    write(dir.path(), "many.txt", edited.as_bytes());
    write(dir.path(), "gone.txt", b"");
    write(dir.path(), "fresh.txt", b"only\n");
    let id = commit_all(dir.path(), "edit", "2024-01-02T10:00:00+00:00");

    let repo = open(&dir);
    for file in ["one.txt", "many.txt", "gone.txt", "fresh.txt"] {
        let diff = repo.file_diff(id.clone(), file.into()).unwrap();
        let ours: Vec<_> = diff.hunks.iter().map(|h| h.header.clone()).collect();
        let theirs = git_headers(dir.path(), &id, file);
        assert!(!theirs.is_empty(), "{file}");
        assert_eq!(ours, theirs, "{file}");
    }
    let one = repo.file_diff(id, "one.txt".into()).unwrap();
    assert_eq!(one.hunks[0].header, "@@ -1 +1 @@");
}

#[test]
fn no_newline_at_end_of_file_is_flagged() {
    let dir = init();
    write(dir.path(), "a.txt", b"keep\nlast");
    write(dir.path(), "b.txt", b"keep\nlast\n");
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");
    write(dir.path(), "a.txt", b"keep\nlast\n");
    write(dir.path(), "b.txt", b"keep\nlast");
    let id = commit_all(dir.path(), "edit", "2024-01-02T10:00:00+00:00");

    let repo = open(&dir);
    let flags = |file: &str| -> Vec<(LineKind, bool)> {
        repo.file_diff(id.clone(), file.into())
            .unwrap()
            .hunks
            .iter()
            .flat_map(|h| h.lines.iter().map(|l| (l.kind, l.no_newline)))
            .collect()
    };
    assert_eq!(
        flags("a.txt"),
        vec![
            (LineKind::Context, false),
            (LineKind::Removed, true),
            (LineKind::Added, false),
        ]
    );
    assert_eq!(
        flags("b.txt"),
        vec![
            (LineKind::Context, false),
            (LineKind::Removed, false),
            (LineKind::Added, true),
        ]
    );
    let raw = git(dir.path(), &["diff", &format!("{id}~1"), &id, "--", "a.txt"]);
    assert_eq!(raw.matches("\\ No newline at end of file").count(), 1);
}

#[test]
fn body_keeps_trailers() {
    let dir = init();
    write(dir.path(), "a.txt", b"one\n");
    let id = commit_all(
        dir.path(),
        "subject\n\nwhy it changed\n\nSigned-off-by: Ann Author <ann@example.com>\nCo-authored-by: Bob <bob@example.com>",
        "2024-01-01T10:00:00+00:00",
    );
    let detail = open(&dir).commit(id).unwrap();
    assert_eq!(
        detail.body,
        "why it changed\n\nSigned-off-by: Ann Author <ann@example.com>\nCo-authored-by: Bob <bob@example.com>"
    );
}

#[test]
fn empty_repository_opens_with_unborn_head() {
    let dir = init();
    let repo = open(&dir);
    let head = repo.head().unwrap();
    assert_eq!(head.sha, "");
    assert_eq!(head.branch.as_deref(), Some("main"));
    assert!(repo.log(0, 10).unwrap().is_empty());
}

#[test]
fn paging_is_stable_when_head_moves() {
    let dir = init();
    let mut ids = Vec::new();
    for i in 0..6 {
        write(dir.path(), "a.txt", format!("{i}\n").as_bytes());
        ids.push(commit_all(
            dir.path(),
            &format!("commit {i}"),
            &format!("2024-01-0{}T10:00:00+00:00", i + 1),
        ));
    }
    ids.reverse();
    let repo = open(&dir);
    let first = repo.log(0, 2).unwrap();
    assert_eq!(first.iter().map(|c| &c.id).collect::<Vec<_>>(), [&ids[0], &ids[1]]);

    write(dir.path(), "a.txt", b"newest\n");
    let newest = commit_all(dir.path(), "newest", "2024-02-01T10:00:00+00:00");

    let second = repo.log(2, 2).unwrap();
    assert_eq!(second.iter().map(|c| &c.id).collect::<Vec<_>>(), [&ids[2], &ids[3]]);
    let rest = repo.log(4, 10).unwrap();
    assert_eq!(rest.iter().map(|c| &c.id).collect::<Vec<_>>(), [&ids[4], &ids[5]]);

    let fresh = repo.log(0, 2).unwrap();
    assert_eq!(fresh[0].id, newest);
    assert_eq!(fresh[1].id, ids[0]);
}

#[test]
fn line_counts_cover_the_whole_files() {
    let dir = init();
    write(dir.path(), "a.txt", b"1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n");
    commit_all(dir.path(), "base", "2024-01-01T10:00:00+00:00");
    write(dir.path(), "a.txt", b"1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n");
    let id = commit_all(dir.path(), "edit", "2024-01-02T10:00:00+00:00");

    let repo = open(&dir);
    let diff = repo.file_diff(id, "a.txt".into()).unwrap();
    assert_eq!(diff.old_line_count, 10);
    assert_eq!(diff.new_line_count, 12);
    let last = diff.hunks.last().unwrap();
    assert_eq!(last.new_start + last.new_lines - 1, diff.new_line_count);
}

#[test]
fn big_blob_is_too_large_in_commit_diff() {
    let dir = init();
    write(dir.path(), "big.txt", &vec![b'a'; 6 * 1024 * 1024]);
    write(dir.path(), "t.txt", b"text\n");
    let id = commit_all(dir.path(), "big", "2024-01-01T10:00:00+00:00");
    let repo = open(&dir);
    let diff = repo.file_diff(id.clone(), "big.txt".into()).unwrap();
    assert!(diff.too_large && diff.is_binary);
    assert!(diff.hunks.is_empty());
    assert!(!repo.file_diff(id.clone(), "t.txt".into()).unwrap().too_large);
    let stats = repo.commit_stats(id).unwrap();
    assert_eq!((stats.additions, stats.deletions), (1, 0));
}

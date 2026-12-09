use std::path::Path;
use std::process::Command;

use glance_core::{LineKind, Repo, WorkingChange, WorkingStatus};
use tempfile::TempDir;

fn run(dir: &Path, args: &[&str]) -> std::process::Output {
    Command::new("git")
        .args(args)
        .current_dir(dir)
        .env("GIT_AUTHOR_NAME", "Ann Author")
        .env("GIT_AUTHOR_EMAIL", "ann@example.com")
        .env("GIT_COMMITTER_NAME", "Ann Author")
        .env("GIT_COMMITTER_EMAIL", "ann@example.com")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_SYSTEM", "/dev/null")
        .env("GIT_ALLOW_PROTOCOL", "file")
        .output()
        .expect("git runs")
}

fn git(dir: &Path, args: &[&str]) -> String {
    let output = run(dir, args);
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

fn commit_all(dir: &Path, message: &str) {
    git(dir, &["add", "-A"]);
    git(dir, &["commit", "-q", "-m", message]);
}

fn open(dir: &TempDir) -> std::sync::Arc<Repo> {
    Repo::open(dir.path().to_string_lossy().into_owned()).unwrap()
}

fn summary(changes: &[WorkingChange]) -> Vec<(String, Option<String>, WorkingStatus)> {
    changes
        .iter()
        .map(|c| (c.path.clone(), c.old_path.clone(), c.status))
        .collect()
}

fn entry(path: &str, status: WorkingStatus) -> (String, Option<String>, WorkingStatus) {
    (path.to_string(), None, status)
}

#[test]
fn staged_new_file_is_new() {
    let dir = init();
    write(dir.path(), "base.txt", b"base\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "added.txt", b"one\ntwo\n");
    git(dir.path(), &["add", "added.txt"]);

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("added.txt", WorkingStatus::New)]
    );
    let diff = repo.working_diff("added.txt".into()).unwrap();
    assert_eq!(diff.old_line_count, 0);
    assert_eq!(diff.new_line_count, 2);
    assert_eq!(diff.hunks.len(), 1);
    assert_eq!(diff.hunks[0].header, "@@ -0,0 +1,2 @@");
    let lines = &diff.hunks[0].lines;
    assert!(lines.iter().all(|l| l.kind == LineKind::Added));
    assert_eq!(lines[1].new_no, Some(2));
}

#[test]
fn untracked_directory_lists_individual_files() {
    let dir = init();
    write(dir.path(), "base.txt", b"base\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "newdir/b.txt", b"b\n");
    write(dir.path(), "newdir/deep/a.txt", b"a\n");
    write(dir.path(), "top.txt", b"top\n");

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [
            entry("newdir/b.txt", WorkingStatus::Untracked),
            entry("newdir/deep/a.txt", WorkingStatus::Untracked),
            entry("top.txt", WorkingStatus::Untracked),
        ]
    );
    let diff = repo.working_diff("newdir/deep/a.txt".into()).unwrap();
    assert_eq!(diff.new_line_count, 1);
    assert_eq!(diff.hunks[0].lines[0].text, "a");
}

#[test]
fn modified_staged_and_unstaged_is_one_entry() {
    let dir = init();
    write(
        dir.path(),
        "a.txt",
        b"1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\n16\n17\n18\n19\n20\n",
    );
    commit_all(dir.path(), "base");
    write(
        dir.path(),
        "a.txt",
        b"1\n2\nthree\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\n16\n17\n18\n19\n20\n",
    );
    git(dir.path(), &["add", "a.txt"]);
    write(
        dir.path(),
        "a.txt",
        b"1\n2\nthree\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\nsixteen\n17\n18\n19\n20\n",
    );

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("a.txt", WorkingStatus::Modified)]
    );
    let diff = repo.working_diff("a.txt".into()).unwrap();
    assert_eq!(diff.old_line_count, 20);
    assert_eq!(diff.new_line_count, 20);
    assert_eq!(diff.hunks.len(), 2);
    let removed: Vec<_> = diff
        .hunks
        .iter()
        .flat_map(|h| &h.lines)
        .filter(|l| l.kind == LineKind::Removed)
        .map(|l| (l.old_no, l.text.clone()))
        .collect();
    assert_eq!(
        removed,
        [(Some(3), "3".to_string()), (Some(16), "16".to_string())]
    );
    let added: Vec<_> = diff
        .hunks
        .iter()
        .flat_map(|h| &h.lines)
        .filter(|l| l.kind == LineKind::Added)
        .map(|l| (l.new_no, l.text.clone()))
        .collect();
    assert_eq!(
        added,
        [
            (Some(3), "three".to_string()),
            (Some(16), "sixteen".to_string())
        ]
    );
    assert!(diff
        .hunks
        .iter()
        .flat_map(|h| &h.lines)
        .filter(|l| l.kind != LineKind::Context)
        .all(|l| !l.highlights.is_empty()));
}

#[test]
fn deleted_file_diffs_against_empty() {
    let dir = init();
    write(dir.path(), "gone.txt", b"x\ny\n");
    write(dir.path(), "keep.txt", b"k\n");
    commit_all(dir.path(), "base");
    std::fs::remove_file(dir.path().join("gone.txt")).unwrap();

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("gone.txt", WorkingStatus::Deleted)]
    );
    let diff = repo.working_diff("gone.txt".into()).unwrap();
    assert_eq!(diff.old_line_count, 2);
    assert_eq!(diff.new_line_count, 0);
    assert_eq!(diff.hunks[0].header, "@@ -1,2 +0,0 @@");
    assert!(diff.hunks[0]
        .lines
        .iter()
        .all(|l| l.kind == LineKind::Removed));
}

#[test]
fn staged_rename_keeps_old_path() {
    let dir = init();
    let body = "line one\nline two\nline three\nline four\nline five\n";
    write(dir.path(), "old.txt", body.as_bytes());
    commit_all(dir.path(), "base");
    git(dir.path(), &["mv", "old.txt", "new.txt"]);
    write(
        dir.path(),
        "new.txt",
        format!("{body}line six\n").as_bytes(),
    );

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [(
            "new.txt".to_string(),
            Some("old.txt".to_string()),
            WorkingStatus::Renamed
        )]
    );
    let diff = repo.working_diff("new.txt".into()).unwrap();
    assert_eq!(diff.old_path.as_deref(), Some("old.txt"));
    assert_eq!(diff.old_line_count, 5);
    assert_eq!(diff.new_line_count, 6);
    let changed: Vec<_> = diff
        .hunks
        .iter()
        .flat_map(|h| &h.lines)
        .filter(|l| l.kind != LineKind::Context)
        .collect();
    assert_eq!(changed.len(), 1);
    assert_eq!(changed[0].text, "line six");
    assert_eq!(changed[0].new_no, Some(6));
}

#[test]
fn file_replaced_by_symlink_is_typechange() {
    let dir = init();
    write(dir.path(), "target.txt", b"t\n");
    write(dir.path(), "link", b"plain\n");
    commit_all(dir.path(), "base");
    std::fs::remove_file(dir.path().join("link")).unwrap();
    std::os::unix::fs::symlink("target.txt", dir.path().join("link")).unwrap();

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("link", WorkingStatus::TypeChanged)]
    );
    let diff = repo.working_diff("link".into()).unwrap();
    let lines = &diff.hunks[0].lines;
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[0].kind, LineKind::Removed);
    assert_eq!(lines[0].text, "plain");
    assert_eq!(lines[1].kind, LineKind::Added);
    assert_eq!(lines[1].text, "target.txt");
    assert!(lines[1].no_newline);
}

#[test]
fn failed_merge_reports_conflict_with_markers() {
    let dir = init();
    write(dir.path(), "c.txt", b"base\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "side"]);
    write(dir.path(), "c.txt", b"side\n");
    commit_all(dir.path(), "side");
    git(dir.path(), &["checkout", "-q", "main"]);
    write(dir.path(), "c.txt", b"main\n");
    commit_all(dir.path(), "main");
    assert!(!run(dir.path(), &["merge", "side"]).status.success());

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("c.txt", WorkingStatus::Conflicted)]
    );
    let diff = repo.working_diff("c.txt".into()).unwrap();
    let text: Vec<_> = diff
        .hunks
        .iter()
        .flat_map(|h| &h.lines)
        .map(|l| l.text.as_str())
        .collect();
    assert!(text.iter().any(|t| t.starts_with("<<<<<<<")));
    assert!(text.contains(&"side"));
}

#[test]
fn unborn_head_lists_everything_as_new_or_untracked() {
    let dir = init();
    write(dir.path(), "staged.txt", b"s\n");
    write(dir.path(), "loose.txt", b"l\n");
    git(dir.path(), &["add", "staged.txt"]);

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [
            entry("loose.txt", WorkingStatus::Untracked),
            entry("staged.txt", WorkingStatus::New),
        ]
    );
    let diff = repo.working_diff("staged.txt".into()).unwrap();
    assert_eq!(diff.new_line_count, 1);
    assert_eq!(diff.hunks[0].lines[0].text, "s");
}

#[test]
fn binary_file_has_no_hunks() {
    let dir = init();
    write(dir.path(), "b.bin", &[1, 2, 0, 3]);
    commit_all(dir.path(), "base");
    write(dir.path(), "b.bin", &[1, 2, 0, 4, 5]);

    let repo = open(&dir);
    let diff = repo.working_diff("b.bin".into()).unwrap();
    assert!(diff.is_binary);
    assert!(diff.hunks.is_empty());
}

#[test]
fn missing_trailing_newline_is_flagged() {
    let dir = init();
    write(dir.path(), "n.txt", b"a\nb\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "n.txt", b"a\nb");

    let repo = open(&dir);
    let diff = repo.working_diff("n.txt".into()).unwrap();
    let lines = &diff.hunks[0].lines;
    let added = lines.iter().find(|l| l.kind == LineKind::Added).unwrap();
    assert_eq!(added.text, "b");
    assert!(added.no_newline);
    let removed = lines.iter().find(|l| l.kind == LineKind::Removed).unwrap();
    assert!(!removed.no_newline);
    assert_eq!(diff.new_line_count, 2);
}

#[test]
fn submodule_diff_shows_subproject_commit() {
    let sub = init();
    write(sub.path(), "s.txt", b"s\n");
    commit_all(sub.path(), "sub one");
    let first = git(sub.path(), &["rev-parse", "HEAD"]);

    let dir = init();
    write(dir.path(), "a.txt", b"a\n");
    commit_all(dir.path(), "base");
    git(
        dir.path(),
        &[
            "-c",
            "protocol.file.allow=always",
            "submodule",
            "add",
            "-q",
            &sub.path().to_string_lossy(),
            "vendor",
        ],
    );
    commit_all(dir.path(), "add submodule");

    write(sub.path(), "s.txt", b"s2\n");
    commit_all(sub.path(), "sub two");
    let second = git(sub.path(), &["rev-parse", "HEAD"]);
    let inner = dir.path().join("vendor");
    git(&inner, &["fetch", "-q", "origin"]);
    git(&inner, &["checkout", "-q", &second]);

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("vendor", WorkingStatus::Modified)]
    );
    let diff = repo.working_diff("vendor".into()).unwrap();
    let lines = &diff.hunks[0].lines;
    assert_eq!(lines[0].text, format!("Subproject commit {first}"));
    assert_eq!(lines[1].text, format!("Subproject commit {second}"));

    write(&inner, "dirty.txt", b"x\n");
    let diff = repo.working_diff("vendor".into()).unwrap();
    let lines = &diff.hunks[0].lines;
    assert_eq!(lines[1].text, format!("Subproject commit {second}-dirty"));
}

#[test]
fn status_is_fresh_on_every_call() {
    let dir = init();
    write(dir.path(), "a.txt", b"a\n");
    commit_all(dir.path(), "base");
    let repo = open(&dir);
    assert!(repo.working_changes().unwrap().is_empty());
    write(dir.path(), "a.txt", b"b\n");
    assert_eq!(repo.working_changes().unwrap().len(), 1);
}

#[test]
fn paths_with_spaces_and_unicode_survive() {
    let dir = init();
    write(dir.path(), "base.txt", b"b\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "dir one/файл two.txt", b"x\n");

    let repo = open(&dir);
    assert_eq!(
        summary(&repo.working_changes().unwrap()),
        [entry("dir one/файл two.txt", WorkingStatus::Untracked)]
    );
    let diff = repo.working_diff("dir one/файл two.txt".into()).unwrap();
    assert_eq!(diff.hunks[0].lines[0].text, "x");
}

#[test]
fn workdir_and_git_dirs_for_plain_and_linked_worktree() {
    let dir = init();
    write(dir.path(), "a.txt", b"a\n");
    commit_all(dir.path(), "base");
    let repo = open(&dir);
    let root = dir.path().canonicalize().unwrap();
    let workdir = repo.workdir().unwrap();
    assert_eq!(Path::new(&workdir).canonicalize().unwrap(), root);
    assert_eq!(
        Path::new(&repo.git_dir()).canonicalize().unwrap(),
        root.join(".git")
    );
    assert_eq!(repo.git_dir(), repo.common_dir());

    let linked = tempfile::tempdir().unwrap();
    let linked_path = linked.path().join("wt");
    git(
        dir.path(),
        &["worktree", "add", "-q", &linked_path.to_string_lossy()],
    );
    let wt = Repo::open(linked_path.to_string_lossy().into_owned()).unwrap();
    assert_eq!(
        Path::new(&wt.common_dir()).canonicalize().unwrap(),
        root.join(".git")
    );
    assert_ne!(wt.git_dir(), wt.common_dir());
    assert!(wt.working_changes().unwrap().is_empty());
}

#[test]
fn big_working_file_is_too_large() {
    let dir = init();
    write(dir.path(), "big.txt", b"small\n");
    commit_all(dir.path(), "base");
    write(dir.path(), "big.txt", &vec![b'a'; 6 * 1024 * 1024]);
    write(dir.path(), "ok.txt", b"ok\n");

    let repo = open(&dir);
    let diff = repo.working_diff("big.txt".into()).unwrap();
    assert!(diff.too_large && diff.is_binary);
    assert!(diff.hunks.is_empty());
    let diff = repo.working_diff("ok.txt".into()).unwrap();
    assert!(!diff.too_large);
}

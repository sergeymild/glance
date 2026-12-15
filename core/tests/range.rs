mod common;

use common::{commit_all, git, init, init_at, open, write};
use glance_core::{FileStatus, LineKind};

fn lines(n: usize) -> String {
    (1..=n).map(|i| format!("line number {i}\n")).collect()
}

fn files(repo: &glance_core::Repo, base: &str, head: &str) -> Vec<(String, FileStatus)> {
    repo.range_changes(base.into(), head.into())
        .unwrap()
        .into_iter()
        .map(|f| (f.path, f.status))
        .collect()
}

#[test]
fn added_modified_deleted_against_merge_base() {
    let dir = init();
    write(dir.path(), "a.txt", "one\ntwo\n");
    write(dir.path(), "c.txt", "gone\n");
    let fork = commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    write(dir.path(), "a.txt", "one\ntwo\nthree\n");
    write(dir.path(), "b.txt", "new\n");
    git(dir.path(), &["rm", "-q", "c.txt"]);
    let head = commit_all(dir.path(), "work");

    let repo = open(dir.path());
    assert_eq!(repo.merge_base("main".into(), "feature".into()).unwrap(), fork);
    assert_eq!(repo.resolve_ref("feature".into()).unwrap(), head);
    assert!(repo.resolve_ref("nope".into()).is_err());
    assert_eq!(
        files(&repo, "main", "feature"),
        vec![
            ("a.txt".to_string(), FileStatus::Modified),
            ("b.txt".to_string(), FileStatus::Added),
            ("c.txt".to_string(), FileStatus::Deleted),
        ]
    );
    let diff = repo
        .range_file_diff("main".into(), "feature".into(), "a.txt".into())
        .unwrap();
    let added: Vec<_> = diff.hunks[0]
        .lines
        .iter()
        .filter(|l| l.kind == LineKind::Added)
        .map(|l| l.text.trim_end().to_string())
        .collect();
    assert_eq!(added, vec!["three"]);
    assert_eq!(
        repo.range_changes("main".into(), head.clone()).unwrap().len(),
        3
    );
}

#[test]
fn base_moved_ahead_shows_only_branch_changes() {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    write(dir.path(), "a.txt", "one\nfeature\n");
    commit_all(dir.path(), "feature work");
    git(dir.path(), &["checkout", "-q", "main"]);
    write(dir.path(), "later.txt", "later\n");
    write(dir.path(), "a.txt", "one\nmain\n");
    commit_all(dir.path(), "main moved");
    write(dir.path(), "later2.txt", "later\n");
    commit_all(dir.path(), "main moved again");

    let repo = open(dir.path());
    assert_eq!(
        files(&repo, "main", "feature"),
        vec![("a.txt".to_string(), FileStatus::Modified)]
    );
    let diff = repo
        .range_file_diff("main".into(), "feature".into(), "a.txt".into())
        .unwrap();
    let texts: Vec<_> = diff.hunks[0].lines.iter().map(|l| l.text.trim_end().to_string()).collect();
    assert!(texts.contains(&"feature".to_string()));
    assert!(!texts.contains(&"main".to_string()));
}

#[test]
fn rename_is_detected() {
    let dir = init();
    write(dir.path(), "old.txt", &lines(20));
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    git(dir.path(), &["mv", "old.txt", "new.txt"]);
    write(dir.path(), "new.txt", &lines(20).replace("number 7\n", "number seven\n"));
    commit_all(dir.path(), "rename");

    let repo = open(dir.path());
    let changes = repo.range_changes("main".into(), "feature".into()).unwrap();
    assert_eq!(changes.len(), 1);
    assert_eq!(changes[0].status, FileStatus::Renamed);
    assert_eq!(changes[0].path, "new.txt");
    assert_eq!(changes[0].old_path.as_deref(), Some("old.txt"));
    let diff = repo
        .range_file_diff("main".into(), "feature".into(), "new.txt".into())
        .unwrap();
    assert_eq!(diff.old_path.as_deref(), Some("old.txt"));
    assert_eq!(diff.hunks.len(), 1);
}

#[test]
fn binary_file_has_no_hunks() {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    std::fs::write(dir.path().join("blob.bin"), [0u8, 1, 2, 0, 255]).unwrap();
    commit_all(dir.path(), "binary");

    let repo = open(dir.path());
    let diff = repo
        .range_file_diff("main".into(), "feature".into(), "blob.bin".into())
        .unwrap();
    assert!(diff.is_binary);
    assert!(diff.hunks.is_empty());
}

#[test]
fn no_common_ancestor_is_an_error() {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "--orphan", "island"]);
    write(dir.path(), "b.txt", "two\n");
    commit_all(dir.path(), "island root");

    let repo = open(dir.path());
    let error = repo.merge_base("main".into(), "island".into()).err().unwrap();
    assert!(error.to_string().contains("no common ancestor"), "{error}");
    assert!(repo.range_changes("main".into(), "island".into()).is_err());
}

#[test]
fn unknown_refs_and_paths_are_errors() {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    write(dir.path(), "a.txt", "two\n");
    commit_all(dir.path(), "work");

    let repo = open(dir.path());
    let error = repo.range_changes("main".into(), "nope".into()).err().unwrap();
    assert!(error.to_string().contains("nope"), "{error}");
    assert!(repo.merge_base("nope".into(), "feature".into()).is_err());
    assert!(repo
        .range_file_diff("main".into(), "feature".into(), "missing.txt".into())
        .is_err());
}

#[test]
fn remote_branches_work_as_base_and_head() {
    let remote = tempfile::tempdir().unwrap();
    init_at(remote.path());
    write(remote.path(), "a.txt", "one\n");
    commit_all(remote.path(), "base");
    git(remote.path(), &["checkout", "-q", "-b", "topic"]);
    write(remote.path(), "t.txt", "topic\n");
    commit_all(remote.path(), "topic work");
    git(remote.path(), &["checkout", "-q", "main"]);

    let dir = tempfile::tempdir().unwrap();
    git(
        dir.path(),
        &["clone", "-q", remote.path().to_str().unwrap(), "."],
    );
    let repo = open(dir.path());
    assert_eq!(
        files(&repo, "origin/main", "origin/topic"),
        vec![("t.txt".to_string(), FileStatus::Added)]
    );
    let names = repo.branch_names().unwrap();
    assert_eq!(names, vec!["main", "origin/main", "origin/topic"]);
}

#[test]
fn default_base_prefers_origin_head_then_main_then_master() {
    let remote = tempfile::tempdir().unwrap();
    init_at(remote.path());
    write(remote.path(), "a.txt", "one\n");
    commit_all(remote.path(), "base");

    let dir = tempfile::tempdir().unwrap();
    git(
        dir.path(),
        &["clone", "-q", remote.path().to_str().unwrap(), "."],
    );
    assert_eq!(open(dir.path()).default_base().as_deref(), Some("origin/main"));

    git(dir.path(), &["branch", "-m", "main", "trunk"]);
    git(dir.path(), &["remote", "set-head", "origin", "main"]);
    assert_eq!(open(dir.path()).default_base().as_deref(), Some("origin/main"));
    git(dir.path(), &["symbolic-ref", "-d", "refs/remotes/origin/HEAD"]);
    git(dir.path(), &["update-ref", "-d", "refs/remotes/origin/main"]);
    assert_eq!(open(dir.path()).default_base(), None);
    git(dir.path(), &["branch", "-m", "trunk", "master"]);
    assert_eq!(open(dir.path()).default_base().as_deref(), Some("master"));
    git(dir.path(), &["branch", "main"]);
    assert_eq!(open(dir.path()).default_base().as_deref(), Some("main"));
}

#[test]
fn divergence_counts_commits_each_way() {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["checkout", "-q", "-b", "feature"]);
    write(dir.path(), "a.txt", "one\ntwo\n");
    let pr = commit_all(dir.path(), "work");
    write(dir.path(), "a.txt", "one\ntwo\nthree\n");
    commit_all(dir.path(), "more");
    write(dir.path(), "a.txt", "one\ntwo\nthree\nfour\n");
    commit_all(dir.path(), "even more");
    git(dir.path(), &["checkout", "-q", "main"]);
    write(dir.path(), "b.txt", "x\n");
    commit_all(dir.path(), "main moves");

    let repo = open(dir.path());
    let ahead = repo.divergence("feature".into(), pr.clone()).unwrap();
    assert_eq!((ahead.ahead, ahead.behind), (2, 0));
    let behind = repo.divergence(pr.clone(), "feature".into()).unwrap();
    assert_eq!((behind.ahead, behind.behind), (0, 2));
    let both = repo.divergence("main".into(), pr).unwrap();
    assert_eq!((both.ahead, both.behind), (1, 1));
    assert!(repo.divergence("feature".into(), "nope".into()).is_err());
}

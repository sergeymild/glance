mod common;

use common::*;
use glance_core::{fetch_ref, review_worktree_add, review_worktree_remove, review_worktrees_clean};
use std::path::Path;

fn text(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

fn seeded() -> (tempfile::TempDir, String) {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    let first = commit_all(dir.path(), "first");
    write(dir.path(), "a.txt", "two\n");
    commit_all(dir.path(), "second");
    (dir, first)
}

#[test]
fn adds_a_detached_worktree_at_the_rev_and_removes_it() {
    let (repo, first) = seeded();
    let root = tempfile::tempdir().unwrap();
    let path = review_worktree_add(text(repo.path()), text(root.path()), first.clone()).unwrap();
    let path = Path::new(&path);
    assert!(path.starts_with(root.path().canonicalize().unwrap()));
    assert_eq!(std::fs::read_to_string(path.join("a.txt")).unwrap(), "one\n");
    assert_eq!(git(path, &["rev-parse", "HEAD"]), first);
    assert_eq!(git(path, &["branch", "--show-current"]), "");
    assert!(git(repo.path(), &["worktree", "list"]).contains(&text(path.file_name().unwrap().as_ref())));

    review_worktree_remove(text(repo.path()), text(root.path()), text(path)).unwrap();
    assert!(!path.exists());
    assert_eq!(git(repo.path(), &["worktree", "list"]).lines().count(), 1);
    assert_eq!(std::fs::read_to_string(repo.path().join("a.txt")).unwrap(), "two\n");
}

#[test]
fn removes_a_dirty_worktree() {
    let (repo, first) = seeded();
    let root = tempfile::tempdir().unwrap();
    let path = review_worktree_add(text(repo.path()), text(root.path()), first).unwrap();
    write(Path::new(&path), "a.txt", "edited by an agent\n");
    write(Path::new(&path), "new.txt", "untracked\n");
    review_worktree_remove(text(repo.path()), text(root.path()), path.clone()).unwrap();
    assert!(!Path::new(&path).exists());
}

#[test]
fn refuses_to_remove_anything_outside_its_root() {
    let (repo, _) = seeded();
    let root = tempfile::tempdir().unwrap();
    let outside = tempfile::tempdir().unwrap();
    write(outside.path(), "keep.txt", "x");
    assert!(review_worktree_remove(text(repo.path()), text(root.path()), text(outside.path())).is_err());
    assert!(review_worktree_remove(text(repo.path()), text(root.path()), text(repo.path())).is_err());
    assert!(review_worktree_remove(text(repo.path()), text(root.path()), text(root.path())).is_err());
    assert!(outside.path().join("keep.txt").exists());
    assert!(repo.path().join("a.txt").exists());
}

#[test]
fn cleans_leftovers_only_under_the_root() {
    let (repo, first) = seeded();
    let root = tempfile::tempdir().unwrap();
    let one = review_worktree_add(text(repo.path()), text(root.path()), first.clone()).unwrap();
    let two = review_worktree_add(text(repo.path()), text(root.path()), first).unwrap();
    assert_ne!(one, two);
    let other = tempfile::tempdir().unwrap();
    write(other.path(), "keep.txt", "x");
    assert_eq!(review_worktrees_clean(text(root.path())), 2);
    assert!(!Path::new(&one).exists() && !Path::new(&two).exists());
    assert_eq!(git(repo.path(), &["worktree", "list"]).lines().count(), 1);
    assert!(other.path().join("keep.txt").exists());
    assert_eq!(review_worktrees_clean(text(&root.path().join("missing"))), 0);
}

#[test]
fn fetches_a_single_branch_of_a_remote() {
    let (origin, _) = seeded();
    git(origin.path(), &["checkout", "-q", "-b", "feature"]);
    write(origin.path(), "f.txt", "feature\n");
    let tip = commit_all(origin.path(), "feature work");
    git(origin.path(), &["checkout", "-q", "main"]);
    git(origin.path(), &["branch", "other"]);

    let clone = init();
    git(clone.path(), &["remote", "add", "origin", &text(origin.path())]);
    fetch_ref(text(clone.path()), "origin".into(), "feature".into()).unwrap();
    assert_eq!(git(clone.path(), &["rev-parse", "refs/remotes/origin/feature"]), tip);
    assert!(git(clone.path(), &["branch", "-r"]).lines().count() == 1);
    assert!(fetch_ref(text(clone.path()), "origin".into(), "missing".into()).is_err());
}

fn relative_to(from: &Path, to: &Path) -> String {
    let from: Vec<_> = from.components().collect();
    let to: Vec<_> = to.components().collect();
    let common = from.iter().zip(&to).take_while(|(a, b)| a == b).count();
    let mut parts: Vec<String> = vec!["..".into(); from.len() - common];
    parts.extend(to[common..].iter().map(|c| c.as_os_str().to_string_lossy().into_owned()));
    parts.join("/")
}

#[test]
fn cleans_a_worktree_whose_gitdir_is_relative() {
    let (repo, first) = seeded();
    let root = tempfile::tempdir().unwrap();
    let path = review_worktree_add(text(repo.path()), text(root.path()), first).unwrap();
    let admin = std::fs::read_to_string(Path::new(&path).join(".git")).unwrap();
    let admin = Path::new(admin.trim().strip_prefix("gitdir:").unwrap().trim()).to_path_buf();
    let relative = relative_to(Path::new(&path), &admin);
    std::fs::write(Path::new(&path).join(".git"), format!("gitdir: {relative}\n")).unwrap();
    assert_eq!(review_worktrees_clean(text(root.path())), 1);
    assert!(!Path::new(&path).exists());
    assert_eq!(git(repo.path(), &["worktree", "list"]).lines().count(), 1);
    assert!(!repo.path().join(".git/worktrees").read_dir().map(|mut d| d.next().is_some()).unwrap_or(false));
}

#[test]
fn keeps_the_worktree_of_a_running_process_and_drops_a_dead_one() {
    let (repo, first) = seeded();
    let root = tempfile::tempdir().unwrap();
    let parent = std::os::unix::process::parent_id();
    let live = root.path().join(format!("1-{parent:x}-0"));
    let dead = root.path().join(format!("1-{:x}-0", i32::MAX));
    let own = root.path().join(format!("1-{:x}-0", std::process::id()));
    for dir in [&live, &dead, &own] {
        git(repo.path(), &["worktree", "add", "-q", "--detach", &text(dir), &first]);
    }
    assert_eq!(review_worktrees_clean(text(root.path())), 2);
    assert!(live.exists());
    assert!(!dead.exists() && !own.exists());
    assert_eq!(git(repo.path(), &["worktree", "list"]).lines().count(), 2);
}

#[test]
fn takes_a_remote_that_starts_with_a_dash_as_a_name() {
    let repo = init();
    let error = fetch_ref(text(repo.path()), "--upload-pack=true".into(), "main".into()).unwrap_err();
    assert!(!format!("{error:?}").contains("unknown option"));
    assert!(!format!("{error:?}").contains("usage:"));
}

#[test]
fn checks_a_symlink_out_as_a_small_regular_file() {
    let repo = init();
    write(repo.path(), "a.txt", "one\n");
    std::os::unix::fs::symlink("/etc/hosts", repo.path().join("link")).unwrap();
    let rev = commit_all(repo.path(), "link");
    let root = tempfile::tempdir().unwrap();
    let path = review_worktree_add(text(repo.path()), text(root.path()), rev).unwrap();
    let link = Path::new(&path).join("link");
    let meta = std::fs::symlink_metadata(&link).unwrap();
    assert!(meta.file_type().is_file());
    assert_eq!(std::fs::read_to_string(&link).unwrap(), "/etc/hosts");
}

#[test]
fn marks_branches_checked_out_in_other_worktrees() {
    let (repo, _) = seeded();
    let outside = tempfile::tempdir().unwrap();
    let path = outside.path().join("feat-tree");
    git(repo.path(), &["worktree", "add", "-q", &text(&path), "-b", "feat"]);
    git(repo.path(), &["branch", "free"]);

    let main = open(repo.path()).branches().unwrap();
    let feat = main.iter().find(|b| b.name == "feat").unwrap();
    assert_eq!(
        feat.worktree.as_deref().map(|p| Path::new(p).canonicalize().unwrap()),
        Some(path.canonicalize().unwrap())
    );
    assert!(main.iter().find(|b| b.name == "main").unwrap().worktree.is_none());
    assert!(main.iter().find(|b| b.name == "free").unwrap().worktree.is_none());

    let linked = open(&path).branches().unwrap();
    assert!(linked.iter().find(|b| b.name == "feat").unwrap().worktree.is_none());
    let main_entry = linked.iter().find(|b| b.name == "main").unwrap();
    assert_eq!(
        main_entry.worktree.as_deref().map(|p| Path::new(p).canonicalize().unwrap()),
        Some(repo.path().canonicalize().unwrap())
    );
}

#[test]
fn hides_linked_worktrees_inside_the_repository_from_changes() {
    let (repo, _) = seeded();
    git(repo.path(), &["worktree", "add", "-q", ".worktrees/one", "-b", "one"]);
    git(repo.path(), &["worktree", "add", "-q", ".worktrees/two", "-b", "two"]);
    write(repo.path(), "fresh.txt", "new\n");
    write(repo.path(), "notes/todo.txt", "x\n");

    let paths: Vec<String> = open(repo.path())
        .working_changes()
        .unwrap()
        .into_iter()
        .map(|c| c.path)
        .collect();
    assert_eq!(paths, vec!["fresh.txt".to_string(), "notes/todo.txt".to_string()]);
}

#[test]
fn keeps_an_embedded_repository_that_is_not_a_linked_worktree() {
    let (repo, _) = seeded();
    git(repo.path(), &["worktree", "add", "-q", ".worktrees/one", "-b", "one"]);
    init_at(&repo.path().join("vendor/lib"));
    write(&repo.path().join("vendor/lib"), "l.txt", "l\n");
    commit_all(&repo.path().join("vendor/lib"), "lib");

    let paths: Vec<String> = open(repo.path())
        .working_changes()
        .unwrap()
        .into_iter()
        .map(|c| c.path)
        .collect();
    assert_eq!(paths, vec!["vendor/lib".to_string()]);
}

#[test]
fn bare_main_entry_does_not_claim_its_head_branch() {
    let (origin, _) = seeded();
    let root = tempfile::tempdir().unwrap();
    let bare = root.path().join(".bare");
    git(root.path(), &["clone", "-q", "--bare", &text(origin.path()), &text(&bare)]);
    git(&bare, &["worktree", "add", "-q", &text(&root.path().join("main")), "main"]);
    git(&bare, &["worktree", "add", "-q", &text(&root.path().join("feat")), "-b", "feat"]);

    let canon = |p: &Path| p.canonicalize().unwrap();
    let list = open(&root.path().join("feat")).branches().unwrap();
    let main = list.iter().find(|b| b.name == "main" && !b.is_remote).unwrap();
    assert_eq!(
        main.worktree.as_deref().map(|p| canon(Path::new(p))),
        Some(canon(&root.path().join("main")))
    );
    assert!(list.iter().find(|b| b.name == "feat").unwrap().is_current);

    let from_main = open(&root.path().join("main")).branches().unwrap();
    let feat = from_main.iter().find(|b| b.name == "feat").unwrap();
    assert_eq!(
        feat.worktree.as_deref().map(|p| canon(Path::new(p))),
        Some(canon(&root.path().join("feat")))
    );
    assert!(from_main.iter().all(|b| b
        .worktree
        .as_deref()
        .map_or(true, |p| !p.ends_with(".bare"))));
}

#[test]
fn a_detached_head_in_a_rebase_still_marks_its_branch() {
    let (repo, _) = seeded();
    let outside = tempfile::tempdir().unwrap();
    let path = outside.path().join("busy");
    git(repo.path(), &["worktree", "add", "-q", &text(&path), "-b", "busy"]);
    git(&path, &["checkout", "-q", "--detach"]);
    let admin = git(&path, &["rev-parse", "--absolute-git-dir"]);
    write(Path::new(&admin), "rebase-merge/head-name", "refs/heads/busy\n");

    let list = open(repo.path()).branches().unwrap();
    let busy = list.iter().find(|b| b.name == "busy").unwrap();
    assert_eq!(
        busy.worktree.as_deref().map(|p| Path::new(p).canonicalize().unwrap()),
        Some(path.canonicalize().unwrap())
    );
}

#[test]
fn a_locked_worktree_on_a_missing_volume_still_marks_its_branch() {
    let (repo, _) = seeded();
    let outside = tempfile::tempdir().unwrap();
    let path = outside.path().join("away");
    git(repo.path(), &["worktree", "add", "-q", &text(&path), "-b", "away"]);
    git(repo.path(), &["worktree", "lock", &text(&path)]);
    std::fs::remove_dir_all(&path).unwrap();

    let list = open(repo.path()).branches().unwrap();
    assert!(list.iter().find(|b| b.name == "away").unwrap().worktree.is_some());
}

#[test]
fn a_bisect_started_from_a_detached_head_does_not_claim_a_branch() {
    let (repo, sha) = seeded();
    let outside = tempfile::tempdir().unwrap();
    let path = outside.path().join("bisecting");
    git(repo.path(), &["worktree", "add", "-q", &text(&path), "-b", "bisecting"]);
    git(&path, &["checkout", "-q", "--detach"]);
    let admin = git(&path, &["rev-parse", "--absolute-git-dir"]);
    write(Path::new(&admin), "BISECT_START", &format!("{sha}\n"));

    let worktrees = open(repo.path()).worktrees().unwrap();
    let entry = worktrees.iter().find(|w| w.path.ends_with("bisecting")).unwrap();
    assert_eq!(entry.branch, None);

    write(Path::new(&admin), "BISECT_START", "bisecting\n");
    let worktrees = open(repo.path()).worktrees().unwrap();
    let entry = worktrees.iter().find(|w| w.path.ends_with("bisecting")).unwrap();
    assert_eq!(entry.branch.as_deref(), Some("bisecting"));
}

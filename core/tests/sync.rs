use std::path::{Path, PathBuf};
use std::process::Command;

use glance_core::Repo;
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

fn commit(dir: &Path, file: &str, text: &str) {
    std::fs::write(dir.join(file), text).unwrap();
    git(dir, &["add", "-A"]);
    git(dir, &["commit", "-q", "-m", text]);
}

fn init() -> TempDir {
    let dir = tempfile::tempdir().unwrap();
    git(dir.path(), &["init", "-q", "-b", "main"]);
    commit(dir.path(), "a.txt", "one");
    dir
}

struct Remote {
    _root: TempDir,
    bare: PathBuf,
    first: PathBuf,
}

fn remote() -> Remote {
    let root = tempfile::tempdir().unwrap();
    let bare = root.path().join("remote.git");
    std::fs::create_dir(&bare).unwrap();
    git(&bare, &["init", "-q", "--bare", "-b", "main"]);
    let first = root.path().join("first");
    git(root.path(), &["clone", "-q", bare.to_str().unwrap(), "first"]);
    commit(&first, "a.txt", "one");
    git(&first, &["push", "-q", "-u", "origin", "main"]);
    Remote {
        _root: root,
        bare,
        first,
    }
}

fn clone(r: &Remote, name: &str) -> PathBuf {
    let path = r._root.path().join(name);
    git(r._root.path(), &["clone", "-q", r.bare.to_str().unwrap(), name]);
    path
}

fn open(dir: &Path) -> std::sync::Arc<Repo> {
    Repo::open(dir.to_string_lossy().into_owned()).unwrap()
}

#[test]
fn branches_local_remote_upstream_ahead_behind() {
    let r = remote();
    let second = clone(&r, "second");
    commit(&second, "b.txt", "two");
    git(&second, &["push", "-q"]);
    git(&r.first, &["fetch", "-q"]);
    commit(&r.first, "c.txt", "three");
    git(&r.first, &["branch", "side"]);

    let branches = open(&r.first).branches().unwrap();
    let names: Vec<_> = branches.iter().map(|b| (b.name.as_str(), b.is_remote)).collect();
    assert_eq!(
        names,
        vec![("main", false), ("side", false), ("origin/main", true)]
    );
    let main = &branches[0];
    assert!(main.is_current);
    assert_eq!(main.full_name, "refs/heads/main");
    assert_eq!(main.upstream.as_deref(), Some("origin/main"));
    assert_eq!((main.ahead, main.behind), (1, 1));
    assert!(main.tip_time_unix > 0);
    let side = &branches[1];
    assert!(!side.is_current);
    assert_eq!(side.upstream, None);
    assert_eq!((side.ahead, side.behind), (0, 0));
    assert!(branches[2].is_remote);
    assert_eq!(branches[2].full_name, "refs/remotes/origin/main");
}

#[test]
fn worktrees_main_linked_locked_prunable() {
    let dir = init();
    let base = tempfile::tempdir().unwrap();
    let linked = base.path().join("linked");
    let locked = base.path().join("locked");
    let gone = base.path().join("gone");
    git(dir.path(), &["worktree", "add", "-q", "-b", "lin", linked.to_str().unwrap()]);
    git(dir.path(), &["worktree", "add", "-q", "-b", "lck", locked.to_str().unwrap()]);
    git(dir.path(), &["worktree", "lock", locked.to_str().unwrap()]);
    git(dir.path(), &["worktree", "add", "-q", "-b", "gn", gone.to_str().unwrap()]);
    std::fs::remove_dir_all(&gone).unwrap();

    let list = open(dir.path()).worktrees().unwrap();
    assert_eq!(list.len(), 4);
    assert!(list[0].is_main && list[0].is_current);
    assert_eq!(list[0].branch.as_deref(), Some("main"));
    assert_eq!(list[0].head_sha.len(), 40);
    let by = |b: &str| list.iter().find(|w| w.branch.as_deref() == Some(b)).unwrap();
    assert!(!by("lin").is_main && !by("lin").is_current && !by("lin").is_locked && !by("lin").is_prunable);
    assert_eq!(by("lin").head_sha.len(), 40);
    assert!(by("lck").is_locked);
    assert!(by("gn").is_prunable);

    let from_linked = open(&linked).worktrees().unwrap();
    assert!(from_linked[0].is_main && !from_linked[0].is_current);
    assert!(from_linked.iter().find(|w| w.branch.as_deref() == Some("lin")).unwrap().is_current);
    let main_path = dir.path().canonicalize().unwrap().to_string_lossy().into_owned();
    assert_eq!(from_linked[0].path, main_path);
    assert_eq!(list[0].path, main_path);
}

#[test]
fn sync_state_variants() {
    let dir = init();
    let none = open(dir.path()).sync_state().unwrap();
    assert_eq!(none.branch.as_deref(), Some("main"));
    assert_eq!(none.remote, None);
    assert_eq!(none.upstream, None);
    assert!(!none.detached && !none.unborn);
    assert_eq!(none.last_fetch_unix, None);

    let r = remote();
    let state = open(&r.first).sync_state().unwrap();
    assert_eq!(state.remote.as_deref(), Some("origin"));
    assert_eq!(state.upstream.as_deref(), Some("origin/main"));
    assert_eq!((state.ahead, state.behind), (0, 0));

    commit(&r.first, "b.txt", "two");
    assert_eq!(open(&r.first).sync_state().unwrap().ahead, 1);

    git(&r.first, &["checkout", "-q", "-b", "feature"]);
    let no_up = open(&r.first).sync_state().unwrap();
    assert_eq!(no_up.upstream, None);
    assert_eq!(no_up.remote.as_deref(), Some("origin"));

    let second = clone(&r, "second");
    commit(&second, "z.txt", "z");
    git(&second, &["push", "-q"]);
    git(&r.first, &["checkout", "-q", "main"]);
    git(&r.first, &["reset", "-q", "--hard", "origin/main"]);
    git(&r.first, &["fetch", "-q"]);
    let behind = open(&r.first).sync_state().unwrap();
    assert_eq!((behind.ahead, behind.behind), (0, 1));
    assert!(behind.last_fetch_unix.is_some());

    let sha = git(&r.first, &["rev-parse", "HEAD"]);
    git(&r.first, &["checkout", "-q", "--detach", &sha]);
    let detached = open(&r.first).sync_state().unwrap();
    assert!(detached.detached && detached.branch.is_none() && !detached.unborn);

    let empty = tempfile::tempdir().unwrap();
    git(empty.path(), &["init", "-q", "-b", "main"]);
    let unborn = open(empty.path()).sync_state().unwrap();
    assert!(unborn.unborn && !unborn.detached);
    assert_eq!(unborn.branch.as_deref(), Some("main"));
}

#[test]
fn checkout_local_remote_and_refused() {
    let r = remote();
    git(&r.first, &["branch", "other"]);
    git(&r.first, &["push", "-q", "origin", "other"]);
    let second = clone(&r, "second");
    let repo = open(&second);

    repo.checkout("origin/other".into()).unwrap();
    assert_eq!(git(&second, &["rev-parse", "--abbrev-ref", "HEAD"]), "other");
    assert_eq!(
        git(&second, &["config", "branch.other.remote"]),
        "origin"
    );
    assert!(repo.branches().unwrap().iter().any(|b| b.name == "other" && b.is_current));

    repo.checkout("main".into()).unwrap();
    assert_eq!(git(&second, &["rev-parse", "--abbrev-ref", "HEAD"]), "main");
    repo.checkout("origin/other".into()).unwrap();
    assert_eq!(git(&second, &["rev-parse", "--abbrev-ref", "HEAD"]), "other");

    git(&second, &["checkout", "-q", "main"]);
    git(&second, &["checkout", "-q", "-b", "diverge"]);
    commit(&second, "a.txt", "diverged");
    git(&second, &["checkout", "-q", "main"]);
    std::fs::write(second.join("a.txt"), "dirty").unwrap();
    let error = repo.checkout("diverge".into()).unwrap_err();
    assert!(error.to_string().contains("a.txt"), "{error}");
    assert_eq!(git(&second, &["rev-parse", "--abbrev-ref", "HEAD"]), "main");
}

#[test]
fn fetch_pull_push_against_bare_remote() {
    let r = remote();
    let second = clone(&r, "second");
    commit(&second, "b.txt", "two");
    open(&second).push().unwrap();

    let first = open(&r.first);
    first.fetch().unwrap();
    let state = first.sync_state().unwrap();
    assert_eq!((state.ahead, state.behind), (0, 1));
    assert!(state.last_fetch_unix.is_some());
    first.pull().unwrap();
    assert!(r.first.join("b.txt").exists());
    assert_eq!(first.sync_state().unwrap().behind, 0);
    assert_eq!(first.log(0, 10).unwrap().len(), 2);

    git(&r.first, &["checkout", "-q", "-b", "topic"]);
    commit(&r.first, "t.txt", "topic");
    assert_eq!(first.sync_state().unwrap().upstream, None);
    first.push().unwrap();
    let state = first.sync_state().unwrap();
    assert_eq!(state.upstream.as_deref(), Some("origin/topic"));
    assert_eq!(git(&r.bare, &["rev-parse", "topic"]), git(&r.first, &["rev-parse", "HEAD"]));
}

#[test]
fn push_rejected_non_fast_forward() {
    let r = remote();
    let second = clone(&r, "second");
    commit(&second, "b.txt", "two");
    open(&second).push().unwrap();
    commit(&r.first, "c.txt", "three");
    let error = open(&r.first).push().unwrap_err();
    assert!(error.to_string().contains("rejected"), "{error}");
    assert_ne!(git(&r.bare, &["rev-parse", "main"]), git(&r.first, &["rev-parse", "HEAD"]));
}

#[test]
fn checkout_missing_branch_keeps_changes() {
    let dir = init();
    std::fs::create_dir(dir.path().join("docs")).unwrap();
    commit(dir.path(), "docs/a.md", "doc");
    std::fs::write(dir.path().join("docs/a.md"), "edited").unwrap();
    let error = open(dir.path()).checkout("docs".to_string()).unwrap_err();
    assert!(error.to_string().contains("Branch docs no longer exists"), "{error}");
    assert_eq!(std::fs::read_to_string(dir.path().join("docs/a.md")).unwrap(), "edited");
}

#[test]
fn fetch_in_linked_worktree_updates_last_fetch() {
    let r = remote();
    let linked = r._root.path().join("linked");
    git(&r.first, &["worktree", "add", "-q", "-b", "lin", linked.to_str().unwrap()]);
    git(&linked, &["branch", "-q", "--set-upstream-to=origin/main"]);
    let second = clone(&r, "second");
    commit(&second, "b.txt", "two");
    open(&second).push().unwrap();
    let repo = open(&linked);
    assert_eq!(repo.sync_state().unwrap().last_fetch_unix, None);
    repo.fetch().unwrap();
    assert!(repo.sync_state().unwrap().last_fetch_unix.is_some());
    assert_eq!(repo.sync_state().unwrap().behind, 1);
}

fn hooked(ssh_config: Option<&str>) -> (TempDir, std::sync::Arc<Repo>) {
    let dir = init();
    git(dir.path(), &["branch", "other"]);
    let hooks = dir.path().join(".git/hooks-test");
    std::fs::create_dir(&hooks).unwrap();
    let hook = hooks.join("post-checkout");
    std::fs::write(
        &hook,
        "#!/bin/sh\nif (: < /dev/tty) 2>/dev/null; then echo tty > tty.out; fi\nprintf '%s' \"$GIT_SSH_COMMAND\" > ssh.out\n",
    )
    .unwrap();
    Command::new("chmod").arg("+x").arg(&hook).output().unwrap();
    git(dir.path(), &["config", "core.hooksPath", hooks.to_str().unwrap()]);
    if let Some(value) = ssh_config {
        git(dir.path(), &["config", "core.sshCommand", value]);
    }
    let repo = open(dir.path());
    repo.checkout("other".to_string()).unwrap();
    (dir, repo)
}

#[test]
fn git_runs_without_tty_and_with_batch_ssh() {
    let (dir, _repo) = hooked(None);
    assert_eq!(
        std::fs::read_to_string(dir.path().join("ssh.out")).unwrap(),
        "ssh -o BatchMode=yes"
    );
    assert!(!dir.path().join("tty.out").exists());
}

#[test]
fn configured_ssh_command_is_left_alone() {
    let (dir, _repo) = hooked(Some("ssh -i key"));
    assert_eq!(std::fs::read_to_string(dir.path().join("ssh.out")).unwrap(), "");
}

#[test]
fn only_remote_named_upstream_is_used() {
    let r = remote();
    git(&r.first, &["remote", "rename", "origin", "upstream"]);
    git(&r.first, &["checkout", "-q", "-b", "topic"]);
    commit(&r.first, "t.txt", "topic");
    let repo = open(&r.first);
    let state = repo.sync_state().unwrap();
    assert_eq!(state.upstream, None);
    assert_eq!(state.remote.as_deref(), Some("upstream"));
    repo.fetch().unwrap();
    repo.push().unwrap();
    assert_eq!(repo.sync_state().unwrap().upstream.as_deref(), Some("upstream/topic"));
    assert_eq!(git(&r.bare, &["rev-parse", "topic"]), git(&r.first, &["rev-parse", "HEAD"]));
}

#[test]
fn no_remote_when_none_configured() {
    let dir = init();
    assert_eq!(open(dir.path()).sync_state().unwrap().remote, None);
}

#[test]
fn push_to_differently_named_upstream() {
    let r = remote();
    git(&r.first, &["checkout", "-q", "-b", "fix", "origin/main"]);
    commit(&r.first, "f.txt", "fix");
    let repo = open(&r.first);
    assert_eq!(repo.sync_state().unwrap().upstream.as_deref(), Some("origin/main"));
    repo.push().unwrap();
    assert_eq!(git(&r.bare, &["rev-parse", "main"]), git(&r.first, &["rev-parse", "HEAD"]));
    assert!(git(&r.bare, &["branch", "--list", "fix"]).is_empty());
}

#[test]
fn local_branch_upstream_is_not_a_sync_target() {
    let r = remote();
    git(&r.first, &["checkout", "-q", "-b", "feature", "--track", "main"]);
    commit(&r.first, "f.txt", "feature");
    let repo = open(&r.first);
    let state = repo.sync_state().unwrap();
    assert_eq!(state.upstream, None);
    assert_eq!(state.remote.as_deref(), Some("origin"));
    let main_before = git(&r.bare, &["rev-parse", "main"]);
    repo.push().unwrap();
    assert_eq!(git(&r.bare, &["rev-parse", "main"]), main_before);
    assert_eq!(git(&r.bare, &["rev-parse", "feature"]), git(&r.first, &["rev-parse", "HEAD"]));
}

#[test]
fn relative_worktree_gitdir_is_not_prunable() {
    let dir = init();
    let base = tempfile::tempdir().unwrap();
    let linked = base.path().join("linked");
    git(dir.path(), &["worktree", "add", "-q", "-b", "lin", linked.to_str().unwrap()]);
    let admin = dir.path().join(".git/worktrees/linked");
    let relative = pathdiff(&linked.canonicalize().unwrap().join(".git"), &admin.canonicalize().unwrap());
    std::fs::write(admin.join("gitdir"), format!("{relative}\n")).unwrap();
    let list = open(dir.path()).worktrees().unwrap();
    let entry = list.iter().find(|w| w.branch.as_deref() == Some("lin")).unwrap();
    assert!(!entry.is_prunable, "{}", entry.path);
    assert_eq!(
        PathBuf::from(&entry.path).canonicalize().unwrap(),
        linked.canonicalize().unwrap()
    );
}

fn pathdiff(target: &Path, from: &Path) -> String {
    let t: Vec<_> = target.components().collect();
    let f: Vec<_> = from.components().collect();
    let common = t.iter().zip(&f).take_while(|(a, b)| a == b).count();
    let mut parts: Vec<String> = vec!["..".to_string(); f.len() - common];
    parts.extend(t[common..].iter().map(|c| c.as_os_str().to_string_lossy().into_owned()));
    parts.join("/")
}

#[test]
fn walk_cap_is_reported() {
    let dir = init();
    let first = git(dir.path(), &["rev-parse", "HEAD"]);
    let mut stream = String::new();
    for i in 0..10_050 {
        stream.push_str(&format!(
            "commit refs/heads/main\ncommitter A <a@example.com> {} +0000\ndata 1\nx\n{}\n",
            1_900_000_000 + i,
            if i == 0 { format!("from {first}\n") } else { String::new() }
        ));
    }
    let mut child = Command::new("git")
        .args(["fast-import", "--quiet", "--force"])
        .current_dir(dir.path())
        .stdin(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    {
        use std::io::Write;
        child.stdin.take().unwrap().write_all(stream.as_bytes()).unwrap();
    }
    assert!(child.wait().unwrap().success());
    git(dir.path(), &["update-ref", "refs/remotes/origin/main", &first]);
    git(dir.path(), &["config", "branch.main.remote", "origin"]);
    git(dir.path(), &["config", "branch.main.merge", "refs/heads/main"]);
    let repo = open(dir.path());
    let state = repo.sync_state().unwrap();
    assert_eq!((state.ahead, state.behind, state.counts_capped), (10_000, 0, true));
    let info = repo.branches().unwrap().into_iter().find(|b| b.name == "main").unwrap();
    assert!(info.counts_capped);
    git(dir.path(), &["update-ref", "refs/remotes/origin/main", "HEAD"]);
    let state = open(dir.path()).sync_state().unwrap();
    assert!(!state.counts_capped);
}

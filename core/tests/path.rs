mod common;

use std::os::unix::fs::PermissionsExt;

use common::*;

#[test]
fn git_children_see_user_tool_dirs_with_minimal_path() {
    let dir = init();
    write(dir.path(), "a.txt", "one\n");
    commit_all(dir.path(), "base");
    git(dir.path(), &["branch", "other"]);
    let out = dir.path().join("hook-path.txt");
    let hook = dir.path().join(".git/hooks/post-checkout");
    std::fs::write(
        &hook,
        format!("#!/bin/sh\nprintf %s \"$PATH\" > '{}'\n", out.display()),
    )
    .unwrap();
    std::fs::set_permissions(&hook, std::fs::Permissions::from_mode(0o755)).unwrap();
    std::env::set_var("PATH", "/usr/bin:/bin:/usr/sbin:/sbin");
    open(dir.path()).checkout("other".into()).unwrap();
    let seen = std::fs::read_to_string(&out).unwrap();
    let dirs: Vec<&str> = seen.split(':').collect();
    assert!(dirs.contains(&"/opt/homebrew/bin"), "PATH seen by hook: {seen}");
    assert!(dirs.contains(&"/usr/local/bin"), "PATH seen by hook: {seen}");
    assert!(dirs.contains(&"/usr/bin"), "PATH seen by hook: {seen}");
}

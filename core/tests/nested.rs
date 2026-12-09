mod common;

use std::path::Path;

use common::*;
use glance_core::{family_root, has_changes, nested_repositories};

fn root_path(dir: &Path) -> String {
    dir.canonicalize().unwrap().to_string_lossy().into_owned()
}

fn names(root: &Path) -> Vec<String> {
    nested_repositories(root_path(root))
        .unwrap()
        .into_iter()
        .map(|r| r.name)
        .collect()
}

#[test]
fn finds_repositories_in_folders_without_descending_into_them() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    init_at(&root.join("a"));
    init_at(&root.join("group/b"));
    init_at(&root.join("a/inner"));
    std::fs::create_dir_all(root.join("plain/deeper")).unwrap();
    assert_eq!(names(root), ["a", "group/b"]);
}

#[test]
fn skips_dot_folders_and_build_folders() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    for skipped in [
        ".hidden",
        "node_modules",
        "Pods",
        "build",
        "DerivedData",
        "vendor",
        ".gradle",
    ] {
        init_at(&root.join(skipped).join("repo"));
    }
    init_at(&root.join("kept"));
    assert_eq!(names(root), ["kept"]);
}

#[test]
fn stops_at_depth_four() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    init_at(&root.join("a/b/c/d"));
    init_at(&root.join("a/b/c/d/e"));
    init_at(&root.join("x/y/z/w/v"));
    assert_eq!(names(root), ["a/b/c/d"]);
}

#[test]
fn recognises_git_file_and_root_is_not_listed() {
    let dir = init();
    let root = dir.path();
    std::fs::create_dir_all(root.join("linked")).unwrap();
    write(root, "linked/.git", "gitdir: ../elsewhere\n");
    assert_eq!(names(root), ["linked"]);
}

#[test]
fn adds_submodules_from_gitmodules_and_marks_walked_ones() {
    let dir = init();
    let root = dir.path();
    std::fs::create_dir_all(root.join("libs/x")).unwrap();
    write(root, "libs/x/.git", "gitdir: ../../.git/modules/x\n");
    std::fs::create_dir_all(root.join("a/b/c/d/e/f")).unwrap();
    write(root, "a/b/c/d/e/f/.git", "gitdir: ../../../../../../.git/modules/f\n");
    std::fs::create_dir_all(root.join("uninitialised")).unwrap();
    write(
        root,
        ".gitmodules",
        "[submodule \"x\"]\n\tpath = libs/x\n\turl = ../x\n[submodule \"f\"]\n\tpath = a/b/c/d/e/f\n\turl = ../f\n[submodule \"u\"]\n\tpath = uninitialised\n\turl = ../u\n",
    );
    init_at(&root.join("plain"));
    let found = nested_repositories(root_path(root)).unwrap();
    let summary: Vec<(String, bool)> = found
        .iter()
        .map(|r| (r.name.clone(), r.is_submodule))
        .collect();
    assert_eq!(
        summary,
        [
            ("a/b/c/d/e/f".to_string(), true),
            ("libs/x".to_string(), true),
            ("plain".to_string(), false),
        ]
    );
}

#[test]
fn has_changes_covers_tracked_untracked_and_unborn() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let clean = root.join("clean");
    let edited = root.join("edited");
    let untracked = root.join("untracked");
    let unborn = root.join("unborn");
    let empty = root.join("empty");
    for repo in [&clean, &edited, &untracked] {
        init_at(repo);
        write(repo, "f.txt", "one\n");
        commit_all(repo, "base");
    }
    write(&edited, "f.txt", "two\n");
    write(&untracked, "new.txt", "new\n");
    init_at(&unborn);
    write(&unborn, "f.txt", "one\n");
    init_at(&empty);
    let flags: Vec<(String, bool)> = nested_repositories(root_path(root))
        .unwrap()
        .into_iter()
        .map(|r| (r.name, has_changes(r.path).unwrap()))
        .collect();
    assert_eq!(
        flags,
        [
            ("clean".to_string(), false),
            ("edited".to_string(), true),
            ("empty".to_string(), false),
            ("unborn".to_string(), true),
            ("untracked".to_string(), true),
        ]
    );
    assert!(has_changes(edited.to_string_lossy().into_owned()).unwrap());
    assert!(!has_changes(clean.to_string_lossy().into_owned()).unwrap());
}

#[test]
fn touched_but_unchanged_files_are_not_changes() {
    let dir = tempfile::tempdir().unwrap();
    let repo = dir.path().join("touched");
    init_at(&repo);
    write(&repo, "f.txt", "one\n");
    commit_all(&repo, "base");
    let file = std::fs::OpenOptions::new().write(true).open(repo.join("f.txt")).unwrap();
    file.set_modified(std::time::SystemTime::now() + std::time::Duration::from_secs(5)).unwrap();
    assert!(!has_changes(repo.to_string_lossy().into_owned()).unwrap());
}

#[test]
fn family_root_is_outermost_repository() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path().canonicalize().unwrap();
    init_at(&root);
    init_at(&root.join("a/b"));
    init_at(&root.join("a/b/c"));
    let top = root.to_string_lossy().into_owned();
    assert_eq!(family_root(root.join("a/b/c").to_string_lossy().into_owned()), top);
    assert_eq!(family_root(format!("{}/a/b/", root.display())), top);
    assert_eq!(family_root(top.clone()), top);
}

#[test]
fn family_root_of_standalone_repository_is_itself() {
    let dir = tempfile::tempdir().unwrap();
    let repo = dir.path().canonicalize().unwrap().join("solo");
    init_at(&repo);
    let path = repo.to_string_lossy().into_owned();
    assert_eq!(family_root(path.clone()), path);
}

use std::collections::HashSet;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::env::git_command;
use crate::error::{err, CoreError};
use crate::models::NestedRepo;

const MAX_DEPTH: usize = 4;
const SKIPPED: &[&str] = &[
    "node_modules",
    "Pods",
    "build",
    "DerivedData",
    "vendor",
    ".gradle",
];

fn git(dir: &Path) -> Command {
    let mut command = git_command();
    command
        .current_dir(dir)
        .env("GIT_OPTIONAL_LOCKS", "0")
        .env("GIT_TERMINAL_PROMPT", "0")
        .stdin(Stdio::null())
        .stderr(Stdio::null());
    command
}

fn walk(dir: &Path, depth: usize, root: &Path, found: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    let mut folders = Vec::new();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if name == ".git" && dir != root {
            found.push(dir.to_path_buf());
            return;
        }
        let name = name.to_string_lossy();
        if kind.is_dir() && !name.starts_with('.') && !SKIPPED.contains(&name.as_ref()) {
            folders.push(entry.path());
        }
    }
    if depth >= MAX_DEPTH {
        return;
    }
    for folder in folders {
        walk(&folder, depth + 1, root, found);
    }
}

fn submodule_paths(root: &Path) -> Vec<PathBuf> {
    let Ok(text) = std::fs::read_to_string(root.join(".gitmodules")) else {
        return Vec::new();
    };
    text.lines()
        .filter_map(|line| {
            let (key, value) = line.split_once('=')?;
            (key.trim() == "path").then(|| root.join(value.trim()))
        })
        .filter(|path| path.join(".git").exists())
        .collect()
}

fn relative(root: &Path, path: &Path) -> String {
    path.strip_prefix(root)
        .unwrap_or(path)
        .to_string_lossy()
        .into_owned()
}

fn tracked_changes(dir: &Path) -> Option<bool> {
    let status = git(dir)
        .args(["diff", "--quiet", "HEAD", "--"])
        .status()
        .ok()?;
    match status.code()? {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    }
}

fn untracked_exist(dir: &Path) -> bool {
    let child = git(dir)
        .args([
            "ls-files",
            "--others",
            "--exclude-standard",
            "--directory",
            "--no-empty-directory",
        ])
        .stdout(Stdio::piped())
        .spawn();
    let Ok(mut child) = child else {
        return false;
    };
    let mut first = [0u8; 1];
    let found = child
        .stdout
        .as_mut()
        .is_some_and(|out| matches!(out.read(&mut first), Ok(1)));
    let _ = child.kill();
    let _ = child.wait();
    found
}

fn dirty(dir: &Path) -> bool {
    match tracked_changes(dir) {
        Some(true) => true,
        Some(false) => untracked_exist(dir),
        None => git(dir)
            .args(["status", "--porcelain"])
            .output()
            .map(|out| !out.stdout.is_empty())
            .unwrap_or(false),
    }
}

#[uniffi::export]
pub fn nested_repositories(root: String) -> Result<Vec<NestedRepo>, CoreError> {
    let root = PathBuf::from(root.trim_end_matches('/'));
    if !root.is_dir() {
        return Err(err(format!("{} is not a folder", root.display())));
    }
    let mut paths = Vec::new();
    walk(&root, 0, &root, &mut paths);
    let submodules: HashSet<PathBuf> = submodule_paths(&root).into_iter().collect();
    for path in &submodules {
        if !paths.contains(path) {
            paths.push(path.clone());
        }
    }
    paths.sort();
    Ok(paths
        .into_iter()
        .map(|path| NestedRepo {
            name: relative(&root, &path),
            is_submodule: submodules.contains(&path),
            path: path.to_string_lossy().into_owned(),
        })
        .collect())
}

#[uniffi::export]
pub fn has_changes(path: String) -> Result<bool, CoreError> {
    let dir = Path::new(&path);
    if !dir.is_dir() {
        return Err(err(format!("{path} is not a folder")));
    }
    Ok(dirty(dir))
}

#[uniffi::export]
pub fn family_root(path: String) -> String {
    let trimmed = path.trim_end_matches('/');
    let home = std::env::var_os("HOME").map(PathBuf::from);
    let mut outermost = None;
    for ancestor in Path::new(trimmed).ancestors().skip(1) {
        if ancestor.parent().is_none() || Some(ancestor) == home.as_deref() {
            break;
        }
        if ancestor.join(".git").exists() {
            outermost = Some(ancestor);
        }
    }
    outermost
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_else(|| trimmed.to_string())
}

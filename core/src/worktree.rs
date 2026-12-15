use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::branches::run;
use crate::env::git_command;
use crate::error::{err, fail, CoreError};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn unique_name() -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let count = COUNTER.fetch_add(1, Ordering::Relaxed);
    format!("{nanos:x}-{:x}-{count:x}", std::process::id())
}

fn inside(root: &Path, path: &Path) -> Result<PathBuf, CoreError> {
    let root = root.canonicalize().map_err(err)?;
    let path = path.canonicalize().map_err(err)?;
    if path.parent() != Some(root.as_path()) {
        return Err(fail(format!("{} is not a review worktree", path.display())));
    }
    Ok(path)
}

fn git_ok(dir: &Path, args: &[&str]) -> bool {
    git_command()
        .args(args)
        .current_dir(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn common_dir_of(worktree: &Path) -> Option<PathBuf> {
    let text = std::fs::read_to_string(worktree.join(".git")).ok()?;
    let mut admin = PathBuf::from(text.trim().strip_prefix("gitdir:")?.trim());
    if admin.is_relative() {
        admin = worktree.join(admin);
    }
    let admin = admin.canonicalize().unwrap_or(admin);
    Some(admin.parent()?.parent()?.to_path_buf())
}

fn owner_pid(path: &Path) -> Option<i32> {
    let name = path.file_name()?.to_str()?;
    i32::from_str_radix(name.split('-').nth(1)?, 16).ok()
}

fn is_running(pid: i32) -> bool {
    pid > 0
        && pid as u32 != std::process::id()
        && (unsafe { libc::kill(pid, 0) } == 0
            || std::io::Error::last_os_error().raw_os_error() == Some(libc::EPERM))
}

fn drop_dir(path: &Path) {
    let common = common_dir_of(path);
    if let Some(common) = &common {
        git_ok(
            common,
            &["worktree", "remove", "--force", &path.to_string_lossy()],
        );
    }
    if path.exists() {
        let _ = std::fs::remove_dir_all(path);
    }
    if let Some(common) = &common {
        git_ok(common, &["worktree", "prune"]);
    }
}

#[uniffi::export]
pub fn review_worktree_add(repo_path: String, root: String, rev: String) -> Result<String, CoreError> {
    std::fs::create_dir_all(&root).map_err(err)?;
    let target = Path::new(&root).join(unique_name());
    let target_text = target.to_string_lossy().into_owned();
    run(
        Path::new(&repo_path),
        &[
            "-c",
            "core.symlinks=false",
            "worktree",
            "add",
            "--detach",
            "--force",
            "--end-of-options",
            &target_text,
            &rev,
        ],
    )?;
    Ok(target
        .canonicalize()
        .unwrap_or(target)
        .to_string_lossy()
        .into_owned())
}

#[uniffi::export]
pub fn review_worktree_remove(repo_path: String, root: String, path: String) -> Result<(), CoreError> {
    let target = inside(Path::new(&root), Path::new(&path))?;
    drop_dir(&target);
    git_ok(Path::new(&repo_path), &["worktree", "prune"]);
    Ok(())
}

#[uniffi::export]
pub fn review_worktrees_clean(root: String) -> u32 {
    let Ok(entries) = std::fs::read_dir(&root) else {
        return 0;
    };
    let mut removed = 0;
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() || path.is_symlink() {
            continue;
        }
        if owner_pid(&path).is_some_and(is_running) {
            continue;
        }
        drop_dir(&path);
        removed += 1;
    }
    removed
}

#[uniffi::export]
pub fn fetch_ref(repo_path: String, remote: String, branch: String) -> Result<(), CoreError> {
    let spec = format!("+refs/heads/{branch}:refs/remotes/{remote}/{branch}");
    run(
        Path::new(&repo_path),
        &[
            "fetch",
            "--no-tags",
            "--no-write-fetch-head",
            "--end-of-options",
            &remote,
            &spec,
        ],
    )
}

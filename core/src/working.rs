use std::path::{Path, PathBuf};

use gix::objs::tree::EntryMode;
use gix::ObjectId;

use crate::diff::{build_file_diff, too_large_diff, MAX_DIFF_BYTES};
use crate::env::git_command;
use crate::error::{err, fail, CoreError};
use crate::models::*;
use crate::repo::{blob_bytes, blob_size, Repo};

fn git(workdir: &Path, args: &[&str]) -> Result<Vec<u8>, CoreError> {
    let output = git_command()
        .args(args)
        .current_dir(workdir)
        .env("GIT_OPTIONAL_LOCKS", "0")
        .env("GIT_TERMINAL_PROMPT", "0")
        .output()
        .map_err(err)?;
    if !output.status.success() {
        return Err(fail(
            String::from_utf8_lossy(&output.stderr).trim().to_string(),
        ));
    }
    Ok(output.stdout)
}

fn status(workdir: &Path, untracked: bool) -> Result<Vec<WorkingChange>, CoreError> {
    let flag = if untracked {
        "--untracked-files=all"
    } else {
        "--untracked-files=no"
    };
    let out = git(workdir, &["status", "--porcelain=2", "-z", flag])?;
    Ok(parse_status(&out))
}

fn lossy(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

fn parse_status(out: &[u8]) -> Vec<WorkingChange> {
    let mut changes: Vec<WorkingChange> = Vec::new();
    let mut records = out.split(|b| *b == 0).filter(|r| !r.is_empty());
    while let Some(record) = records.next() {
        let text = lossy(record);
        let change = match record[0] {
            b'1' => {
                let fields: Vec<&str> = text.splitn(9, ' ').collect();
                if fields.len() < 9 {
                    continue;
                }
                WorkingChange {
                    path: fields[8].to_string(),
                    old_path: None,
                    status: plain_status(fields[1].as_bytes()),
                }
            }
            b'2' => {
                let fields: Vec<&str> = text.splitn(10, ' ').collect();
                let old = records.next().map(lossy);
                if fields.len() < 10 {
                    continue;
                }
                let renamed = fields[1].contains('R');
                WorkingChange {
                    path: fields[9].to_string(),
                    old_path: old,
                    status: if renamed {
                        WorkingStatus::Renamed
                    } else {
                        WorkingStatus::Copied
                    },
                }
            }
            b'u' => {
                let fields: Vec<&str> = text.splitn(11, ' ').collect();
                if fields.len() < 11 {
                    continue;
                }
                WorkingChange {
                    path: fields[10].to_string(),
                    old_path: None,
                    status: WorkingStatus::Conflicted,
                }
            }
            b'?' => WorkingChange {
                path: text[2..].trim_end_matches('/').to_string(),
                old_path: None,
                status: WorkingStatus::Untracked,
            },
            _ => continue,
        };
        changes.push(change);
    }
    changes.sort_by(|a, b| a.path.cmp(&b.path));
    changes.dedup_by(|later, earlier| {
        later.path == earlier.path && later.status == WorkingStatus::Untracked
    });
    changes
}

fn plain_status(xy: &[u8]) -> WorkingStatus {
    let (x, y) = (xy[0], xy[1]);
    if x == b'A' || y == b'A' {
        WorkingStatus::New
    } else if x == b'D' || y == b'D' {
        WorkingStatus::Deleted
    } else if x == b'T' || y == b'T' {
        WorkingStatus::TypeChanged
    } else {
        WorkingStatus::Modified
    }
}

fn disk_size(path: &Path) -> u64 {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_file() => meta.len(),
        _ => 0,
    }
}

pub(crate) fn disk_bytes(path: &Path) -> Vec<u8> {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return Vec::new();
    };
    if meta.file_type().is_symlink() {
        return std::fs::read_link(path)
            .map(|target| target.to_string_lossy().into_owned().into_bytes())
            .unwrap_or_default();
    }
    if meta.is_dir() {
        return submodule_bytes(path).unwrap_or_default();
    }
    std::fs::read(path).unwrap_or_default()
}

fn submodule_bytes(path: &Path) -> Option<Vec<u8>> {
    if !path.join(".git").exists() {
        return None;
    }
    let sub = gix::open(path).ok()?;
    let id = sub.head_id().ok()?;
    let dirty = git(path, &["status", "--porcelain"])
        .map(|out| !out.is_empty())
        .unwrap_or(false);
    let suffix = if dirty { "-dirty" } else { "" };
    Some(format!("Subproject commit {id}{suffix}\n").into_bytes())
}

pub(crate) fn head_entry(
    repo: &gix::Repository,
    path: &str,
) -> Result<Option<(ObjectId, EntryMode)>, CoreError> {
    let Some(head) = repo.head().map_err(err)?.try_peel_to_id().map_err(err)? else {
        return Ok(None);
    };
    let tree = repo
        .find_commit(head.detach())
        .map_err(err)?
        .tree()
        .map_err(err)?;
    let entry = tree.lookup_entry_by_path(path).map_err(err)?;
    Ok(entry.map(|e| (e.object_id(), e.mode())))
}

pub(crate) fn workdir_of(repo: &Repo) -> Result<PathBuf, CoreError> {
    repo.inner
        .work_dir()
        .map(Path::to_path_buf)
        .ok_or_else(|| fail("bare repository has no working copy"))
}

#[uniffi::export]
impl Repo {
    pub fn workdir(&self) -> Option<String> {
        self.inner
            .work_dir()
            .map(|p| p.to_string_lossy().into_owned())
    }

    pub fn git_dir(&self) -> String {
        self.local().git_dir().to_string_lossy().into_owned()
    }

    pub fn common_dir(&self) -> String {
        self.local().common_dir().to_string_lossy().into_owned()
    }

    pub fn working_changes(&self) -> Result<Vec<WorkingChange>, CoreError> {
        let workdir = workdir_of(self)?;
        let mut changes = status(&workdir, true)?;
        let linked = self.linked_inside(&workdir);
        if !linked.is_empty() {
            changes.retain(|c| c.status != WorkingStatus::Untracked || !linked.contains(&c.path));
        }
        Ok(changes)
    }

    pub fn working_diff(&self, path: String) -> Result<FileDiff, CoreError> {
        let workdir = workdir_of(self)?;
        let repo = self.local();
        let path = path.trim_end_matches('/').to_string();
        let mut old_path = None;
        let mut head = head_entry(&repo, &path)?;
        if head.is_none() {
            let renamed = status(&workdir, false)?
                .into_iter()
                .find(|c| c.path == path && c.old_path.is_some());
            if let Some(old) = renamed.and_then(|c| c.old_path) {
                head = head_entry(&repo, &old)?;
                old_path = Some(old);
            }
        }
        let old_size = head.map(|(id, mode)| blob_size(&repo, id, mode)).unwrap_or(0);
        if old_size.max(disk_size(&workdir.join(&path))) > MAX_DIFF_BYTES {
            return Ok(too_large_diff(path, old_path));
        }
        let old = match head {
            Some((id, mode)) => blob_bytes(&repo, id, mode)?,
            None => Vec::new(),
        };
        let new = disk_bytes(&workdir.join(&path));
        Ok(build_file_diff(path, old_path, &old, &new))
    }
}

use std::os::unix::process::CommandExt;
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::time::UNIX_EPOCH;

use gix::bstr::ByteSlice;
use gix::ObjectId;

use crate::env::git_command;
use crate::error::{err, fail, CoreError};
use crate::models::*;
use crate::repo::Repo;
use crate::working::workdir_of;

const WALK_CAP: usize = 10_000;
const STDERR_CAP: usize = 4096;

struct Upstream {
    remote: String,
    short: String,
    full: String,
}

fn has_ssh_override(workdir: &Path) -> bool {
    if std::env::var_os("GIT_SSH_COMMAND").is_some() || std::env::var_os("GIT_SSH").is_some() {
        return true;
    }
    git_command()
        .args(["config", "--get", "core.sshCommand"])
        .current_dir(workdir)
        .stdin(Stdio::null())
        .output()
        .map(|o| o.status.success() && !o.stdout.is_empty())
        .unwrap_or(false)
}

pub(crate) fn run(workdir: &Path, args: &[&str]) -> Result<(), CoreError> {
    let mut command = git_command();
    command
        .args(args)
        .current_dir(workdir)
        .env("GIT_TERMINAL_PROMPT", "0")
        .env_remove("GIT_OPTIONAL_LOCKS")
        .stdin(Stdio::null());
    if !has_ssh_override(workdir) {
        command.env("GIT_SSH_COMMAND", "ssh -o BatchMode=yes");
    }
    unsafe {
        command.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    let output = command.output().map_err(err)?;
    if output.status.success() {
        return Ok(());
    }
    let text = String::from_utf8_lossy(&output.stderr);
    let text = text.trim();
    let mut end = text.len().min(STDERR_CAP);
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    Err(fail(text[..end].to_string()))
}

fn upstream_of(repo: &gix::Repository, branch: &str) -> Option<Upstream> {
    let config = repo.config_snapshot();
    let remote = config.string(&format!("branch.{branch}.remote"))?.to_string();
    let merge = config.string(&format!("branch.{branch}.merge"))?.to_string();
    let name = merge.strip_prefix("refs/heads/")?.to_string();
    if remote == "." {
        return Some(Upstream {
            full: format!("refs/heads/{name}"),
            short: name,
            remote,
        });
    }
    Some(Upstream {
        full: format!("refs/remotes/{remote}/{name}"),
        short: format!("{remote}/{name}"),
        remote,
    })
}

fn resolve(repo: &gix::Repository, full: &str) -> Option<ObjectId> {
    let mut reference = repo.try_find_reference(full).ok()??;
    reference.peel_to_id().ok().map(|id| id.detach())
}

fn count_only(repo: &gix::Repository, tip: ObjectId, hidden: ObjectId) -> (u32, bool) {
    let Ok(walk) = repo.rev_walk([tip]).with_hidden([hidden]).all() else {
        return (0, false);
    };
    let count = walk.take(WALK_CAP + 1).filter(|info| info.is_ok()).count();
    (count.min(WALK_CAP) as u32, count > WALK_CAP)
}

pub(crate) fn ahead_behind(repo: &gix::Repository, local: ObjectId, upstream: ObjectId) -> (u32, u32, bool) {
    if local == upstream {
        return (0, 0, false);
    }
    let (ahead, ahead_capped) = count_only(repo, local, upstream);
    let (behind, behind_capped) = count_only(repo, upstream, local);
    (ahead, behind, ahead_capped || behind_capped)
}

fn first_remote(repo: &gix::Repository) -> Option<String> {
    if repo.find_remote("origin").is_ok() {
        return Some("origin".to_string());
    }
    repo.remote_names()
        .into_iter()
        .next()
        .map(|name| name.to_string())
}

fn normalize(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for part in path.components() {
        match part {
            Component::ParentDir => {
                if !out.pop() {
                    out.push("..");
                }
            }
            Component::CurDir => {}
            other => out.push(other),
        }
    }
    out
}

fn fetch_time(git_dir: &str, common_dir: &str) -> Option<i64> {
    let a = mtime(&PathBuf::from(git_dir).join("FETCH_HEAD"));
    let b = mtime(&PathBuf::from(common_dir).join("FETCH_HEAD"));
    a.max(b)
}

fn tip_time(repo: &gix::Repository, id: ObjectId) -> i64 {
    repo.find_commit(id)
        .ok()
        .and_then(|c| c.time().ok())
        .map(|t| t.seconds)
        .unwrap_or(0)
}

fn mtime(path: &Path) -> Option<i64> {
    let modified = std::fs::metadata(path).ok()?.modified().ok()?;
    modified
        .duration_since(UNIX_EPOCH)
        .ok()
        .map(|d| d.as_secs() as i64)
}

fn canon(path: &Path) -> PathBuf {
    std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf())
}

fn head_state(repo: &gix::Repository) -> (Option<String>, Option<ObjectId>, bool, bool) {
    let Ok(mut head) = repo.head() else {
        return (None, None, false, false);
    };
    let branch = head
        .referent_name()
        .map(|n| n.shorten().to_str_lossy().into_owned());
    let unborn = head.is_unborn();
    let detached = branch.is_none() && !unborn;
    let id = head.try_peel_to_id().ok().flatten().map(|id| id.detach());
    (branch, id, detached, unborn)
}

fn branch_exists(common: &Path, name: &str) -> bool {
    if common.join("refs/heads").join(name).is_file() {
        return true;
    }
    let target = format!(" refs/heads/{name}");
    std::fs::read_to_string(common.join("packed-refs"))
        .map(|text| text.lines().any(|line| line.ends_with(&target)))
        .unwrap_or(false)
}

fn rebasing_branch(dir: &Path, common: &Path) -> Option<String> {
    for name in ["rebase-merge", "rebase-apply"] {
        if let Ok(text) = std::fs::read_to_string(dir.join(name).join("head-name")) {
            let full = text.trim();
            if let Some(branch) = full.strip_prefix("refs/heads/") {
                return Some(branch.to_string());
            }
        }
    }
    let start = std::fs::read_to_string(dir.join("BISECT_START")).ok()?;
    let start = start.trim();
    (!start.is_empty() && branch_exists(common, start)).then(|| start.to_string())
}

fn worktree_entry(
    repo: &gix::Repository,
    path: PathBuf,
    is_main: bool,
    is_locked: bool,
    current: &Path,
) -> WorktreeInfo {
    let is_prunable = !path.exists();
    let (mut branch, id, _, _) = if is_prunable {
        (None, None, false, false)
    } else {
        head_state(repo)
    };
    if branch.is_none() && !is_prunable {
        branch = rebasing_branch(repo.git_dir(), repo.common_dir());
    }
    WorktreeInfo {
        is_current: canon(&path) == current,
        path: path.to_string_lossy().into_owned(),
        branch,
        head_sha: id.map(|i| i.to_string()).unwrap_or_default(),
        is_main,
        is_locked,
        is_prunable,
    }
}

fn linked_head(common: &Path, id: &str) -> (Option<String>, String) {
    let dir = common.join("worktrees").join(id);
    let Ok(text) = std::fs::read_to_string(dir.join("HEAD")) else {
        return (None, String::new());
    };
    let text = text.trim();
    match text.strip_prefix("ref: ") {
        Some(name) => {
            let sha = std::fs::read_to_string(common.join(name))
                .map(|s| s.trim().to_string())
                .unwrap_or_default();
            (
                Some(name.strip_prefix("refs/heads/").unwrap_or(name).to_string()),
                sha,
            )
        }
        None => (None, text.to_string()),
    }
}

impl Repo {
    fn fresh(&self) -> gix::Repository {
        gix::open(self.inner.path())
            .map(|mut repo| {
                crate::repo::limit_caches(&mut repo, 8 * 1024 * 1024, 16 * 1024 * 1024);
                repo
            })
            .unwrap_or_else(|_| self.local())
    }

    fn other_worktrees(&self) -> Vec<WorktreeInfo> {
        let common = PathBuf::from(self.common_dir());
        if !common.join("worktrees").is_dir() {
            return Vec::new();
        }
        self.listed()
            .map(|(list, bare)| {
                list.into_iter()
                    .filter(|w| !w.is_current)
                    .filter(|w| !(bare && w.is_main))
                    .filter(|w| !w.is_prunable || w.is_locked)
                    .collect()
            })
            .unwrap_or_default()
    }

    fn listed(&self) -> Result<(Vec<WorktreeInfo>, bool), CoreError> {
        let common = canon(&PathBuf::from(self.common_dir()));
        let current = self
            .inner
            .work_dir()
            .map(canon)
            .unwrap_or_else(|| canon(self.inner.path()));
        let main_path = if common.file_name().is_some_and(|n| n == ".git") {
            common.parent().map(Path::to_path_buf).unwrap_or(common.clone())
        } else {
            common.clone()
        };
        let main_repo = self.local().main_repo().map_err(err)?;
        let bare = main_repo.is_bare();
        let mut list = vec![worktree_entry(&main_repo, main_path, true, false, &current)];
        let mut ids: Vec<String> = std::fs::read_dir(common.join("worktrees"))
            .map(|rd| {
                rd.flatten()
                    .filter(|e| e.path().is_dir())
                    .map(|e| e.file_name().to_string_lossy().into_owned())
                    .collect()
            })
            .unwrap_or_default();
        ids.sort();
        for id in ids {
            let dir = common.join("worktrees").join(&id);
            let Ok(gitdir) = std::fs::read_to_string(dir.join("gitdir")) else {
                continue;
            };
            let gitdir = normalize(&dir.join(gitdir.trim()));
            let path = gitdir.parent().map(Path::to_path_buf).unwrap_or(gitdir);
            let (mut branch, sha) = linked_head(&common, &id);
            if branch.is_none() && path.exists() {
                branch = rebasing_branch(&dir, &common);
            }
            let is_prunable = !path.exists();
            list.push(WorktreeInfo {
                is_current: canon(&path) == current,
                path: path.to_string_lossy().into_owned(),
                branch,
                head_sha: sha,
                is_main: false,
                is_locked: dir.join("locked").exists(),
                is_prunable,
            });
        }
        Ok((list, bare))
    }

    pub(crate) fn linked_inside(&self, workdir: &Path) -> Vec<String> {
        let root = canon(workdir);
        self.other_worktrees()
            .iter()
            .filter(|w| !w.is_main)
            .filter_map(|w| {
                let path = canon(Path::new(&w.path));
                let inner = path.strip_prefix(&root).ok()?;
                Some(inner.to_string_lossy().into_owned())
            })
            .collect()
    }
}

#[uniffi::export]
impl Repo {
    pub fn branches(&self) -> Result<Vec<BranchInfo>, CoreError> {
        let repo = self.fresh();
        let current = head_state(&repo).0;
        let elsewhere = self.other_worktrees();
        let platform = repo.references().map_err(err)?;
        let mut local = Vec::new();
        for reference in platform.local_branches().map_err(err)?.flatten() {
            let name = reference.name().shorten().to_str_lossy().into_owned();
            let full_name = reference.name().as_bstr().to_str_lossy().into_owned();
            let Some(tip) = resolve(&repo, &full_name) else {
                continue;
            };
            let upstream = upstream_of(&repo, &name);
            let (ahead, behind, counts_capped) = upstream
                .as_ref()
                .and_then(|u| resolve(&repo, &u.full))
                .map(|up| ahead_behind(&repo, tip, up))
                .unwrap_or((0, 0, false));
            let worktree = elsewhere
                .iter()
                .find(|w| w.branch.as_deref() == Some(name.as_str()))
                .map(|w| w.path.clone());
            local.push(BranchInfo {
                is_current: current.as_deref() == Some(name.as_str()),
                upstream: upstream.map(|u| u.short),
                tip_time_unix: tip_time(&repo, tip),
                name,
                full_name,
                is_remote: false,
                worktree,
                ahead,
                behind,
                counts_capped,
            });
        }
        let mut remote = Vec::new();
        for reference in platform.remote_branches().map_err(err)?.flatten() {
            let name = reference
                .name()
                .as_bstr()
                .to_str_lossy()
                .strip_prefix("refs/remotes/")
                .unwrap_or_default()
                .to_string();
            if name.is_empty() || name.ends_with("/HEAD") {
                continue;
            }
            let full_name = reference.name().as_bstr().to_str_lossy().into_owned();
            let Some(tip) = resolve(&repo, &full_name) else {
                continue;
            };
            remote.push(BranchInfo {
                tip_time_unix: tip_time(&repo, tip),
                name,
                full_name,
                is_remote: true,
                is_current: false,
                worktree: None,
                upstream: None,
                ahead: 0,
                behind: 0,
                counts_capped: false,
            });
        }
        local.sort_by(|a, b| a.name.cmp(&b.name));
        remote.sort_by(|a, b| a.name.cmp(&b.name));
        local.extend(remote);
        Ok(local)
    }

    pub fn worktrees(&self) -> Result<Vec<WorktreeInfo>, CoreError> {
        self.listed().map(|(list, _)| list)
    }

    pub fn sync_state(&self) -> Result<SyncState, CoreError> {
        let repo = self.fresh();
        let (branch, id, detached, unborn) = head_state(&repo);
        let upstream = branch
            .as_deref()
            .and_then(|b| upstream_of(&repo, b))
            .filter(|u| u.remote != ".");
        let remote = upstream
            .as_ref()
            .map(|u| u.remote.clone())
            .or_else(|| first_remote(&repo));
        let (ahead, behind, counts_capped) =
            match (id, upstream.as_ref().and_then(|u| resolve(&repo, &u.full))) {
                (Some(local), Some(up)) => ahead_behind(&repo, local, up),
                _ => (0, 0, false),
            };
        Ok(SyncState {
            branch,
            detached,
            unborn,
            remote,
            upstream: upstream.map(|u| u.short),
            ahead,
            behind,
            counts_capped,
            last_fetch_unix: fetch_time(&self.git_dir(), &self.common_dir()),
        })
    }

    pub fn checkout(&self, branch: String) -> Result<(), CoreError> {
        let workdir = workdir_of(self)?;
        let repo = self.local();
        let exists = |full: String| repo.try_find_reference(full.as_str()).ok().flatten().is_some();
        let local = exists(format!("refs/heads/{branch}"));
        let remote = exists(format!("refs/remotes/{branch}"));
        if !local && !remote {
            return Err(fail(format!("Branch {branch} no longer exists")));
        }
        let result = if local {
            run(&workdir, &["checkout", &branch, "--"])
        } else {
            let name = branch.split_once('/').map(|(_, n)| n).unwrap_or(&branch);
            if exists(format!("refs/heads/{name}")) {
                run(&workdir, &["checkout", name, "--"])
            } else {
                run(&workdir, &["checkout", "--track", &branch, "--"])
            }
        };
        self.reset();
        result
    }

    pub fn fetch(&self) -> Result<(), CoreError> {
        let workdir = workdir_of(self)?;
        let remote = self.sync_state()?.remote;
        let result = match remote {
            Some(remote) => run(&workdir, &["fetch", "--prune", &remote]),
            None => Err(fail("no remote configured")),
        };
        self.reset();
        result
    }

    pub fn pull(&self) -> Result<(), CoreError> {
        let workdir = workdir_of(self)?;
        let result = run(&workdir, &["pull"]);
        self.reset();
        result
    }

    pub fn push(&self) -> Result<(), CoreError> {
        let workdir = workdir_of(self)?;
        let state = self.sync_state()?;
        let result = match (state.upstream, state.remote, state.branch) {
            (Some(upstream), Some(remote), Some(branch)) => {
                let name = upstream
                    .strip_prefix(&format!("{remote}/"))
                    .unwrap_or(&upstream);
                if name == branch {
                    run(&workdir, &["push"])
                } else {
                    let target = format!("HEAD:refs/heads/{name}");
                    run(&workdir, &["push", &remote, &target])
                }
            }
            (Some(_), _, _) => run(&workdir, &["push"]),
            (None, Some(remote), Some(branch)) => {
                run(&workdir, &["push", "-u", &remote, &branch])
            }
            _ => Err(fail("nothing to push: no branch or remote")),
        };
        self.reset();
        result
    }
}

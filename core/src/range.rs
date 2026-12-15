use std::sync::Arc;

use gix::bstr::ByteSlice;
use gix::ObjectId;

use crate::branches::ahead_behind;
use crate::diff::{build_file_diff, too_large_diff, MAX_DIFF_BYTES};
use crate::error::{err, fail, CoreError};
use crate::models::*;
use crate::repo::{blob_bytes, blob_size, tree_changes, Change, Repo};

const FALLBACK_BASES: [&str; 3] = ["refs/remotes/origin/main", "refs/heads/main", "refs/heads/master"];

fn commit_of<'r>(repo: &'r gix::Repository, name: &str) -> Result<gix::Commit<'r>, CoreError> {
    repo.rev_parse_single(name)
        .map_err(|_| fail(format!("Unknown branch {name}")))?
        .object()
        .map_err(err)?
        .peel_to_commit()
        .map_err(err)
}

fn base_of(repo: &gix::Repository, base: &str, head: &str) -> Result<(ObjectId, ObjectId), CoreError> {
    let head_id = commit_of(repo, head)?.id;
    let base_id = commit_of(repo, base)?.id;
    let merge_base = repo
        .merge_base(base_id, head_id)
        .map_err(err)?
        .ok_or_else(|| fail(format!("{head} and {base} have no common ancestor")))?;
    Ok((merge_base.detach(), head_id))
}

impl Repo {
    fn range_list(
        &self,
        repo: &gix::Repository,
        base: &str,
        head: &str,
    ) -> Result<Arc<Vec<Change>>, CoreError> {
        let key = base_of(repo, base, head)?;
        if let Some((cached, changes)) = &self.lock().range {
            if *cached == key {
                return Ok(changes.clone());
            }
        }
        let old = repo.find_commit(key.0).map_err(err)?.tree().map_err(err)?;
        let new = repo.find_commit(key.1).map_err(err)?.tree().map_err(err)?;
        let changes = Arc::new(tree_changes(repo, Some(&old), &new, true)?);
        self.lock().range = Some((key, changes.clone()));
        Ok(changes)
    }
}

#[uniffi::export]
impl Repo {
    pub fn merge_base(&self, base: String, head: String) -> Result<String, CoreError> {
        let repo = self.local();
        Ok(base_of(&repo, &base, &head)?.0.to_string())
    }

    pub fn resolve_ref(&self, name: String) -> Result<String, CoreError> {
        let repo = self.local();
        let id = commit_of(&repo, &name)?.id.to_string();
        Ok(id)
    }

    pub fn divergence(&self, local: String, other: String) -> Result<Divergence, CoreError> {
        let repo = self.local();
        let local = commit_of(&repo, &local)?.id;
        let other = commit_of(&repo, &other)?.id;
        let (ahead, behind, _) = ahead_behind(&repo, local, other);
        Ok(Divergence { ahead, behind })
    }

    pub fn range_changes(&self, base: String, head: String) -> Result<Vec<FileChange>, CoreError> {
        let repo = self.local();
        let changes = self.range_list(&repo, &base, &head)?;
        Ok(changes
            .iter()
            .map(|c| FileChange {
                path: c.path.clone(),
                old_path: c.old_path.clone(),
                status: c.status,
            })
            .collect())
    }

    pub fn range_file_diff(
        &self,
        base: String,
        head: String,
        path: String,
    ) -> Result<FileDiff, CoreError> {
        let repo = self.local();
        let changes = self.range_list(&repo, &base, &head)?;
        let change = changes
            .iter()
            .find(|c| c.path == path)
            .ok_or_else(|| fail(format!("{path} is not changed in {head}")))?;
        let largest = blob_size(&repo, change.old_id, change.old_mode)
            .max(blob_size(&repo, change.new_id, change.new_mode));
        if largest > MAX_DIFF_BYTES {
            return Ok(too_large_diff(change.path.clone(), change.old_path.clone()));
        }
        let old = blob_bytes(&repo, change.old_id, change.old_mode)?;
        let new = blob_bytes(&repo, change.new_id, change.new_mode)?;
        Ok(build_file_diff(change.path.clone(), change.old_path.clone(), &old, &new))
    }

    pub fn branch_names(&self) -> Result<Vec<String>, CoreError> {
        let repo = self.local();
        let platform = repo.references().map_err(err)?;
        let mut local = Vec::new();
        for reference in platform.local_branches().map_err(err)?.flatten() {
            local.push(reference.name().shorten().to_str_lossy().into_owned());
        }
        let mut remote = Vec::new();
        for reference in platform.remote_branches().map_err(err)?.flatten() {
            let name = reference.name().shorten().to_str_lossy().into_owned();
            if !name.ends_with("/HEAD") {
                remote.push(name);
            }
        }
        local.sort();
        remote.sort();
        local.extend(remote);
        Ok(local)
    }

    pub fn default_base(&self) -> Option<String> {
        let repo = self.local();
        let exists = |full: &str| {
            repo.try_find_reference(full)
                .ok()
                .flatten()
                .is_some_and(|mut r| r.peel_to_id().is_ok())
        };
        if let Ok(Some(head)) = repo.try_find_reference("refs/remotes/origin/HEAD") {
            if let gix::refs::TargetRef::Symbolic(target) = head.target() {
                if exists(target.as_bstr().to_str_lossy().as_ref()) {
                    return Some(target.shorten().to_str_lossy().into_owned());
                }
            }
        }
        FALLBACK_BASES
            .iter()
            .find(|full| exists(full))
            .map(|full| full.strip_prefix("refs/heads/").or(full.strip_prefix("refs/remotes/")).unwrap_or(full).to_string())
    }
}

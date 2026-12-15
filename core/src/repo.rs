use std::path::Path;
use std::sync::{Arc, Mutex};

use gix::bstr::ByteSlice;
use gix::diff::tree_with_rewrites::Change as RawChange;
use gix::object::tree::EntryKind;
use gix::objs::tree::EntryMode;
use gix::revision::walk::Sorting;
use gix::traverse::commit::simple::CommitTimeOrder;
use gix::ObjectId;

use crate::diff::{build_file_diff, too_large_diff, MAX_DIFF_BYTES};
use crate::error::{err, fail, CoreError};
use crate::models::*;

pub struct Change {
    pub path: String,
    pub old_path: Option<String>,
    pub status: FileStatus,
    pub old_id: ObjectId,
    pub new_id: ObjectId,
    pub old_mode: EntryMode,
    pub new_mode: EntryMode,
}

const OBJECT_CACHE: usize = 8 * 1024 * 1024;
const PACK_CACHE: usize = 16 * 1024 * 1024;
const WALK_CHUNK: usize = 256;

#[derive(Default)]
struct Walk {
    ids: Vec<ObjectId>,
    done: bool,
}

#[derive(Default)]
pub(crate) struct State {
    walk: Walk,
    pub(crate) changes: Option<(ObjectId, Arc<Vec<Change>>)>,
    pub(crate) range: Option<((ObjectId, ObjectId), Arc<Vec<Change>>)>,
}

#[derive(uniffi::Object)]
pub struct Repo {
    pub(crate) inner: gix::ThreadSafeRepository,
    name: String,
    state: Mutex<State>,
}

pub fn limit_caches(repo: &mut gix::Repository, object: usize, pack: usize) {
    repo.object_cache_size(object);
    repo.objects.set_pack_cache(move || {
        Box::new(gix::odb::pack::cache::lru::MemoryCappedHashmap::new(pack))
    });
}

fn short(id: &ObjectId) -> String {
    id.to_hex_with_len(7).to_string()
}

fn lossy(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

fn rewrites() -> gix::diff::Rewrites {
    gix::diff::Rewrites {
        copies: None,
        percentage: Some(0.5),
        limit: 1000,
        track_empty: false,
    }
}

fn slice(ids: &[ObjectId], skip: usize, want: usize) -> Vec<ObjectId> {
    ids.iter().skip(skip).take(want).copied().collect()
}

fn kind_differs(a: EntryMode, b: EntryMode) -> bool {
    let kind = |m: EntryMode| match m.kind() {
        EntryKind::BlobExecutable => EntryKind::Blob,
        other => other,
    };
    kind(a) != kind(b)
}

pub fn commit_changes(
    repo: &gix::Repository,
    commit: &gix::Commit<'_>,
    with_rewrites: bool,
) -> Result<Vec<Change>, CoreError> {
    let tree = commit.tree().map_err(err)?;
    let parent_tree = match commit.parent_ids().next() {
        Some(parent) => Some(
            repo.find_commit(parent.detach())
                .map_err(err)?
                .tree()
                .map_err(err)?,
        ),
        None => None,
    };
    tree_changes(repo, parent_tree.as_ref(), &tree, with_rewrites)
}

pub fn tree_changes(
    repo: &gix::Repository,
    parent_tree: Option<&gix::Tree<'_>>,
    tree: &gix::Tree<'_>,
    with_rewrites: bool,
) -> Result<Vec<Change>, CoreError> {
    let mut options = gix::diff::Options::default();
    options.track_rewrites(with_rewrites.then(rewrites));
    let raw = repo
        .diff_tree_to_tree(parent_tree, Some(tree), options)
        .map_err(err)?;
    let mut changes = Vec::with_capacity(raw.len());
    for change in raw {
        match change {
            RawChange::Addition {
                location,
                entry_mode,
                id,
                ..
            } => {
                if entry_mode.is_tree() {
                    continue;
                }
                changes.push(Change {
                    path: lossy(&location),
                    old_path: None,
                    status: FileStatus::Added,
                    old_id: ObjectId::empty_blob(repo.object_hash()),
                    new_id: id,
                    old_mode: entry_mode,
                    new_mode: entry_mode,
                });
            }
            RawChange::Deletion {
                location,
                entry_mode,
                id,
                ..
            } => {
                if entry_mode.is_tree() {
                    continue;
                }
                changes.push(Change {
                    path: lossy(&location),
                    old_path: None,
                    status: FileStatus::Deleted,
                    old_id: id,
                    new_id: ObjectId::empty_blob(repo.object_hash()),
                    old_mode: entry_mode,
                    new_mode: entry_mode,
                });
            }
            RawChange::Modification {
                location,
                previous_entry_mode,
                previous_id,
                entry_mode,
                id,
            } => {
                if entry_mode.is_tree() {
                    continue;
                }
                let status = if kind_differs(previous_entry_mode, entry_mode) {
                    FileStatus::TypeChanged
                } else {
                    FileStatus::Modified
                };
                changes.push(Change {
                    path: lossy(&location),
                    old_path: None,
                    status,
                    old_id: previous_id,
                    new_id: id,
                    old_mode: previous_entry_mode,
                    new_mode: entry_mode,
                });
            }
            RawChange::Rewrite {
                source_location,
                source_entry_mode,
                source_id,
                entry_mode,
                id,
                location,
                copy,
                ..
            } => {
                if entry_mode.is_tree() {
                    continue;
                }
                changes.push(Change {
                    path: lossy(&location),
                    old_path: Some(lossy(&source_location)),
                    status: if copy {
                        FileStatus::Copied
                    } else {
                        FileStatus::Renamed
                    },
                    old_id: source_id,
                    new_id: id,
                    old_mode: source_entry_mode,
                    new_mode: entry_mode,
                });
            }
        }
    }
    changes.sort_by(|a, b| a.path.cmp(&b.path));
    Ok(changes)
}

pub fn blob_size(repo: &gix::Repository, id: ObjectId, mode: EntryMode) -> u64 {
    if mode.is_commit() || id.is_empty_blob() {
        return 0;
    }
    repo.find_header(id).map(|h| h.size()).unwrap_or(0)
}

pub fn blob_bytes(
    repo: &gix::Repository,
    id: ObjectId,
    mode: EntryMode,
) -> Result<Vec<u8>, CoreError> {
    if mode.is_commit() {
        return Ok(format!("Subproject commit {id}\n").into_bytes());
    }
    if id.is_empty_blob() {
        return Ok(Vec::new());
    }
    let mut object = repo.find_object(id).map_err(err)?;
    Ok(std::mem::take(&mut object.data))
}

fn walk_target(skip: usize, want: usize, known: usize) -> usize {
    (skip + want).max(known * 2).max(WALK_CHUNK)
}

impl Repo {
    pub(crate) fn local(&self) -> gix::Repository {
        let mut repo = self.inner.to_thread_local();
        limit_caches(&mut repo, OBJECT_CACHE, PACK_CACHE);
        repo
    }

    fn changes(
        &self,
        repo: &gix::Repository,
        commit: &gix::Commit<'_>,
    ) -> Result<Arc<Vec<Change>>, CoreError> {
        if let Some((id, changes)) = &self.lock().changes {
            if *id == commit.id {
                return Ok(changes.clone());
            }
        }
        let changes = Arc::new(commit_changes(repo, commit, true)?);
        self.lock().changes = Some((commit.id, changes.clone()));
        Ok(changes)
    }

    pub(crate) fn reset(&self) {
        *self.lock() = State::default();
    }

    pub(crate) fn lock(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn walked(
        &self,
        repo: &gix::Repository,
        skip: usize,
        want: usize,
    ) -> Result<Vec<ObjectId>, CoreError> {
        let (head, known, done) = {
            let state = self.lock();
            (
                state.walk.ids.first().copied(),
                state.walk.ids.len(),
                state.walk.done,
            )
        };
        let fresh = repo.head().map_err(err)?.try_peel_to_id().map_err(err)?;
        let start = if skip == 0 { fresh.map(|id| id.detach()) } else { head.or(fresh.map(|id| id.detach())) };
        let Some(start) = start else {
            return Ok(Vec::new());
        };
        let reuse = Some(start) == head;
        if reuse && (skip + want <= known || done) {
            let state = self.lock();
            return Ok(slice(&state.walk.ids, skip, want));
        }
        let target = walk_target(skip, want, if reuse { known } else { 0 });
        let walk = repo
            .rev_walk([start])
            .sorting(Sorting::ByCommitTime(CommitTimeOrder::NewestFirst))
            .all()
            .map_err(err)?;
        let mut ids = Vec::with_capacity(target.min(1 << 16));
        for info in walk.take(target) {
            ids.push(info.map_err(err)?.id);
        }
        let mut state = self.lock();
        state.walk = Walk {
            done: ids.len() < target,
            ids,
        };
        Ok(slice(&state.walk.ids, skip, want))
    }

    pub(crate) fn find_commit<'r>(
        &self,
        repo: &'r gix::Repository,
        id: &str,
    ) -> Result<gix::Commit<'r>, CoreError> {
        repo.rev_parse_single(id)
            .map_err(err)?
            .object()
            .map_err(err)?
            .peel_to_commit()
            .map_err(err)
    }
}

#[uniffi::export]
impl Repo {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<Self>, CoreError> {
        let inner = gix::ThreadSafeRepository::open(&path).map_err(err)?;
        let name = inner
            .work_dir()
            .map(Path::to_path_buf)
            .unwrap_or_else(|| inner.path().to_path_buf())
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        Ok(Arc::new(Repo {
            inner,
            name,
            state: Mutex::new(State::default()),
        }))
    }

    pub fn name(&self) -> String {
        self.name.clone()
    }

    pub fn head(&self) -> Result<HeadInfo, CoreError> {
        let repo = self.local();
        let mut head = repo.head().map_err(err)?;
        let branch = head
            .referent_name()
            .map(|name| name.shorten().to_str_lossy().into_owned());
        let sha = head
            .try_peel_to_id()
            .map_err(err)?
            .map(|id| id.to_string())
            .unwrap_or_default();
        Ok(HeadInfo { branch, sha })
    }

    pub fn log(&self, skip: u32, limit: u32) -> Result<Vec<CommitSummary>, CoreError> {
        let repo = self.local();
        let ids = self.walked(&repo, skip as usize, limit as usize)?;
        let mut out = Vec::with_capacity(ids.len());
        for id in ids {
            let commit = repo.find_commit(id).map_err(err)?;
            let author = commit.author().map_err(err)?;
            let message = commit.message().map_err(err)?;
            out.push(CommitSummary {
                id: id.to_string(),
                short_id: short(&id),
                summary: lossy(message.summary().as_ref()),
                author_name: lossy(author.name),
                author_email: lossy(author.email),
                time_unix: author.time().map_err(err)?.seconds,
            });
        }
        Ok(out)
    }

    pub fn commit(&self, id: String) -> Result<CommitDetail, CoreError> {
        let repo = self.local();
        let commit = self.find_commit(&repo, &id)?;
        let changes = self.changes(&repo, &commit)?;
        let author = commit.author().map_err(err)?;
        let message = commit.message().map_err(err)?;
        let body = message
            .body
            .map(|b| lossy(b).trim().to_string())
            .unwrap_or_default();
        Ok(CommitDetail {
            id: commit.id.to_string(),
            short_id: short(&commit.id),
            summary: lossy(message.summary().as_ref()),
            body,
            author_name: lossy(author.name),
            author_email: lossy(author.email),
            time_unix: author.time().map_err(err)?.seconds,
            files: changes
                .iter()
                .map(|c| FileChange {
                    path: c.path.clone(),
                    old_path: c.old_path.clone(),
                    status: c.status,
                })
                .collect(),
        })
    }

    pub fn commit_stats(&self, id: String) -> Result<CommitStats, CoreError> {
        let repo = self.local();
        let commit = self.find_commit(&repo, &id)?;
        let changes = self.changes(&repo, &commit)?;
        drop(commit);
        drop(repo);
        crate::stats::commit_stats(&self.inner, &changes)
    }

    pub fn file_diff(&self, id: String, path: String) -> Result<FileDiff, CoreError> {
        let repo = self.local();
        let commit = self.find_commit(&repo, &id)?;
        let changes = self.changes(&repo, &commit)?;
        let change = changes
            .iter()
            .find(|c| c.path == path)
            .ok_or_else(|| fail(format!("{path} is not changed in {id}")))?;
        let largest = blob_size(&repo, change.old_id, change.old_mode)
            .max(blob_size(&repo, change.new_id, change.new_mode));
        if largest > MAX_DIFF_BYTES {
            return Ok(too_large_diff(change.path.clone(), change.old_path.clone()));
        }
        let old = blob_bytes(&repo, change.old_id, change.old_mode)?;
        let new = blob_bytes(&repo, change.new_id, change.new_mode)?;
        Ok(build_file_diff(change.path.clone(), change.old_path.clone(), &old, &new))
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fresh_first_page_walks_one_chunk() {
        assert_eq!(walk_target(0, 200, 0), WALK_CHUNK);
        assert_eq!(walk_target(0, 200, 5000), 10000);
        assert_eq!(walk_target(400, 200, 300), 600);
    }
}

use gix::objs::tree::EntryMode;
use gix::ObjectId;

use crate::diff::{is_binary, split_lines};
use crate::error::{err, CoreError};
use crate::models::*;
use crate::repo::{blob_bytes, Repo};
use crate::syntax;
use crate::working::{disk_bytes, head_entry, workdir_of};

fn tree_entry(
    repo: &gix::Repository,
    commit: &gix::Commit<'_>,
    side: Side,
    path: &str,
) -> Result<Option<(ObjectId, EntryMode)>, CoreError> {
    let tree = match side {
        Side::New => commit.tree().map_err(err)?,
        Side::Old => match commit.parent_ids().next() {
            Some(parent) => repo
                .find_commit(parent.detach())
                .map_err(err)?
                .tree()
                .map_err(err)?,
            None => return Ok(None),
        },
    };
    let entry = tree.lookup_entry_by_path(path).map_err(err)?;
    Ok(entry.map(|e| (e.object_id(), e.mode())))
}

#[uniffi::export]
impl Repo {
    pub fn file_lines(
        &self,
        id: Option<String>,
        path: String,
        side: Side,
        start: u32,
        count: u32,
    ) -> Result<FileLines, CoreError> {
        let repo = self.local();
        let path = path.trim_end_matches('/').to_string();
        let entry = match (&id, side) {
            (None, Side::New) => {
                let bytes = disk_bytes(&workdir_of(self)?.join(&path));
                return Ok(lines_of(&path, &bytes, start, count));
            }
            (None, Side::Old) => head_entry(&repo, &path)?,
            (Some(id), side) => {
                let commit = self.find_commit(&repo, id)?;
                tree_entry(&repo, &commit, side, &path)?
            }
        };
        let bytes = match entry {
            Some((id, mode)) => blob_bytes(&repo, id, mode)?,
            None => Vec::new(),
        };
        Ok(lines_of(&path, &bytes, start, count))
    }

    pub fn head_text(&self, path: String) -> Result<Option<String>, CoreError> {
        let repo = self.local();
        let Some((id, mode)) = head_entry(&repo, path.trim_end_matches('/'))? else {
            return Ok(None);
        };
        let bytes = blob_bytes(&repo, id, mode)?;
        Ok(Some(String::from_utf8_lossy(&bytes).into_owned()))
    }
}

fn lines_of(path: &str, bytes: &[u8], start: u32, count: u32) -> FileLines {
    if is_binary(bytes) {
        return FileLines {
            total: 0,
            lines: Vec::new(),
        };
    }
    let text = String::from_utf8_lossy(bytes);
    let all = split_lines(&text);
    let tokens = syntax::highlight(path, &text);
    let from = (start.max(1) - 1) as usize;
    let lines = all
        .iter()
        .enumerate()
        .skip(from)
        .take(count as usize)
        .map(|(i, line)| HighlightedLine {
            text: line.strip_suffix('\n').unwrap_or(line).to_string(),
            no_newline: !line.ends_with('\n'),
            tokens: tokens
                .as_ref()
                .and_then(|t| t.get(i))
                .cloned()
                .unwrap_or_default(),
        })
        .collect();
    FileLines {
        total: all.len() as u32,
        lines,
    }
}

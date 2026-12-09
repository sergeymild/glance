use similar::{capture_diff_slices_deadline, Algorithm, DiffOp};

use std::time::Instant;

use crate::diff::{is_binary, split_lines, LINE_DEADLINE, MAX_DIFF_BYTES};
use crate::error::CoreError;
use crate::models::CommitStats;
use crate::repo::{blob_bytes, blob_size, limit_caches, Change};

const PARALLEL_FROM: usize = 32;

fn count_changes(old: &[u8], new: &[u8]) -> (u64, u64) {
    if is_binary(old) || is_binary(new) {
        return (0, 0);
    }
    let old_text = String::from_utf8_lossy(old);
    let new_text = String::from_utf8_lossy(new);
    let old_lines = split_lines(&old_text);
    let new_lines = split_lines(&new_text);
    if old_lines.is_empty() {
        return (new_lines.len() as u64, 0);
    }
    if new_lines.is_empty() {
        return (0, old_lines.len() as u64);
    }
    let mut additions = 0u64;
    let mut deletions = 0u64;
    for op in capture_diff_slices_deadline(
        Algorithm::Myers,
        &old_lines,
        &new_lines,
        Some(Instant::now() + LINE_DEADLINE),
    ) {
        match op {
            DiffOp::Equal { .. } => {}
            DiffOp::Delete { old_len, .. } => deletions += old_len as u64,
            DiffOp::Insert { new_len, .. } => additions += new_len as u64,
            DiffOp::Replace {
                old_len, new_len, ..
            } => {
                deletions += old_len as u64;
                additions += new_len as u64;
            }
        }
    }
    (additions, deletions)
}

fn count_slice(
    repo: &gix::Repository,
    changes: &[Change],
) -> Result<(u64, u64), CoreError> {
    let mut additions = 0u64;
    let mut deletions = 0u64;
    for change in changes {
        if change.old_id == change.new_id
            || change.old_mode.is_commit()
            || change.new_mode.is_commit()
        {
            continue;
        }
        let largest = blob_size(repo, change.old_id, change.old_mode)
            .max(blob_size(repo, change.new_id, change.new_mode));
        if largest > MAX_DIFF_BYTES {
            continue;
        }
        let old = blob_bytes(repo, change.old_id, change.old_mode)?;
        let new = blob_bytes(repo, change.new_id, change.new_mode)?;
        let (a, d) = count_changes(&old, &new);
        additions += a;
        deletions += d;
    }
    Ok((additions, deletions))
}

pub fn commit_stats(
    inner: &gix::ThreadSafeRepository,
    changes: &[Change],
) -> Result<CommitStats, CoreError> {
    let threads = if changes.len() < PARALLEL_FROM {
        1
    } else {
        std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(1)
            .min(4)
    };
    let chunk = changes.len().div_ceil(threads).max(1);
    let results: Vec<Result<(u64, u64), CoreError>> = std::thread::scope(|scope| {
        let handles: Vec<_> = changes
            .chunks(chunk)
            .map(|part| {
                scope.spawn(move || {
                    let mut repo = inner.to_thread_local();
                    limit_caches(&mut repo, 0, 4 * 1024 * 1024);
                    count_slice(&repo, part)
                })
            })
            .collect();
        handles
            .into_iter()
            .map(|h| h.join().expect("stats worker panicked"))
            .collect()
    });
    let mut additions = 0u64;
    let mut deletions = 0u64;
    for result in results {
        let (a, d) = result?;
        additions += a;
        deletions += d;
    }
    Ok(CommitStats {
        additions: additions.min(u32::MAX as u64) as u32,
        deletions: deletions.min(u32::MAX as u64) as u32,
    })
}


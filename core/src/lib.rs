mod branches;
mod desktop;
mod diff;
mod edit_buffer;
mod env;
mod error;
mod lines;
mod markdown;
mod models;
mod nested;
mod range;
mod remote;
mod repo;
mod stats;
mod syntax;
mod working;
mod worktree;

pub use desktop::import_desktop_repositories;
pub use edit_buffer::{EditBuffer, LineChange, LineChangeKind, MdRun};
pub use error::CoreError;
pub use models::*;
pub use nested::{family_root, has_changes, nested_repositories};
pub use remote::{branch_remote, parse_remote_url, BranchRemote, RemoteInfo};
pub use repo::Repo;
pub use syntax::CommentStyle;
pub use worktree::{fetch_ref, review_worktree_add, review_worktree_remove, review_worktrees_clean};

uniffi::setup_scaffolding!();

#[uniffi::export]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[uniffi::export]
pub fn git_tools_path() -> String {
    env::tools_path().to_string_lossy().into_owned()
}

#[uniffi::export]
pub fn warm_up_highlighting() {
    syntax::warm_up();
}

#[uniffi::export]
pub fn markdown_heading_line(text: String, anchor: String) -> Option<u32> {
    markdown::heading_line(&text, &anchor)
}

#[uniffi::export]
pub fn comment_style(path: String) -> Option<CommentStyle> {
    syntax::comment_style(&path)
}

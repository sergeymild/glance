mod branches;
mod desktop;
mod diff;
mod edit_buffer;
mod env;
mod error;
mod lines;
mod models;
mod nested;
mod repo;
mod stats;
mod syntax;
mod working;

pub use desktop::import_desktop_repositories;
pub use edit_buffer::{EditBuffer, LineChange, LineChangeKind};
pub use error::CoreError;
pub use models::*;
pub use nested::{family_root, has_changes, nested_repositories};
pub use repo::Repo;
pub use syntax::CommentStyle;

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
pub fn comment_style(path: String) -> Option<CommentStyle> {
    syntax::comment_style(&path)
}

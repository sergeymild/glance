mod desktop;
mod diff;
mod error;
mod models;
mod repo;
mod stats;

pub use desktop::import_desktop_repositories;
pub use error::CoreError;
pub use models::*;
pub use repo::Repo;

uniffi::setup_scaffolding!();

#[uniffi::export]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

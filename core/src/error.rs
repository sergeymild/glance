use std::fmt::Display;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum CoreError {
    #[error("{message}")]
    Git { message: String },
}

pub fn err(e: impl Display) -> CoreError {
    CoreError::Git {
        message: e.to_string(),
    }
}

pub fn fail(message: impl Into<String>) -> CoreError {
    CoreError::Git {
        message: message.into(),
    }
}

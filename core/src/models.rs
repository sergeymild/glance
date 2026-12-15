#[derive(uniffi::Record)]
pub struct HeadInfo {
    pub branch: Option<String>,
    pub sha: String,
}

#[derive(uniffi::Record)]
pub struct CommitSummary {
    pub id: String,
    pub short_id: String,
    pub summary: String,
    pub author_name: String,
    pub author_email: String,
    pub time_unix: i64,
}

#[derive(uniffi::Record)]
pub struct CommitDetail {
    pub id: String,
    pub short_id: String,
    pub summary: String,
    pub body: String,
    pub author_name: String,
    pub author_email: String,
    pub time_unix: i64,
    pub files: Vec<FileChange>,
}

#[derive(uniffi::Record)]
pub struct FileChange {
    pub path: String,
    pub old_path: Option<String>,
    pub status: FileStatus,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileStatus {
    Added,
    Modified,
    Deleted,
    Renamed,
    Copied,
    TypeChanged,
}

#[derive(uniffi::Record)]
pub struct CommitStats {
    pub additions: u32,
    pub deletions: u32,
}

#[derive(uniffi::Record)]
pub struct FileDiff {
    pub path: String,
    pub old_path: Option<String>,
    pub is_binary: bool,
    pub too_large: bool,
    pub old_line_count: u32,
    pub new_line_count: u32,
    pub hunks: Vec<Hunk>,
}

#[derive(uniffi::Record)]
pub struct Hunk {
    pub header: String,
    pub old_start: u32,
    pub old_lines: u32,
    pub new_start: u32,
    pub new_lines: u32,
    pub lines: Vec<DiffLine>,
}

#[derive(uniffi::Record)]
pub struct DiffLine {
    pub kind: LineKind,
    pub old_no: Option<u32>,
    pub new_no: Option<u32>,
    pub text: String,
    pub highlights: Vec<TextRange>,
    pub tokens: Vec<SyntaxToken>,
    pub no_newline: bool,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineKind {
    Context,
    Added,
    Removed,
}

#[derive(uniffi::Record, Clone, Copy, Debug, PartialEq, Eq)]
pub struct TextRange {
    pub start: u32,
    pub length: u32,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum WorkingStatus {
    New,
    Modified,
    Deleted,
    Renamed,
    Copied,
    TypeChanged,
    Untracked,
    Conflicted,
}

#[derive(uniffi::Record)]
pub struct WorkingChange {
    pub path: String,
    pub old_path: Option<String>,
    pub status: WorkingStatus,
}

#[derive(uniffi::Record)]
pub struct BranchInfo {
    pub name: String,
    pub full_name: String,
    pub is_remote: bool,
    pub is_current: bool,
    pub upstream: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub counts_capped: bool,
    pub tip_time_unix: i64,
    pub worktree: Option<String>,
}

#[derive(uniffi::Record)]
pub struct WorktreeInfo {
    pub path: String,
    pub branch: Option<String>,
    pub head_sha: String,
    pub is_current: bool,
    pub is_main: bool,
    pub is_locked: bool,
    pub is_prunable: bool,
}

#[derive(uniffi::Record)]
pub struct SyncState {
    pub branch: Option<String>,
    pub detached: bool,
    pub unborn: bool,
    pub remote: Option<String>,
    pub upstream: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub counts_capped: bool,
    pub last_fetch_unix: Option<i64>,
}

#[derive(uniffi::Record, Clone, Copy, Debug, PartialEq, Eq)]
pub struct SyntaxToken {
    pub range: TextRange,
    pub kind: TokenKind,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum TokenKind {
    Keyword,
    String,
    Comment,
    Number,
    Type,
    Function,
    Variable,
    Constant,
    Operator,
    Punctuation,
    Tag,
    Attribute,
    Property,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Old,
    New,
}

#[derive(uniffi::Record)]
pub struct HighlightedLine {
    pub text: String,
    pub tokens: Vec<SyntaxToken>,
    pub no_newline: bool,
}

#[derive(uniffi::Record)]
pub struct FileLines {
    pub total: u32,
    pub lines: Vec<HighlightedLine>,
}

#[derive(uniffi::Record)]
pub struct NestedRepo {
    pub path: String,
    pub name: String,
    pub is_submodule: bool,
}

#[derive(uniffi::Record)]
pub struct Divergence {
    pub ahead: u32,
    pub behind: u32,
}

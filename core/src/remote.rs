use crate::env::git_command;
use crate::error::{err, CoreError};

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct RemoteInfo {
    pub host: String,
    pub path: String,
    pub ssh: bool,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct BranchRemote {
    pub branch: String,
    pub remote: String,
    pub info: RemoteInfo,
}

fn strip_user(authority: &str) -> &str {
    authority.rsplit_once('@').map_or(authority, |(_, host)| host)
}

pub fn parse(url: &str) -> Option<RemoteInfo> {
    let url = url.trim();
    let mut ssh = true;
    let (host, path) = match url.split_once("://") {
        Some((scheme, rest)) => {
            if scheme == "file" {
                return None;
            }
            let (authority, path) = rest.split_once('/')?;
            ssh = scheme.contains("ssh");
            let host = strip_user(authority);
            let host = if scheme.starts_with("http") {
                host
            } else {
                host.split(':').next().unwrap_or(host)
            };
            (host, path)
        }
        None => {
            let (authority, path) = url.split_once(':')?;
            if authority.contains('/') {
                return None;
            }
            (strip_user(authority), path)
        }
    };
    let path = path.trim_matches('/');
    let path = path.strip_suffix(".git").unwrap_or(path).trim_matches('/');
    let host = host.to_lowercase();
    let host = if host == "ssh.github.com" {
        "github.com".to_string()
    } else {
        host
    };
    if host.is_empty() || path.split('/').filter(|s| !s.is_empty()).count() < 2 {
        return None;
    }
    Some(RemoteInfo {
        host,
        path: path.to_string(),
        ssh,
    })
}

fn git_line(repo_path: &str, args: &[&str]) -> Option<String> {
    let output = git_command()
        .args(["-C", repo_path])
        .args(args)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    (!text.is_empty()).then_some(text)
}

pub fn remote_of(repo_path: &str, branch: Option<&str>) -> Result<Option<BranchRemote>, CoreError> {
    let branch = match branch {
        Some(name) => name.to_string(),
        None => match git_line(repo_path, &["symbolic-ref", "--short", "-q", "HEAD"]) {
            Some(name) => name,
            None => return Ok(None),
        },
    };
    let remote = git_line(repo_path, &["config", "--get", &format!("branch.{branch}.remote")])
        .filter(|name| name != ".")
        .unwrap_or_else(|| "origin".to_string());
    if remote.starts_with('-') {
        return Ok(None);
    }
    let Some(url) = git_line(repo_path, &["remote", "get-url", "--", &remote]) else {
        return Ok(None);
    };
    let info = parse(&url).ok_or_else(|| err(format!("unsupported remote url {url}")))?;
    Ok(Some(BranchRemote {
        branch,
        remote,
        info,
    }))
}

#[uniffi::export]
pub fn parse_remote_url(url: String) -> Option<RemoteInfo> {
    parse(&url)
}

#[uniffi::export]
pub fn branch_remote(
    repo_path: String,
    branch: Option<String>,
) -> Result<Option<BranchRemote>, CoreError> {
    remote_of(&repo_path, branch.as_deref())
}

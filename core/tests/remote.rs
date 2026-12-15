mod common;

use common::*;
use glance_core::{branch_remote, parse_remote_url};

fn parsed(url: &str) -> Option<(String, String)> {
    parse_remote_url(url.to_string()).map(|r| (r.host, r.path))
}

fn pair(host: &str, path: &str) -> Option<(String, String)> {
    Some((host.to_string(), path.to_string()))
}

#[test]
fn parses_scp_style_ssh() {
    assert_eq!(parsed("git@github.com:octo/demo.git"), pair("github.com", "octo/demo"));
    assert_eq!(parsed("git@github.com:octo/demo"), pair("github.com", "octo/demo"));
    assert_eq!(parsed("git@gitlab.example.org:group/sub/demo.git"), pair("gitlab.example.org", "group/sub/demo"));
}

#[test]
fn parses_ssh_urls_and_drops_the_port() {
    assert_eq!(parsed("ssh://git@host.example:2222/a/b"), pair("host.example", "a/b"));
    assert_eq!(parsed("ssh://git@github.com/octo/demo.git"), pair("github.com", "octo/demo"));
    assert_eq!(parsed("ssh://git@ssh.github.com:443/octo/demo.git"), pair("github.com", "octo/demo"));
}

#[test]
fn parses_https_with_and_without_git_and_user() {
    assert_eq!(parsed("https://github.com/octo/demo.git"), pair("github.com", "octo/demo"));
    assert_eq!(parsed("https://github.com/octo/demo"), pair("github.com", "octo/demo"));
    assert_eq!(parsed("https://user:token@gitlab.com/g/demo.git"), pair("gitlab.com", "g/demo"));
    assert_eq!(parsed("https://gitlab.com/octo/demo/"), pair("gitlab.com", "octo/demo"));
    assert_eq!(parsed("https://Git.Example.org:8443/a/b.git"), pair("git.example.org:8443", "a/b"));
}

#[test]
fn keeps_gitlab_subgroups() {
    assert_eq!(parsed("https://gitlab.com/group/sub/demo.git"), pair("gitlab.com", "group/sub/demo"));
    assert_eq!(parsed("git@gitlab.com:group/sub/deep/demo.git"), pair("gitlab.com", "group/sub/deep/demo"));
}

#[test]
fn rejects_local_and_malformed_remotes() {
    assert_eq!(parsed("/Users/me/repo"), None);
    assert_eq!(parsed("../repo"), None);
    assert_eq!(parsed("file:///tmp/repo.git"), None);
    assert_eq!(parsed("https://github.com/onlyowner"), None);
    assert_eq!(parsed(""), None);
}

#[test]
fn branch_uses_its_own_remote_else_origin() {
    let dir = init();
    let path = dir.path();
    git(path, &["remote", "add", "origin", "git@github.com:octo/demo.git"]);
    git(path, &["remote", "add", "fork", "https://gitlab.com/group/sub/demo.git"]);
    git(path, &["config", "branch.feature.remote", "fork"]);
    let own = branch_remote(path.to_string_lossy().into_owned(), Some("feature".into())).unwrap().unwrap();
    assert_eq!((own.remote.as_str(), own.info.host.as_str(), own.info.path.as_str()), ("fork", "gitlab.com", "group/sub/demo"));
    let other = branch_remote(path.to_string_lossy().into_owned(), Some("other".into())).unwrap().unwrap();
    assert_eq!((other.remote.as_str(), other.info.path.as_str()), ("origin", "octo/demo"));
}

#[test]
fn branch_defaults_to_the_current_branch() {
    let dir = init();
    let path = dir.path();
    git(path, &["remote", "add", "origin", "git@github.com:octo/demo.git"]);
    let current = branch_remote(path.to_string_lossy().into_owned(), None).unwrap().unwrap();
    assert_eq!(current.branch, "main");
}

#[test]
fn no_remote_is_none() {
    let dir = init();
    let path = dir.path().to_string_lossy().into_owned();
    assert!(branch_remote(path, Some("main".into())).unwrap().is_none());
}

#[test]
fn a_remote_named_like_an_option_is_not_followed() {
    let dir = init();
    let path = dir.path();
    git(path, &["config", "branch.feature.remote", "-x"]);
    assert!(branch_remote(path.to_string_lossy().into_owned(), Some("feature".into())).unwrap().is_none());
}

#[test]
fn marks_ssh_remotes() {
    let ssh = |url: &str| parse_remote_url(url.to_string()).map(|r| r.ssh);
    assert_eq!(ssh("git@alias:octo/demo.git"), Some(true));
    assert_eq!(ssh("ssh://git@alias:2222/octo/demo"), Some(true));
    assert_eq!(ssh("https://github.com/octo/demo.git"), Some(false));
    assert_eq!(ssh("git://github.com/octo/demo.git"), Some(false));
}

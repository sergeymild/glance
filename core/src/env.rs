use std::ffi::OsString;
use std::io::Read;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::OnceLock;
use std::time::Duration;

const SHELL_TIMEOUT: Duration = Duration::from_secs(3);
const MARKER: &str = "__GLANCE_PATH__";
const FALLBACK: &[&str] = &["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"];

fn login_path() -> Option<String> {
    let shell = std::env::var_os("SHELL").filter(|s| !s.is_empty())?;
    let mut child = Command::new(shell)
        .args(["-l", "-c", &format!("printf '\\n{MARKER}%s{MARKER}' \"$PATH\"")])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let mut stdout = child.stdout.take()?;
    let (sender, receiver) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut text = Vec::new();
        let mut chunk = [0u8; 4096];
        while let Ok(count) = stdout.read(&mut chunk) {
            if count == 0 {
                break;
            }
            text.extend_from_slice(&chunk[..count]);
            if let Some(path) = between_markers(&String::from_utf8_lossy(&text)) {
                let _ = sender.send(path);
                return;
            }
        }
    });
    let path = receiver.recv_timeout(SHELL_TIMEOUT).ok();
    if child.try_wait().ok().flatten().is_none() {
        let _ = child.kill();
    }
    std::thread::spawn(move || {
        let _ = child.wait();
    });
    path.filter(|path| !path.is_empty())
}

fn between_markers(text: &str) -> Option<String> {
    let (_, rest) = text.split_once(MARKER)?;
    let (path, _) = rest.split_once(MARKER)?;
    Some(path.trim().to_string())
}

fn merged() -> OsString {
    let mut dirs: Vec<PathBuf> = Vec::new();
    let mut add = |path: PathBuf| {
        if !path.as_os_str().is_empty() && !dirs.contains(&path) {
            dirs.push(path);
        }
    };
    if let Some(login) = login_path() {
        std::env::split_paths(&login).for_each(&mut add);
    }
    if let Some(current) = std::env::var_os("PATH") {
        std::env::split_paths(&current).for_each(&mut add);
    }
    FALLBACK.iter().map(PathBuf::from).for_each(&mut add);
    std::env::join_paths(dirs).unwrap_or_default()
}

pub fn tools_path() -> &'static OsString {
    static PATH: OnceLock<OsString> = OnceLock::new();
    PATH.get_or_init(merged)
}

pub fn git_command() -> Command {
    let mut command = Command::new("git");
    command.env("PATH", tools_path());
    command
}

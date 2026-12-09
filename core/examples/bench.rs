use std::time::Instant;

use glance_core::Repo;

fn rss(label: &str) {
    let out = std::process::Command::new("ps")
        .args(["-o", "rss=", "-p", &std::process::id().to_string()])
        .output()
        .unwrap();
    let kb: f64 = String::from_utf8_lossy(&out.stdout).trim().parse().unwrap_or(0.0);
    println!("rss {label:<12} {:>8.1} MB", kb / 1024.0);
}

fn git(dir: &std::path::Path, args: &[&str]) {
    let status = std::process::Command::new("git")
        .args(args)
        .current_dir(dir)
        .env("GIT_AUTHOR_NAME", "Bench")
        .env("GIT_AUTHOR_EMAIL", "bench@example.com")
        .env("GIT_COMMITTER_NAME", "Bench")
        .env("GIT_COMMITTER_EMAIL", "bench@example.com")
        .status()
        .unwrap();
    assert!(status.success());
}

fn working() {
    const FILES: usize = 4000;
    let dir = tempfile::tempdir().unwrap();
    git(dir.path(), &["init", "-q", "-b", "main"]);
    for i in 0..FILES {
        let folder = dir.path().join(format!("d{}", i % 40));
        std::fs::create_dir_all(&folder).unwrap();
        let body: String = (0..50).map(|n| format!("line {n} of file {i}\n")).collect();
        std::fs::write(folder.join(format!("f{i}.txt")), body).unwrap();
    }
    git(dir.path(), &["add", "-A"]);
    git(dir.path(), &["commit", "-q", "-m", "base"]);
    for i in 0..FILES {
        let path = dir.path().join(format!("d{}/f{i}.txt", i % 40));
        let body: String = (0..50).map(|n| format!("line {n} of file {i} changed\n")).collect();
        std::fs::write(path, body).unwrap();
    }
    let repo = Repo::open(dir.path().to_string_lossy().into_owned()).unwrap();
    for round in 0..3 {
        let started = Instant::now();
        let changes = repo.working_changes().unwrap();
        println!(
            "working_changes {:>8.1} ms  ({} changes, run {})",
            started.elapsed().as_secs_f64() * 1000.0,
            changes.len(),
            round + 1
        );
    }
    let started = Instant::now();
    let diff = repo.working_diff("d7/f7.txt".into()).unwrap();
    println!(
        "working_diff    {:>8.1} ms  ({} hunks, {} lines)",
        started.elapsed().as_secs_f64() * 1000.0,
        diff.hunks.len(),
        diff.hunks.iter().map(|h| h.lines.len()).sum::<usize>()
    );
}

fn nested(root: &str) {
    for round in 0..3 {
        let started = Instant::now();
        let found = glance_core::nested_repositories(root.to_string()).unwrap();
        println!(
            "nested_repos    {:>8.1} ms  ({} repos, run {})",
            started.elapsed().as_secs_f64() * 1000.0,
            found.len(),
            round + 1
        );
    }
    let repos = glance_core::nested_repositories(root.to_string()).unwrap();
    let started = Instant::now();
    let dirty = std::thread::scope(|scope| {
        let handles: Vec<_> = repos
            .iter()
            .map(|r| scope.spawn(|| glance_core::has_changes(r.path.clone()).unwrap()))
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).filter(|d| *d).count()
    });
    println!(
        "has_changes x N {:>8.1} ms  (parallel, {} with changes)",
        started.elapsed().as_secs_f64() * 1000.0,
        dirty
    );
    let started = Instant::now();
    for repo in &repos {
        glance_core::has_changes(repo.path.clone()).unwrap();
    }
    println!(
        "has_changes x N {:>8.1} ms  (sequential)",
        started.elapsed().as_secs_f64() * 1000.0
    );
    let started = Instant::now();
    let family = glance_core::family_root(root.to_string());
    println!(
        "family_root     {:>8.3} ms  ({family})",
        started.elapsed().as_secs_f64() * 1000.0
    );
}

fn highlighting() {
    let dir = tempfile::tempdir().unwrap();
    git(dir.path(), &["init", "-q", "-b", "main"]);
    let line = |n: usize, tag: &str| {
        format!("export const value{n}: number = compute(\"{tag} {n}\", {n}) // note {n}\n")
    };
    let old: String = (0..1500).map(|n| line(n, "old")).collect();
    std::fs::write(dir.path().join("big.ts"), &old).unwrap();
    git(dir.path(), &["add", "-A"]);
    git(dir.path(), &["commit", "-q", "-m", "base"]);
    let new: String = (0..1500).map(|n| line(n, "new")).collect();
    std::fs::write(dir.path().join("big.ts"), &new).unwrap();
    let repo = Repo::open(dir.path().to_string_lossy().into_owned()).unwrap();
    for round in 0..3 {
        let started = Instant::now();
        let diff = repo.working_diff("big.ts".into()).unwrap();
        let lines: usize = diff.hunks.iter().map(|h| h.lines.len()).sum();
        let tokens: usize = diff.hunks.iter().flat_map(|h| &h.lines).map(|l| l.tokens.len()).sum();
        println!(
            "working_diff+hl {:>8.1} ms  ({} lines, {} tokens, run {})",
            started.elapsed().as_secs_f64() * 1000.0,
            lines,
            tokens,
            round + 1
        );
    }
    let started = Instant::now();
    glance_core::warm_up_highlighting();
    println!(
        "warm_up_hl      {:>8.1} ms  (all 20 grammars)",
        started.elapsed().as_secs_f64() * 1000.0
    );
    let started = Instant::now();
    let lines = repo
        .file_lines(None, "big.ts".into(), glance_core::Side::New, 700, 20)
        .unwrap();
    println!(
        "file_lines      {:>8.1} ms  ({} of {} lines)",
        started.elapsed().as_secs_f64() * 1000.0,
        lines.lines.len(),
        lines.total
    );
    std::fs::write(dir.path().join("a.swift"), "let a = 1\n").unwrap();
    for ext in ["swift", "kt", "ts", "tsx", "js", "json", "java", "rs", "py", "rb", "go", "css", "scss", "html", "md", "yml", "sh", "m", "c", "cpp"] {
        let name = format!("a.{ext}");
        std::fs::write(dir.path().join(&name), "x\n").unwrap();
        let started = Instant::now();
        repo.working_diff(name).unwrap();
        println!(
            "first use .{ext:<6}{:>8.1} ms",
            started.elapsed().as_secs_f64() * 1000.0
        );
    }
}

fn main() {
    if std::env::args().nth(1).as_deref() == Some("--working") {
        working();
        return;
    }
    if std::env::args().nth(1).as_deref() == Some("--highlight") {
        highlighting();
        return;
    }
    if std::env::args().nth(1).as_deref() == Some("--nested") {
        nested(&std::env::args().nth(2).expect("usage: bench --nested <root>"));
        return;
    }
    let mut args = std::env::args().skip(1);
    let path = args.next().expect("usage: bench <repo> [commit]");
    let repo_path = path.clone();
    let target = args.next();

    let started = Instant::now();
    let repo = Repo::open(path).unwrap();
    println!("open            {:>8.1} ms", started.elapsed().as_secs_f64() * 1000.0);

    let started = Instant::now();
    let log = repo.log(0, 200).unwrap();
    println!(
        "log(0,200)      {:>8.1} ms  ({} commits)",
        started.elapsed().as_secs_f64() * 1000.0,
        log.len()
    );

    let started = Instant::now();
    let branches = repo.branches().unwrap();
    println!(
        "branches        {:>8.1} ms  ({} branches)",
        started.elapsed().as_secs_f64() * 1000.0,
        branches.len()
    );

    let started = Instant::now();
    let sync = repo.sync_state().unwrap();
    println!(
        "sync_state      {:>8.1} ms  (+{} -{})",
        started.elapsed().as_secs_f64() * 1000.0,
        sync.ahead,
        sync.behind
    );

    rss("after log");
    let id = target.unwrap_or_else(|| log[0].id.clone());

    let started = Instant::now();
    let detail = repo.commit(id.clone()).unwrap();
    println!(
        "commit          {:>8.1} ms  ({} files)",
        started.elapsed().as_secs_f64() * 1000.0,
        detail.files.len()
    );

    let started = Instant::now();
    let stats = repo.commit_stats(id.clone()).unwrap();
    println!(
        "commit_stats    {:>8.1} ms  (+{} -{})",
        started.elapsed().as_secs_f64() * 1000.0,
        stats.additions,
        stats.deletions
    );

    rss("after stats");
    let numstat = std::process::Command::new("git")
        .args(["-C", &repo_path, "diff-tree", "--no-commit-id", "--numstat", "-r", "-M", &id])
        .output()
        .unwrap();
    let largest = String::from_utf8_lossy(&numstat.stdout)
        .lines()
        .filter_map(|line| {
            let mut parts = line.splitn(3, '\t');
            let added: usize = parts.next()?.parse().ok()?;
            let removed: usize = parts.next()?.parse().ok()?;
            Some((added + removed, parts.next()?.to_string()))
        })
        .max_by_key(|entry| entry.0);
    if let Some((_, file)) = largest {
        let started = Instant::now();
        let diff = repo.file_diff(id, file.clone()).unwrap();
        println!(
            "file_diff       {:>8.1} ms  ({}: {} hunks, {} lines)",
            started.elapsed().as_secs_f64() * 1000.0,
            file,
            diff.hunks.len(),
            diff.hunks.iter().map(|h| h.lines.len()).sum::<usize>()
        );
    }
    rss("after diff");
}

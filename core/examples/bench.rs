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

fn main() {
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

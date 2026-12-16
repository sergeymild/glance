mod common;

use std::fmt::Write as _;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Instant;

use common::*;
use glance_core::{family_root, has_changes, nested_repositories, Repo, Side};

const RUNS: usize = 9;
const COMMITS: usize = 5000;
const BIG_EVERY: usize = 500;
const BIG_FILES: usize = 200;
const BASE_FILES: usize = 3500;
const BRANCHES: usize = 100;
const PAGE: u32 = 200;
const BIG_TS_LINES: usize = 5000;
const EDIT_LINES: usize = 20000;
const MD_LINES: usize = 50000;
const MD_SECTION: usize = 27;
const FILLER: &str = " lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore";

const BUDGETS: &[(&str, f64)] = &[
    ("open+head", 10.0),
    ("working_changes", 60.0),
    ("working_changes (fresh repo)", 60.0),
    ("working_diff modified", 10.0),
    ("working_diff big.ts", 150.0),
    ("working_diff untracked", 50.0),
    ("working_diff deleted", 10.0),
    ("working_diff renamed", 50.0),
    ("log first page", 10.0),
    ("log deep page", 10.0),
    ("log first+next page", 10.0),
    ("commit", 10.0),
    ("commit (big)", 10.0),
    ("commit_stats", 10.0),
    ("commit_stats (big)", 10.0),
    ("file_diff", 10.0),
    ("file_diff (big commit)", 10.0),
    ("file_lines expand", 75.0),
    ("file_lines old side", 75.0),
    ("file_lines whole file", 75.0),
    ("file_lines in commit", 75.0),
    ("branches", 20.0),
    ("worktrees", 10.0),
    ("sync_state", 10.0),
    ("nested_repositories", 15.0),
    ("has_changes nested", 45.0),
    ("has_changes large repo", 55.0),
    ("family_root", 5.0),
];

struct Fixture {
    work: PathBuf,
    family: PathBuf,
    first: String,
    big: String,
    small: String,
}

fn stamp(n: usize) -> String {
    format!("{} +0000", 1_600_000_000 + n * 60)
}

fn file_body(i: usize, tag: &str) -> String {
    (0..50).map(|n| format!("line {n} of file {i}{tag}\n")).collect()
}

fn ts_line(i: usize) -> String {
    match i % 5 {
        0 => format!("export function handler{i}(input: string, count: number): Promise<Result> {{"),
        1 => format!("  const value{i}: Record<string, number> = {{ key: {i}, other: \"text {i}\" }}"),
        2 => format!("  // step {i} of the pipeline"),
        3 => format!("  return await service.run(input, value{}, `template ${{count}}`)", i - 2),
        _ => "}".to_string(),
    }
}

fn big_ts(changed: bool) -> String {
    let mut out = String::new();
    for i in 0..BIG_TS_LINES {
        if changed && i % 97 == 0 {
            writeln!(out, "  const changed{i} = {i} + 1; // edited").unwrap();
        } else {
            writeln!(out, "{}", ts_line(i)).unwrap();
        }
    }
    out
}

fn entry(out: &mut Vec<u8>, path: &str, content: &str) {
    writeln!(out, "M 100644 inline {path}").unwrap();
    writeln!(out, "data {}", content.len()).unwrap();
    out.extend_from_slice(content.as_bytes());
    out.push(b'\n');
}

fn import_history(dir: &Path) {
    let mut child = Command::new("git")
        .args(["fast-import", "--quiet"])
        .current_dir(dir)
        .stdin(Stdio::piped())
        .spawn()
        .unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut out = Vec::new();
    for n in 1..=COMMITS {
        let message = format!("Commit number {n}\n");
        writeln!(out, "commit refs/heads/main").unwrap();
        writeln!(out, "mark :{n}").unwrap();
        writeln!(out, "committer Ann Author <ann@example.com> {}", stamp(n)).unwrap();
        writeln!(out, "data {}", message.len()).unwrap();
        out.extend_from_slice(message.as_bytes());
        if n > 1 {
            writeln!(out, "from :{}", n - 1).unwrap();
        }
        if n == 1 {
            for i in 0..BASE_FILES {
                entry(&mut out, &format!("d{}/f{i}.txt", i % 40), &file_body(i, ""));
            }
            entry(&mut out, "big.ts", &big_ts(false));
        } else if n % BIG_EVERY == 0 {
            for k in 0..BIG_FILES {
                entry(&mut out, &format!("bulk/b{k}.txt"), &file_body(k, &format!(" at {n}")));
            }
        } else {
            for k in 0..2 {
                entry(&mut out, &format!("hist/h{}.txt", (n + k) % 50), &file_body(n, &format!(" {k}")));
            }
        }
        out.push(b'\n');
        if out.len() > 1 << 20 {
            stdin.write_all(&out).unwrap();
            out.clear();
        }
    }
    stdin.write_all(&out).unwrap();
    drop(stdin);
    assert!(child.wait().unwrap().success());
}

fn setup_branches(work: &Path, root: &Path) {
    let remote = root.join("origin.git");
    git(root, &["init", "-q", "--bare", "-b", "main", "origin.git"]);
    git(work, &["remote", "add", "origin", &remote.to_string_lossy()]);
    let ids: Vec<String> = git(work, &["rev-list", "main"]).lines().map(String::from).collect();
    let mut refs = String::new();
    for b in 0..BRANCHES {
        writeln!(refs, "create refs/heads/b{b} {}", ids[b * 10]).unwrap();
    }
    pipe(work, &["update-ref", "--stdin"], &refs);
    git(work, &["push", "-q", "origin", "--all"]);
    git(work, &["fetch", "-q", "origin"]);
    let mut config = String::from("[branch \"main\"]\n\tremote = origin\n\tmerge = refs/heads/main\n");
    let mut behind = String::new();
    for b in 0..BRANCHES {
        write!(config, "[branch \"b{b}\"]\n\tremote = origin\n\tmerge = refs/heads/b{b}\n").unwrap();
        if b % 2 == 0 {
            writeln!(behind, "update refs/heads/b{b} {}", ids[b * 10 + 3]).unwrap();
        }
    }
    let path = work.join(".git/config");
    let mut text = std::fs::read_to_string(&path).unwrap();
    text.push_str(&config);
    std::fs::write(path, text).unwrap();
    pipe(work, &["update-ref", "--stdin"], &behind);
}

fn pipe(dir: &Path, args: &[&str], input: &str) {
    let mut child = Command::new("git")
        .args(args)
        .current_dir(dir)
        .stdin(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(input.as_bytes()).unwrap();
    assert!(child.wait().unwrap().success());
}

fn add_paths(work: &Path, paths: &[String]) {
    for chunk in paths.chunks(500) {
        let mut args = vec!["add", "-A", "--"];
        args.extend(chunk.iter().map(String::as_str));
        git(work, &args);
    }
}

fn make_working_changes(work: &Path) {
    let path = |i: usize| format!("d{}/f{i}.txt", i % 40);
    for i in 0..1800 {
        write(work, &path(i), &file_body(i, " changed"));
    }
    for i in 1800..2600 {
        std::fs::remove_file(work.join(path(i))).unwrap();
    }
    let mut renames = Vec::new();
    for i in 2600..3000 {
        let to = format!("moved/m{i}.txt");
        std::fs::create_dir_all(work.join("moved")).unwrap();
        std::fs::rename(work.join(path(i)), work.join(&to)).unwrap();
        renames.push(path(i));
        renames.push(to);
    }
    add_paths(work, &renames);
    let mut added = Vec::new();
    for i in 0..200 {
        let name = format!("staged/s{i}.txt");
        write(work, &name, &file_body(i, " new"));
        added.push(name);
    }
    add_paths(work, &added);
    for i in 0..800 {
        write(work, &format!("fresh/d{}/n{i}.txt", i % 20), &file_body(i, " untracked"));
    }
    write(work, "big.ts", &big_ts(true));
}

fn edit_body(changed: bool) -> String {
    let mut out = String::new();
    for i in 0..EDIT_LINES {
        if changed && matches!(i, 100 | 9999..=10001 | 19990) {
            writeln!(out, "  const changed{i} = {i} + 1; // edited").unwrap();
        } else {
            writeln!(out, "{}", ts_line(i)).unwrap();
        }
    }
    out
}

fn markdown_body() -> String {
    let mut lines: Vec<String> = Vec::with_capacity(MD_LINES + MD_SECTION);
    let mut i = 0;
    while lines.len() < MD_LINES {
        i += 1;
        lines.extend([
            format!("## Section {i} heading"),
            String::new(),
            format!("Paragraph {i} with **bold text**, *emphasis*, `inline code` and a [link](https://example.com/{i}) in it.{FILLER}"),
            format!("The second line of paragraph {i} continues with ~~strike~~ words and more plain text here.{FILLER}{FILLER}"),
            String::new(),
            format!("- [ ] task {i} open{FILLER}"),
            format!("- [x] task done {i}{FILLER}"),
            format!("- item {i} with `code`{FILLER}"),
            format!("  - nested {i}{FILLER}"),
            String::new(),
            format!("1. first {i}{FILLER}"),
            format!("2. second {i}{FILLER}"),
            String::new(),
            format!("> quote {i} line one{FILLER}"),
            format!("> quote {i} line two{FILLER}"),
            String::new(),
            "```swift".to_string(),
            format!("let value{i} = {i} + 1 // comment{FILLER}"),
            format!("print(value{i})"),
            "```".to_string(),
            String::new(),
            "| a | bb | ccc |".to_string(),
            "|---|---|---|".to_string(),
            format!("| {i} | text | more |{FILLER}"),
            String::new(),
            "---".to_string(),
            String::new(),
        ]);
    }
    lines.truncate(MD_LINES);
    let mut out = lines.join("\n");
    out.push('\n');
    out
}

fn make_edit_repo(root: &Path) {
    let edit = root.join("edit");
    init_at(&edit);
    write(&edit, "huge.ts", &edit_body(false));
    write(&edit, "huge.md", &markdown_body());
    commit_all(&edit, "base");
    write(&edit, "huge.ts", &edit_body(true));
}

fn make_family(root: &Path) -> PathBuf {
    let family = root.join("family");
    init_at(&family);
    write(&family, "README.md", "family\n");
    commit_all(&family, "base");
    for i in 0..10 {
        let nested = family.join(format!("apps/a{i}"));
        init_at(&nested);
        write(&nested, "main.ts", "export const a = 1\n");
        commit_all(&nested, "base");
        let deep = family.join(format!("libs/deep/l{i}"));
        init_at(&deep);
        write(&deep, "lib.ts", "export const l = 1\n");
        commit_all(&deep, "base");
    }
    write(&family.join("apps/a3"), "dirty.txt", "x\n");
    for i in 0..300 {
        write(&family, &format!("node_modules/p{i}/index.js"), "module.exports = 1\n");
    }
    for i in 0..200 {
        write(&family, &format!("docs/s{}/t{}/page.md", i % 20, i), "page\n");
    }
    family
}

fn build(root: &Path) -> Fixture {
    let work = root.join("work");
    init_at(&work);
    import_history(&work);
    git(&work, &["reset", "-q", "--hard", "main"]);
    setup_branches(&work, root);
    for i in 1..=2 {
        let target = root.join(format!("wt{i}"));
        git(&work, &["worktree", "add", "-q", &target.to_string_lossy(), "-b", &format!("wtb{i}")]);
    }
    make_working_changes(&work);
    make_edit_repo(root);
    let family = make_family(root);
    let ids: Vec<String> = git(&work, &["rev-list", "main"]).lines().map(String::from).collect();
    let at = |n: usize| ids[COMMITS - n].clone();
    Fixture {
        first: at(1),
        big: at(2500),
        small: at(2501),
        work,
        family,
    }
}

struct Report {
    rows: Vec<(String, f64, f64)>,
    failures: Vec<String>,
}

impl Report {
    fn measure<T>(&mut self, name: &str, mut f: impl FnMut() -> T) {
        let budget = BUDGETS
            .iter()
            .find(|(n, _)| *n == name)
            .unwrap_or_else(|| panic!("no budget for {name}"))
            .1;
        let mut times: Vec<f64> = (0..RUNS)
            .map(|_| {
                let started = Instant::now();
                std::hint::black_box(f());
                started.elapsed().as_secs_f64() * 1000.0
            })
            .collect();
        times.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let median = times[RUNS / 2];
        if median > budget {
            self.failures.push(format!("{name}: {median:.1} ms > budget {budget:.0} ms"));
        }
        self.rows.push((name.to_string(), median, budget));
    }

    fn print(&self) {
        println!("\n{:<32} {:>10} {:>10}", "operation", "median ms", "budget ms");
        for (name, median, budget) in &self.rows {
            println!("{name:<32} {median:>10.1} {budget:>10.0}");
        }
    }
}

fn open_at(path: &Path) -> std::sync::Arc<Repo> {
    open(path)
}

#[test]
#[ignore]
fn read_paths_stay_within_budget() {
    let keep = std::env::var_os("GLANCE_PERF_DIR").map(PathBuf::from);
    let temp = tempfile::tempdir().unwrap();
    let root = keep.unwrap_or_else(|| temp.path().to_path_buf());
    let built = Instant::now();
    let fx = build(&root);
    println!("fixtures built in {:.1} s at {}", built.elapsed().as_secs_f64(), root.display());

    let work = fx.work.to_string_lossy().into_owned();
    let repo = open_at(&fx.work);
    let mut report = Report { rows: Vec::new(), failures: Vec::new() };

    report.measure("open+head", || {
        let repo = open_at(&fx.work);
        repo.head().unwrap()
    });
    let changes = repo.working_changes().unwrap();
    assert!(changes.len() >= 3900, "fixture has {} changes", changes.len());
    report.measure("working_changes", || repo.working_changes().unwrap());
    report.measure("working_changes (fresh repo)", || open_at(&fx.work).working_changes().unwrap());
    report.measure("working_diff modified", || open_at(&fx.work).working_diff("d7/f7.txt".into()).unwrap());
    report.measure("working_diff big.ts", || {
        let diff = open_at(&fx.work).working_diff("big.ts".into()).unwrap();
        assert!(diff.hunks.iter().any(|h| h.lines.iter().any(|l| !l.tokens.is_empty())));
        diff
    });
    report.measure("working_diff untracked", || open_at(&fx.work).working_diff("fresh/d3/n3.txt".into()).unwrap());
    report.measure("working_diff deleted", || {
        let diff = open_at(&fx.work).working_diff("d1/f1801.txt".into()).unwrap();
        assert!(!diff.hunks.is_empty());
        diff
    });
    report.measure("working_diff renamed", || open_at(&fx.work).working_diff("moved/m2600.txt".into()).unwrap());

    report.measure("log first page", || {
        let page = open_at(&fx.work).log(0, PAGE).unwrap();
        assert_eq!(page.len(), PAGE as usize);
        page
    });
    report.measure("log deep page", || {
        let page = open_at(&fx.work).log(4000, PAGE).unwrap();
        assert_eq!(page.len(), PAGE as usize);
        page
    });
    report.measure("log first+next page", || {
        let repo = open_at(&fx.work);
        repo.log(0, PAGE).unwrap();
        repo.log(PAGE, PAGE).unwrap()
    });

    let commit = repo.commit(fx.big.clone()).unwrap();
    assert!(commit.files.len() >= BIG_FILES, "big commit has {} files", commit.files.len());
    report.measure("commit", || open_at(&fx.work).commit(fx.small.clone()).unwrap());
    report.measure("commit (big)", || {
        let commit = open_at(&fx.work).commit(fx.big.clone()).unwrap();
        assert!(commit.files.len() >= BIG_FILES);
        commit
    });
    report.measure("commit_stats", || open_at(&fx.work).commit_stats(fx.small.clone()).unwrap());
    report.measure("commit_stats (big)", || open_at(&fx.work).commit_stats(fx.big.clone()).unwrap());
    report.measure("file_diff", || open_at(&fx.work).file_diff(fx.small.clone(), "hist/h1.txt".into()).unwrap());
    report.measure("file_diff (big commit)", || open_at(&fx.work).file_diff(fx.big.clone(), "bulk/b7.txt".into()).unwrap());

    report.measure("file_lines expand", || {
        let lines = open_at(&fx.work).file_lines(None, "big.ts".into(), Side::New, 2000, 200).unwrap();
        assert_eq!(lines.lines.len(), 200);
        lines
    });
    report.measure("file_lines old side", || {
        open_at(&fx.work).file_lines(None, "big.ts".into(), Side::Old, 2000, 200).unwrap()
    });
    report.measure("file_lines whole file", || {
        let lines = open_at(&fx.work)
            .file_lines(None, "big.ts".into(), Side::New, 0, BIG_TS_LINES as u32)
            .unwrap();
        assert_eq!(lines.total as usize, BIG_TS_LINES);
        lines
    });
    report.measure("file_lines in commit", || {
        open_at(&fx.work).file_lines(Some(fx.first.clone()), "big.ts".into(), Side::New, 2000, 200).unwrap()
    });

    report.measure("branches", || {
        let branches = repo.branches().unwrap();
        assert!(branches.len() >= BRANCHES);
        branches
    });
    report.measure("worktrees", || {
        let trees = repo.worktrees().unwrap();
        assert_eq!(trees.len(), 3);
        trees
    });
    report.measure("sync_state", || repo.sync_state().unwrap());

    let family = fx.family.to_string_lossy().into_owned();
    let nested_dirty = fx.family.join("apps/a3").to_string_lossy().into_owned();
    report.measure("nested_repositories", || {
        let found = nested_repositories(family.clone()).unwrap();
        assert!(found.len() >= 20);
        found
    });
    report.measure("has_changes nested", || {
        assert!(has_changes(nested_dirty.clone()).unwrap());
    });
    report.measure("has_changes large repo", || has_changes(work.clone()).unwrap());
    report.measure("family_root", || family_root(nested_dirty.clone()));

    report.print();
    assert!(report.failures.is_empty(), "\n{}", report.failures.join("\n"));
}

use std::collections::{BTreeSet, HashMap};
use std::fs;
use std::path::Path;

const DB_DIR: &str = "GitHub Desktop/IndexedDB/file__0.indexeddb.leveldb";
const LOG_BLOCK: usize = 32768;
const LOG_HEADER: usize = 7;
const TABLE_FOOTER: usize = 48;
const SNAPPY: u8 = 1;
const ONE_BYTE_STRING: u8 = 0x22;
const TWO_BYTE_STRING: u8 = 0x63;
const MIN_PATH_LEN: usize = 2;
const MAX_BLOCK: usize = 64 * 1024 * 1024;
const PUT: u8 = 1;

struct Entry {
    key: Vec<u8>,
    seq: u64,
    kind: u8,
    value: Vec<u8>,
}

fn varint(bytes: &[u8], pos: &mut usize) -> Option<u64> {
    let mut value = 0u64;
    let mut shift = 0;
    loop {
        let byte = *bytes.get(*pos)?;
        *pos += 1;
        value |= u64::from(byte & 0x7f) << shift;
        if byte & 0x80 == 0 {
            return Some(value);
        }
        shift += 7;
        if shift > 63 {
            return None;
        }
    }
}

fn take<'a>(bytes: &'a [u8], pos: &mut usize, len: u64) -> Option<&'a [u8]> {
    let end = pos.checked_add(usize::try_from(len).ok()?)?;
    let slice = bytes.get(*pos..end)?;
    *pos = end;
    Some(slice)
}

fn log_records(bytes: &[u8]) -> Vec<Vec<u8>> {
    let mut records = Vec::new();
    let mut current = Vec::new();
    let mut pos = 0;
    while pos < bytes.len() {
        let room = LOG_BLOCK - pos % LOG_BLOCK;
        if room < LOG_HEADER {
            pos += room;
            continue;
        }
        let Some(header) = bytes.get(pos..pos + LOG_HEADER) else {
            break;
        };
        let len = usize::from(header[4]) | usize::from(header[5]) << 8;
        let kind = header[6];
        pos += LOG_HEADER;
        let Some(data) = bytes.get(pos..pos + len) else {
            break;
        };
        pos += len;
        match kind {
            1 => records.push(data.to_vec()),
            2 => {
                current.clear();
                current.extend_from_slice(data);
            }
            3 => current.extend_from_slice(data),
            4 => {
                current.extend_from_slice(data);
                records.push(std::mem::take(&mut current));
            }
            _ => {}
        }
    }
    records
}

fn batch_entries(record: &[u8]) -> Vec<Entry> {
    let mut entries = Vec::new();
    let Some(seq) = record
        .get(..8)
        .map(|head| u64::from_le_bytes(head.try_into().unwrap()))
    else {
        return entries;
    };
    let mut pos = 12;
    let mut index = 0;
    while let Some(&tag) = record.get(pos) {
        pos += 1;
        let Some(key_len) = varint(record, &mut pos) else {
            break;
        };
        let Some(key) = take(record, &mut pos, key_len) else {
            break;
        };
        let mut value = &record[0..0];
        if tag == PUT {
            let Some(value_len) = varint(record, &mut pos) else {
                break;
            };
            let Some(taken) = take(record, &mut pos, value_len) else {
                break;
            };
            value = taken;
        }
        entries.push(Entry {
            key: key.to_vec(),
            seq: seq + index,
            kind: tag,
            value: value.to_vec(),
        });
        index += 1;
    }
    entries
}

fn block_entries(block: &[u8]) -> Vec<(Vec<u8>, &[u8])> {
    let mut entries = Vec::new();
    let Some(tail) = block.len().checked_sub(4) else {
        return entries;
    };
    let restarts = u32::from_le_bytes(block[tail..].try_into().unwrap()) as usize;
    let Some(end) = restarts
        .checked_mul(4)
        .and_then(|size| tail.checked_sub(size))
    else {
        return entries;
    };
    let mut pos = 0;
    let mut key: Vec<u8> = Vec::new();
    while pos < end {
        let (Some(shared), Some(non_shared), Some(value_len)) = (
            varint(block, &mut pos),
            varint(block, &mut pos),
            varint(block, &mut pos),
        ) else {
            break;
        };
        let Some(suffix) = take(block, &mut pos, non_shared) else {
            break;
        };
        let Some(shared) = usize::try_from(shared).ok().filter(|&n| n <= key.len()) else {
            break;
        };
        let Some(value) = take(block, &mut pos, value_len) else {
            break;
        };
        key.truncate(shared);
        key.extend_from_slice(suffix);
        entries.push((key.clone(), value));
    }
    entries
}

fn read_block(table: &[u8], offset: u64, size: u64) -> Option<Vec<u8>> {
    let mut pos = usize::try_from(offset).ok()?;
    let data = take(table, &mut pos, size)?;
    let kind = *table.get(pos)?;
    if kind == SNAPPY {
        let len = snap::raw::decompress_len(data).ok()?;
        if len > MAX_BLOCK {
            return None;
        }
        snap::raw::Decoder::new().decompress_vec(data).ok()
    } else {
        Some(data.to_vec())
    }
}

fn table_entries(table: &[u8]) -> Vec<Entry> {
    let mut values = Vec::new();
    let Some(footer_start) = table.len().checked_sub(TABLE_FOOTER) else {
        return values;
    };
    let footer = &table[footer_start..];
    let mut pos = 0;
    let (Some(_), Some(_), Some(index_offset), Some(index_size)) = (
        varint(footer, &mut pos),
        varint(footer, &mut pos),
        varint(footer, &mut pos),
        varint(footer, &mut pos),
    ) else {
        return values;
    };
    let Some(index) = read_block(table, index_offset, index_size) else {
        return values;
    };
    for (_, handle) in block_entries(&index) {
        let mut at = 0;
        let (Some(offset), Some(size)) = (varint(handle, &mut at), varint(handle, &mut at)) else {
            continue;
        };
        let Some(block) = read_block(table, offset, size) else {
            continue;
        };
        for (internal, value) in block_entries(&block) {
            let Some(split) = internal.len().checked_sub(8) else {
                continue;
            };
            let tag = u64::from_le_bytes(internal[split..].try_into().unwrap());
            values.push(Entry {
                key: internal[..split].to_vec(),
                seq: tag >> 8,
                kind: (tag & 0xff) as u8,
                value: value.to_vec(),
            });
        }
    }
    values
}

fn string_at(bytes: &[u8], at: usize) -> Option<String> {
    let tag = bytes[at];
    let mut pos = at + 1;
    let len = varint(bytes, &mut pos)?;
    let raw = take(bytes, &mut pos, len)?;
    let text = match tag {
        ONE_BYTE_STRING => raw.iter().map(|&b| char::from(b)).collect::<String>(),
        _ => {
            if raw.len() % 2 != 0 {
                return None;
            }
            let units: Vec<u16> = raw
                .chunks_exact(2)
                .map(|pair| u16::from_le_bytes([pair[0], pair[1]]))
                .collect();
            String::from_utf16(&units).ok()?
        }
    };
    let plausible =
        text.len() >= MIN_PATH_LEN && text.starts_with('/') && !text.chars().any(char::is_control);
    plausible.then_some(text)
}

fn collect_paths(value: &[u8], into: &mut BTreeSet<String>) {
    for at in 0..value.len() {
        if matches!(value[at], ONE_BYTE_STRING | TWO_BYTE_STRING) {
            if let Some(text) = string_at(value, at) {
                into.insert(text);
            }
        }
    }
}

fn is_repo_root(path: &str) -> bool {
    let git = Path::new(path).join(".git");
    if git.is_dir() {
        return true;
    }
    let Ok(text) = fs::read_to_string(&git) else {
        return false;
    };
    let Some(target) = text.trim().strip_prefix("gitdir:") else {
        return false;
    };
    Path::new(target.trim())
        .parent()
        .and_then(Path::file_name)
        .is_some_and(|name| name == "worktrees")
}

fn candidate_paths(db: &Path) -> BTreeSet<String> {
    let mut paths = BTreeSet::new();
    let Ok(files) = fs::read_dir(db) else {
        return paths;
    };
    let mut latest: HashMap<Vec<u8>, Entry> = HashMap::new();
    let mut keep = |entry: Entry| match latest.get(&entry.key) {
        Some(known) if known.seq > entry.seq => {}
        _ => {
            latest.insert(entry.key.clone(), entry);
        }
    };
    for file in files.flatten() {
        let file = file.path();
        let extension = file.extension().and_then(|e| e.to_str());
        if !matches!(extension, Some("log" | "ldb")) {
            continue;
        }
        let Ok(bytes) = fs::read(&file) else {
            continue;
        };
        if extension == Some("log") {
            for record in log_records(&bytes) {
                batch_entries(&record).into_iter().for_each(&mut keep);
            }
        } else {
            table_entries(&bytes).into_iter().for_each(&mut keep);
        }
    }
    for entry in latest.values().filter(|entry| entry.kind == PUT) {
        collect_paths(&entry.value, &mut paths);
    }
    paths
}

#[uniffi::export]
pub fn import_desktop_repositories(app_support_dir: String) -> Vec<String> {
    let db = Path::new(&app_support_dir).join(DB_DIR);
    candidate_paths(&db)
        .into_iter()
        .filter(|path| is_repo_root(path))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn put_varint(out: &mut Vec<u8>, mut value: u64) {
        while value >= 0x80 {
            out.push((value & 0x7f) as u8 | 0x80);
            value >>= 7;
        }
        out.push(value as u8);
    }

    fn one_byte(text: &str) -> Vec<u8> {
        let mut out = vec![ONE_BYTE_STRING];
        put_varint(&mut out, text.len() as u64);
        out.extend_from_slice(text.as_bytes());
        out
    }

    fn two_byte(text: &str) -> Vec<u8> {
        let units: Vec<u8> = text.encode_utf16().flat_map(u16::to_le_bytes).collect();
        let mut out = vec![0, TWO_BYTE_STRING];
        put_varint(&mut out, units.len() as u64);
        out.extend_from_slice(&units);
        out
    }

    fn value_of(strings: &[Vec<u8>]) -> Vec<u8> {
        let mut out = vec![0xff, 0x10, b'o'];
        for string in strings {
            out.extend_from_slice(&one_byte("path"));
            out.extend_from_slice(string);
        }
        out.push(b'{');
        out
    }

    fn batch(seq: u64, entries: &[(&[u8], Option<&[u8]>)]) -> Vec<u8> {
        let mut out = seq.to_le_bytes().to_vec();
        out.extend_from_slice(&(entries.len() as u32).to_le_bytes());
        for (key, value) in entries {
            out.push(if value.is_some() { PUT } else { 0 });
            put_varint(&mut out, key.len() as u64);
            out.extend_from_slice(key);
            if let Some(value) = value {
                put_varint(&mut out, value.len() as u64);
                out.extend_from_slice(value);
            }
        }
        out
    }

    fn write_log(records: &[Vec<u8>]) -> Vec<u8> {
        let mut out = Vec::new();
        for record in records {
            let mut rest = record.as_slice();
            let mut first = true;
            loop {
                let room = LOG_BLOCK - out.len() % LOG_BLOCK;
                if room < LOG_HEADER {
                    out.extend(std::iter::repeat(0).take(room));
                    continue;
                }
                let take = rest.len().min(room - LOG_HEADER);
                let last = take == rest.len();
                let kind = match (first, last) {
                    (true, true) => 1,
                    (true, false) => 2,
                    (false, false) => 3,
                    (false, true) => 4,
                };
                out.extend_from_slice(&[0; 4]);
                out.extend_from_slice(&(take as u16).to_le_bytes());
                out.push(kind);
                out.extend_from_slice(&rest[..take]);
                rest = &rest[take..];
                first = false;
                if last {
                    break;
                }
            }
        }
        out
    }

    fn block(entries: &[(&[u8], &[u8])]) -> Vec<u8> {
        let mut out = Vec::new();
        for (key, value) in entries {
            put_varint(&mut out, 0);
            put_varint(&mut out, key.len() as u64);
            put_varint(&mut out, value.len() as u64);
            out.extend_from_slice(key);
            out.extend_from_slice(value);
        }
        out.extend_from_slice(&0u32.to_le_bytes());
        out.extend_from_slice(&1u32.to_le_bytes());
        out
    }

    fn write_table(values: &[Vec<u8>], compress: bool) -> Vec<u8> {
        let keys: Vec<Vec<u8>> = (0..values.len())
            .map(|index| {
                let mut key = format!("key{index}").into_bytes();
                key.extend_from_slice(&((1u64 << 8) | u64::from(PUT)).to_le_bytes());
                key
            })
            .collect();
        let entries: Vec<(&[u8], &[u8])> = keys
            .iter()
            .zip(values)
            .map(|(key, value)| (key.as_slice(), value.as_slice()))
            .collect();
        let plain = block(&entries);
        let (data, kind) = if compress {
            (
                snap::raw::Encoder::new().compress_vec(&plain).unwrap(),
                SNAPPY,
            )
        } else {
            (plain, 0)
        };
        let mut table = data.clone();
        table.push(kind);
        table.extend_from_slice(&[0; 4]);
        let mut handle = Vec::new();
        put_varint(&mut handle, 0);
        put_varint(&mut handle, data.len() as u64);
        let index = block(&[(b"key".as_slice(), handle.as_slice())]);
        let index_offset = table.len() as u64;
        table.extend_from_slice(&index);
        table.push(0);
        table.extend_from_slice(&[0; 4]);
        let mut footer = Vec::new();
        put_varint(&mut footer, 0);
        put_varint(&mut footer, 0);
        put_varint(&mut footer, index_offset);
        put_varint(&mut footer, index.len() as u64);
        footer.resize(TABLE_FOOTER - 8, 0);
        footer.extend_from_slice(&[0x57, 0xfb, 0x80, 0x8b, 0x24, 0x75, 0x47, 0xdb]);
        table.extend_from_slice(&footer);
        table
    }

    struct Fixture {
        support: tempfile::TempDir,
        repos: tempfile::TempDir,
    }

    impl Fixture {
        fn new() -> Fixture {
            let support = tempfile::tempdir().unwrap();
            fs::create_dir_all(support.path().join(DB_DIR)).unwrap();
            Fixture {
                support,
                repos: tempfile::tempdir().unwrap(),
            }
        }

        fn dir(&self, name: &str) -> String {
            let path = self.repos.path().join(name);
            fs::create_dir_all(&path).unwrap();
            path.to_str().unwrap().to_string()
        }

        fn repo(&self, name: &str) -> String {
            let path = self.dir(name);
            fs::create_dir(Path::new(&path).join(".git")).unwrap();
            path
        }

        fn linked(&self, name: &str, gitdir: &str) -> String {
            let path = self.dir(name);
            fs::write(Path::new(&path).join(".git"), format!("gitdir: {gitdir}\n")).unwrap();
            path
        }

        fn log(&self, paths: &[&str]) {
            let strings: Vec<Vec<u8>> = paths.iter().map(|p| one_byte(p)).collect();
            let record = batch(1, &[(b"k".as_slice(), Some(value_of(&strings).as_slice()))]);
            fs::write(
                self.support.path().join(DB_DIR).join("000004.log"),
                write_log(&[record]),
            )
            .unwrap();
        }

        fn table(&self, strings: Vec<Vec<u8>>, compress: bool) {
            let table = write_table(&[value_of(&strings)], compress);
            fs::write(self.support.path().join(DB_DIR).join("000005.ldb"), table).unwrap();
        }

        fn import(&self) -> Vec<String> {
            import_desktop_repositories(self.support.path().to_str().unwrap().to_string())
        }
    }

    #[test]
    fn reads_uncompressed_log() {
        let fixture = Fixture::new();
        let repo = fixture.repo("alpha");
        fixture.log(&[&repo]);
        assert_eq!(fixture.import(), vec![repo]);
    }

    #[test]
    fn reads_snappy_table() {
        let fixture = Fixture::new();
        let repo = fixture.repo("alpha");
        fixture.table(vec![one_byte(&repo)], true);
        assert_eq!(fixture.import(), vec![repo]);
    }

    #[test]
    fn reads_plain_table() {
        let fixture = Fixture::new();
        let repo = fixture.repo("alpha");
        fixture.table(vec![one_byte(&repo)], false);
        assert_eq!(fixture.import(), vec![repo]);
    }

    #[test]
    fn reads_two_byte_strings() {
        let fixture = Fixture::new();
        let repo = fixture.repo("proyecto-é");
        fixture.table(vec![two_byte(&repo)], true);
        assert_eq!(fixture.import(), vec![repo]);
    }

    #[test]
    fn reads_records_split_across_blocks() {
        let fixture = Fixture::new();
        let repo = fixture.repo("alpha");
        let filler = "x".repeat(LOG_BLOCK + 500);
        let strings = vec![one_byte(&filler), one_byte(&repo)];
        let record = batch(2, &[(b"k".as_slice(), Some(value_of(&strings).as_slice()))]);
        let before = batch(1, &[(b"k".as_slice(), Some(b"small".as_slice()))]);
        fs::write(
            fixture.support.path().join(DB_DIR).join("000004.log"),
            write_log(&[before, record]),
        )
        .unwrap();
        assert_eq!(fixture.import(), vec![repo]);
    }

    #[test]
    fn keeps_worktrees_and_drops_submodules() {
        let fixture = Fixture::new();
        let main = fixture.repo("main");
        let worktree = fixture.linked("wt", "/somewhere/main/.git/worktrees/wt");
        let submodule = fixture.linked("sub", "/somewhere/main/.git/modules/sub");
        let bare = fixture.dir("plain");
        let nested = format!("{main}/inner");
        fs::create_dir_all(&nested).unwrap();
        fixture.log(&[&main, &worktree, &submodule, &bare, &nested]);
        let mut expected = vec![main, worktree];
        expected.sort();
        assert_eq!(fixture.import(), expected);
    }

    #[test]
    fn keeps_worktrees_of_repos_under_a_modules_folder() {
        let fixture = Fixture::new();
        let worktree = fixture.linked("wt", "/code/modules/main/.git/worktrees/wt");
        let submodule = fixture.linked("sub", "/code/modules/main/.git/modules/sub");
        fixture.log(&[&worktree, &submodule]);
        assert_eq!(fixture.import(), vec![worktree]);
    }

    #[test]
    fn drops_deleted_keys() {
        let fixture = Fixture::new();
        let kept = fixture.repo("kept");
        let removed = fixture.repo("removed");
        let put = |seq, key: &'static [u8], path: &str| {
            batch(seq, &[(key, Some(value_of(&[one_byte(path)]).as_slice()))])
        };
        let records = [
            put(1, b"a", &kept),
            put(2, b"b", &removed),
            batch(3, &[(b"b".as_slice(), None)]),
        ];
        fs::write(
            fixture.support.path().join(DB_DIR).join("000004.log"),
            write_log(&records),
        )
        .unwrap();
        assert_eq!(fixture.import(), vec![kept]);
    }

    #[test]
    fn newest_sequence_wins_across_files() {
        let fixture = Fixture::new();
        let old = fixture.repo("old");
        let new = fixture.repo("new");
        fixture.table(vec![one_byte(&old)], true);
        let record = batch(
            5,
            &[(
                b"key0".as_slice(),
                Some(value_of(&[one_byte(&new)]).as_slice()),
            )],
        );
        fs::write(
            fixture.support.path().join(DB_DIR).join("000006.log"),
            write_log(&[record]),
        )
        .unwrap();
        assert_eq!(fixture.import(), vec![new]);
    }

    #[test]
    fn skips_oversized_snappy_blocks() {
        let mut bomb = Vec::new();
        put_varint(&mut bomb, (MAX_BLOCK + 1) as u64);
        assert!(read_block(&[bomb.clone(), vec![SNAPPY]].concat(), 0, bomb.len() as u64).is_none());
    }

    #[test]
    fn drops_missing_paths_and_duplicates() {
        let fixture = Fixture::new();
        let repo = fixture.repo("alpha");
        let gone = format!("{}/gone", fixture.repos.path().to_str().unwrap());
        fixture.log(&[&repo, &gone, &repo]);
        fixture.table(vec![one_byte(&repo), one_byte(&gone)], true);
        assert_eq!(fixture.import(), vec![repo]);
    }

    #[test]
    fn sorts_the_result() {
        let fixture = Fixture::new();
        let b = fixture.repo("b");
        let a = fixture.repo("a");
        fixture.log(&[&b, &a]);
        assert_eq!(fixture.import(), vec![a, b]);
    }

    #[test]
    fn missing_folder_gives_empty_list() {
        let dir = tempfile::tempdir().unwrap();
        let list = import_desktop_repositories(dir.path().to_str().unwrap().to_string());
        assert!(list.is_empty());
    }

    #[test]
    fn leaves_the_database_untouched() {
        let fixture = Fixture::new();
        let repo = fixture.repo("alpha");
        fixture.log(&[&repo]);
        let db = fixture.support.path().join(DB_DIR);
        let names = || {
            let mut names: Vec<_> = fs::read_dir(&db)
                .unwrap()
                .map(|e| e.unwrap().file_name())
                .collect();
            names.sort();
            names
        };
        let before = (names(), fs::read(db.join("000004.log")).unwrap());
        fixture.import();
        assert_eq!(before, (names(), fs::read(db.join("000004.log")).unwrap()));
    }

    #[test]
    #[ignore]
    fn prints_real_desktop_repositories() {
        let home = std::env::var("HOME").unwrap();
        let list = import_desktop_repositories(format!("{home}/Library/Application Support"));
        for path in &list {
            println!("{path}");
        }
        assert!(!list.is_empty());
    }
}

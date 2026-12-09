//! Allocated space by immediate child of a folder, without following links or crossing into other file systems.

use crate::util::unescape_octal;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::ffi::OsString;
use std::fs;
use std::os::unix::ffi::OsStringExt;
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;
use std::time::{Duration, Instant};

const SCAN_SECONDS: u64 = 5;
const MAX_ROWS: usize = 250;

/// The system's message for an error, without Rust's "(os error N)".
fn message(error: &std::io::Error) -> String {
    let text = error.to_string();
    text.split(" (os error").next().unwrap_or(&text).to_owned()
}

pub fn scan(folder: Option<&str>) -> Value {
    match scan_folder(folder) {
        Ok(result) => result,
        Err(error) => json!({"error": message(&error)}),
    }
}

fn scan_folder(folder: Option<&str>) -> std::io::Result<Value> {
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/"));
    let chosen = match folder.filter(|text| !text.is_empty()) {
        None => home.clone(),
        Some("~") => home.clone(),
        Some(text) if text.starts_with("~/") => home.join(&text[2..]),
        Some(text) => PathBuf::from(text),
    };
    let root = fs::canonicalize(chosen)?;
    let device = fs::metadata(&root)?.dev();
    let mounts: HashSet<PathBuf> = fs::read("/proc/self/mountinfo")?
        .split(|byte| *byte == b'\n')
        .filter_map(|line| line.split(|byte| *byte == b' ').nth(4).map(|target| PathBuf::from(OsString::from_vec(unescape_octal(target)))))
        .collect();
    let deadline = Instant::now() + Duration::from_secs(SCAN_SECONDS);
    let mut seen_links = HashSet::new();
    let mut skipped = 0;
    let mut partial = false;
    let mut measure = |info: &fs::Metadata| {
        if info.nlink() > 1 && info.is_file() && !seen_links.insert(info.ino()) {
            return 0;
        }
        info.blocks() * 512
    };

    let mut rows = Vec::new();
    for child in fs::read_dir(&root)? {
        if Instant::now() >= deadline {
            partial = true;
            break;
        }
        let Ok(child) = child else { skipped += 1; continue };
        let path = child.path();
        if mounts.contains(&path) {
            continue;
        }
        let Ok(info) = fs::symlink_metadata(&path) else { skipped += 1; continue };
        if info.dev() != device {
            continue;
        }
        let directory = info.is_dir();
        let mut size = measure(&info);
        let mut pending: Vec<PathBuf> = if directory { vec![path.clone()] } else { Vec::new() };
        while let Some(next) = pending.pop() {
            if Instant::now() >= deadline {
                partial = true;
                break;
            }
            let Ok(entries) = fs::read_dir(&next) else { skipped += 1; continue };
            for entry in entries {
                if Instant::now() >= deadline {
                    partial = true;
                    break;
                }
                let Ok(entry) = entry else { skipped += 1; continue };
                let inner = entry.path();
                if mounts.contains(&inner) {
                    continue;
                }
                let Ok(sub) = fs::symlink_metadata(&inner) else { skipped += 1; continue };
                if sub.dev() != device {
                    continue;
                }
                size += measure(&sub);
                if sub.is_dir() {
                    pending.push(inner);
                }
            }
            if partial {
                break;
            }
        }
        rows.push((child.file_name().to_string_lossy().into_owned(), path.to_string_lossy().into_owned(), size, directory));
        if partial {
            break;
        }
    }
    rows.sort_by(|a, b| b.2.cmp(&a.2).then_with(|| a.0.cmp(&b.0)));
    let total: u64 = rows.iter().map(|row| row.2).sum();
    let count = rows.len();
    let parent = root.parent().map_or(String::new(), |parent| parent.to_string_lossy().into_owned());
    Ok(json!({
        "path": root.to_string_lossy(), "parent": parent,
        "rows": rows.iter().take(MAX_ROWS).map(|(name, path, bytes, directory)| json!({"name": name, "path": path, "bytes": bytes, "directory": directory})).collect::<Vec<_>>(),
        "partial": partial, "skipped": skipped, "total": total, "count": count,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folder_sizes() {
        let folder = std::env::temp_dir().join(format!("shrew-diskmap-{}", std::process::id()));
        fs::create_dir_all(folder.join("big/inner")).unwrap();
        fs::write(folder.join("big/inner/data"), vec![1u8; 100_000]).unwrap();
        fs::write(folder.join("small.txt"), "hello").unwrap();
        std::os::unix::fs::symlink("/usr", folder.join("link")).unwrap();
        let result = scan(folder.to_str());
        let rows = result["rows"].as_array().unwrap();
        assert_eq!(rows[0]["name"], "big");
        assert_eq!(rows[0]["directory"], true);
        assert!(rows[0]["bytes"].as_u64().unwrap() >= 100_000);
        assert!(rows.iter().find(|row| row["name"] == "link").unwrap()["bytes"].as_u64().unwrap() < 100_000, "links aren't followed");
        assert_eq!(result["count"], 3);
        assert_eq!(scan(Some("/no/such/folder"))["error"], "No such file or directory");
        fs::remove_dir_all(folder).unwrap();
    }
}

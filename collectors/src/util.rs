//! Helpers every collector shares: reading kernel files, globbing, and running tools with a time limit.

use serde_json::Value;
use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::CStr;
use std::fs;
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// A regular expression compiled once, on first use.
#[macro_export]
macro_rules! regex {
    ($pattern:expr) => {{
        static COMPILED: std::sync::LazyLock<regex::Regex> =
            std::sync::LazyLock::new(|| regex::Regex::new($pattern).expect("valid pattern"));
        &*COMPILED
    }};
}

// Files whose read timed out: a power-supply or sensor driver whose firmware stopped answering.
static TIMED_OUT: Mutex<Vec<String>> = Mutex::new(Vec::new());

thread_local! {
    // Tests point this at a made-up folder.
    static SYS_ROOT: RefCell<PathBuf> = RefCell::new(PathBuf::from("/sys"));
}

/// The sysfs root.
pub fn sys() -> PathBuf {
    SYS_ROOT.with(|root| root.borrow().clone())
}

pub fn set_sys(root: &Path) {
    SYS_ROOT.with(|current| *current.borrow_mut() = root.to_path_buf());
}

/// A file's text, trimmed, or "" if it can't be read.
pub fn read(path: impl AsRef<Path>) -> String {
    let path = path.as_ref();
    match fs::read(path) {
        Ok(bytes) => String::from_utf8_lossy(&bytes).replace("\r\n", "\n").trim().to_owned(),
        Err(error) => {
            if error.raw_os_error() == Some(libc::ETIMEDOUT) {
                TIMED_OUT.lock().unwrap().push(path.display().to_string());
            }
            String::new()
        }
    }
}

pub fn timed_out() -> Vec<String> {
    TIMED_OUT.lock().unwrap().clone()
}

/// A whole number written in plain digits, with an optional minus sign.
pub fn integer(text: &str) -> Option<i128> {
    let digits = text.trim_start_matches('-');
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

/// A file holding a whole number, divided into the unit wanted.
pub fn numeric(path: impl AsRef<Path>, divisor: f64) -> Option<f64> {
    integer(&read(path)).map(|value| value as f64 / divisor)
}

/// Any finite number.
pub fn number(text: &str) -> Option<f64> {
    text.trim().parse::<f64>().ok().filter(|value| value.is_finite())
}

pub fn is_digits(text: &str) -> bool {
    !text.is_empty() && text.bytes().all(|byte| byte.is_ascii_digit())
}

/// Text before and after the first `separator`, like Python's str.partition.
pub fn partition<'a>(text: &'a str, separator: &str) -> (&'a str, &'a str) {
    text.split_once(separator).unwrap_or((text, ""))
}

pub fn largest(values: impl IntoIterator<Item = f64>) -> Option<f64> {
    values.into_iter().fold(None, |best, value| Some(best.map_or(value, |best: f64| best.max(value))))
}

pub fn name(path: &Path) -> String {
    path.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default()
}

/// The path with links followed, or the path itself if that fails.
pub fn resolve(path: &Path) -> PathBuf {
    fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf())
}

/// Paths under `base` matching `pattern`, a slash-separated list of shell wildcards (`*`, `?`, `[0-9]`), sorted.
pub fn glob(base: &Path, pattern: &str) -> Vec<PathBuf> {
    let mut paths = vec![base.to_path_buf()];
    for part in pattern.split('/') {
        let mut next = Vec::new();
        for path in &paths {
            if part.contains(['*', '?', '[']) {
                let Ok(entries) = fs::read_dir(path) else { continue };
                for entry in entries.flatten() {
                    let file = entry.file_name();
                    if wildcard(part.as_bytes(), file.as_bytes()) {
                        next.push(path.join(file));
                    }
                }
            } else {
                let candidate = path.join(part);
                if candidate.symlink_metadata().is_ok() {
                    next.push(candidate);
                }
            }
        }
        paths = next;
    }
    paths.sort();
    paths
}

fn wildcard(pattern: &[u8], name: &[u8]) -> bool {
    match pattern.first() {
        None => name.is_empty(),
        Some(b'*') => (0..=name.len()).any(|skip| wildcard(&pattern[1..], &name[skip..])),
        Some(b'?') => !name.is_empty() && wildcard(&pattern[1..], &name[1..]),
        Some(b'[') if pattern.contains(&b']') => {
            let end = pattern.iter().position(|&byte| byte == b']').unwrap();
            let Some(&byte) = name.first() else { return false };
            let set = &pattern[1..end];
            let mut found = false;
            let mut index = 0;
            while index < set.len() {
                if index + 2 < set.len() && set[index + 1] == b'-' {
                    found |= set[index] <= byte && byte <= set[index + 2];
                    index += 3;
                } else {
                    found |= set[index] == byte;
                    index += 1;
                }
            }
            found && wildcard(&pattern[end + 1..], &name[1..])
        }
        Some(&literal) => name.first() == Some(&literal) && wildcard(&pattern[1..], &name[1..]),
    }
}

/// Where a program is on PATH.
pub fn which(program: &str) -> Option<PathBuf> {
    let path = std::env::var_os("PATH")?;
    std::env::split_paths(&path).map(|folder| folder.join(program)).find(|candidate| {
        candidate.metadata().is_ok_and(|info| info.is_file() && info.permissions().mode() & 0o111 != 0)
    })
}

/// Run a program for at most `seconds`. Its success and output, or None if it didn't start or ran out of time.
pub fn run(program: &str, arguments: &[&str], seconds: f64) -> Option<(bool, String)> {
    let mut child = Command::new(program)
        .args(arguments)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let mut stdout = child.stdout.take()?;
    let reader = std::thread::spawn(move || {
        let mut output = Vec::new();
        let _ = stdout.read_to_end(&mut output);
        output
    });
    let deadline = Instant::now() + Duration::from_secs_f64(seconds);
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(2)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return None;
            }
        }
    };
    let output = reader.join().ok()?;
    Some((status.success(), String::from_utf8_lossy(&output).into_owned()))
}

/// A program's trimmed output, or "" if it failed.
pub fn command_line(program: &str, arguments: &[&str]) -> String {
    match run(program, arguments, 1.5) {
        Some((true, output)) => output.trim().to_owned(),
        _ => String::new(),
    }
}

/// A reply from the system bus, through `busctl --json`, without its type wrapper.
pub fn bus_json(arguments: &[&str]) -> Option<Value> {
    let mut all = vec!["--system", "--json=short"];
    all.extend_from_slice(arguments);
    let (true, reply) = run("busctl", &all, 0.65)? else { return None };
    let mut value: Value = serde_json::from_str(&reply).ok()?;
    value.get_mut("data").map(Value::take)
}

pub fn monotonic() -> f64 {
    let mut now = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut now) };
    now.tv_sec as f64 + now.tv_nsec as f64 / 1e9
}

pub fn unix_time() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |since| since.as_secs_f64())
}

extern "C" {
    fn tzset();
}

/// Today's local date, as YYYY-MM-DD.
pub fn today() -> String {
    unsafe {
        tzset();
        let now = libc::time(std::ptr::null_mut());
        let mut local: libc::tm = std::mem::zeroed();
        libc::localtime_r(&now, &mut local);
        format!("{:04}-{:02}-{:02}", local.tm_year + 1900, local.tm_mon + 1, local.tm_mday)
    }
}

pub struct Uname {
    pub release: String,
    pub machine: String,
    pub node: String,
}

pub fn uname() -> Uname {
    let mut info: libc::utsname = unsafe { std::mem::zeroed() };
    unsafe { libc::uname(&mut info) };
    let text = |field: &[libc::c_char]| unsafe { CStr::from_ptr(field.as_ptr()) }.to_string_lossy().into_owned();
    Uname { release: text(&info.release), machine: text(&info.machine), node: text(&info.nodename) }
}

pub fn sysconf(name: libc::c_int) -> i64 {
    unsafe { libc::sysconf(name) as i64 }
}

/// A user's login name, or their number if they have none.
pub fn username(uid: u32) -> String {
    static NAMES: Mutex<Option<HashMap<u32, String>>> = Mutex::new(None);
    let mut names = NAMES.lock().unwrap();
    names
        .get_or_insert_with(HashMap::new)
        .entry(uid)
        .or_insert_with(|| {
            let mut entry: libc::passwd = unsafe { std::mem::zeroed() };
            let mut buffer = vec![0 as libc::c_char; 16384];
            let mut found = std::ptr::null_mut();
            let code = unsafe { libc::getpwuid_r(uid, &mut entry, buffer.as_mut_ptr(), buffer.len(), &mut found) };
            if code == 0 && !found.is_null() {
                unsafe { CStr::from_ptr(entry.pw_name) }.to_string_lossy().into_owned()
            } else {
                uid.to_string()
            }
        })
        .clone()
}

/// Undo the octal escapes (`\040` for a space) the kernel writes in mount tables.
pub fn unescape_octal(text: &[u8]) -> Vec<u8> {
    let mut result = Vec::with_capacity(text.len());
    let mut index = 0;
    while index < text.len() {
        if text[index] == b'\\' && index + 4 <= text.len() && text[index + 1..index + 4].iter().all(|b| (b'0'..=b'7').contains(b)) {
            let code = text[index + 1..index + 4].iter().fold(0u32, |sum, digit| sum * 8 + u32::from(digit - b'0'));
            result.push(code as u8);
            index += 4;
        } else {
            result.push(text[index]);
            index += 1;
        }
    }
    result
}

/// An object's number, or None.
pub fn get_f64(value: &Value, key: &str) -> Option<f64> {
    value.get(key).and_then(Value::as_f64)
}

pub fn get_str<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

/// Python's truthiness, for values from JSON.
pub fn truthy(value: Option<&Value>) -> bool {
    match value {
        None | Some(Value::Null) => false,
        Some(Value::Bool(flag)) => *flag,
        Some(Value::Number(number)) => number.as_f64() != Some(0.0),
        Some(Value::String(text)) => !text.is_empty(),
        Some(Value::Array(items)) => !items.is_empty(),
        Some(Value::Object(map)) => !map.is_empty(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wildcards() {
        assert!(wildcard(b"cpu[0-9]*", b"cpu12"));
        assert!(!wildcard(b"cpu[0-9]*", b"cpufreq"));
        assert!(wildcard(b"card[0-9]", b"card1"));
        assert!(!wildcard(b"card[0-9]", b"card1-eDP-1"));
        assert!(wildcard(b"temp*_input", b"temp1_input"));
        assert!(wildcard(b"*.gpu", b"3d00000.gpu"));
    }

    #[test]
    fn mount_escapes() {
        assert_eq!(unescape_octal(br"/media/My\040Disk"), b"/media/My Disk");
        assert_eq!(unescape_octal(br"/back\134slash"), b"/back\\slash");
        assert_eq!(unescape_octal(br"/end\04"), br"/end\04");
    }

    #[test]
    fn numbers() {
        assert_eq!(integer("-42"), Some(-42));
        assert_eq!(integer("4.2"), None);
        assert_eq!(integer("-"), None);
        assert_eq!(number(" 1.5 "), Some(1.5));
        assert_eq!(number("[N/A]"), None);
        assert_eq!(number("inf"), None);
    }
}

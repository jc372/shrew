//! Finding a collector (docs/COLLECTORS.md): a Python script first, for trying one out, then a native program.

use std::path::Path;

#[derive(Debug, Clone, PartialEq)]
pub struct Command {
    pub program: String,
    pub arguments: Vec<String>,
}

fn executable(path: &Path) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        path.metadata().map(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0).unwrap_or(false)
    }
    #[cfg(not(unix))]
    {
        path.is_file()
    }
}

/// How to run collector `name` ("sample" or "diskmap") from `folder`, with `python` for a script. Paths use "/", as
/// Qt does on every system.
pub fn collector_command(name: &str, folder: &str, python: &str) -> Option<Command> {
    let join = |file: &str| format!("{}/{}", folder.trim_end_matches(['/', '\\']), file);
    let script = join(&format!("{name}.py"));
    if Path::new(&script).is_file() {
        return Some(Command { program: python.to_string(), arguments: vec!["-S".into(), script] });
    }
    [format!("{name}.exe"), name.to_string()]
        .iter()
        .map(|candidate| join(candidate))
        .find(|program| executable(Path::new(program)))
        .map(|program| Command { program, arguments: Vec::new() })
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::fs;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn script_before_program() {
        let root = std::env::temp_dir().join(format!("shrew-core-collectors-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let folder = root.to_str().unwrap();
        assert_eq!(collector_command("sample", folder, "python3"), None);
        let native = root.join("sample");
        fs::write(&native, "#!/bin/sh\necho {}\n").unwrap();
        assert_eq!(collector_command("sample", folder, "python3"), None, "not executable yet");
        fs::set_permissions(&native, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(collector_command("sample", folder, "python3").unwrap().program, format!("{folder}/sample"));
        fs::write(root.join("sample.py"), "print('{}')\n").unwrap();
        let script = collector_command("sample", &format!("{folder}/"), "python3").unwrap();
        assert_eq!(script, Command { program: "python3".into(), arguments: vec!["-S".into(), format!("{folder}/sample.py")] });
        fs::remove_dir_all(&root).unwrap();
    }
}

//! Neural processors (NPUs). Linux has no common NPU class yet, so this knows the ones it can read without root:
//! Qualcomm's Hexagon NPU, a "cdsp" remote processor driven through FastRPC (`/dev/fastrpc-cdsp*`).
//! Nothing unprivileged reports how busy it is, so the records carry state, heat and who has it open, never a load.

use std::ffi::CString;
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

use serde_json::{json, Value};

use crate::util::{get_f64, get_str, glob, read, sys};

/// The hottest reading of the sensors whose name starts with any of `prefixes`.
fn hottest(temperatures: &[Value], prefixes: &[&str]) -> Option<f64> {
    temperatures
        .iter()
        .filter(|sensor| {
            let lower = get_str(sensor, "name").to_lowercase();
            prefixes.iter().any(|prefix| lower.starts_with(prefix))
        })
        .filter_map(|sensor| get_f64(sensor, "value"))
        .reduce(f64::max)
}

/// Whether this user may open a device node: "ready", "no access", or "missing" when the driver made none.
fn access(node: &Path) -> &'static str {
    if !node.exists() {
        return "missing";
    }
    let Ok(path) = CString::new(node.as_os_str().as_bytes()) else { return "missing" };
    if unsafe { libc::access(path.as_ptr(), libc::R_OK | libc::W_OK) } == 0 { "ready" } else { "no access" }
}

/// Whether the FastRPC client library, which apps need to reach the NPU, is installed where programs find it.
fn runtime_installed() -> bool {
    ["/usr/lib", "/usr/lib64", "/usr/lib/aarch64-linux-gnu", "/usr/local/lib"]
        .iter()
        .any(|dir| fs::read_dir(dir).is_ok_and(|entries| {
            entries.flatten().any(|entry| entry.file_name().to_string_lossy().starts_with("libcdsprpc.so"))
        }))
}

/// This user's processes that have one of `nodes` open: [{"pid", "name", "service"}]. Other users' descriptors can't be read.
fn users_of(nodes: &[String]) -> Vec<Value> {
    let mut rows = Vec::new();
    let Ok(entries) = fs::read_dir("/proc") else { return rows };
    for entry in entries.flatten() {
        let pid = entry.file_name().to_string_lossy().into_owned();
        if !pid.bytes().all(|byte| byte.is_ascii_digit()) {
            continue;
        }
        let Ok(descriptors) = fs::read_dir(format!("/proc/{pid}/fd")) else { continue };
        let open = descriptors.flatten().any(|descriptor| {
            fs::read_link(descriptor.path()).is_ok_and(|target| nodes.iter().any(|node| target.as_os_str() == node.as_str()))
        });
        if open {
            let name = read(format!("/proc/{pid}/comm"));
            // FastRPC's own daemons (cdsprpcd, adsprpcd) keep the device open for every app; they aren't users.
            let service = name.ends_with("rpcd");
            rows.push(json!({"pid": pid.parse::<i64>().unwrap_or(0), "name": name, "service": service}));
        }
    }
    rows.sort_by_key(|row| row["pid"].as_i64());
    rows
}

/// One record per NPU, in remote-processor order. `apps` lists the processes using it (a scan of every process's
/// open files, so only the page that shows them asks); without it, `apps` is null.
pub fn npus(temperatures: &[Value], apps: bool) -> Vec<Value> {
    let root = sys();
    let mut found = Vec::new();
    for processor in glob(&root, "class/remoteproc/remoteproc*") {
        let id = read(processor.join("name"));
        // cdsp, cdsp1: Qualcomm's compute DSP, which Qualcomm calls the Hexagon NPU.
        if !(id == "cdsp" || (id.starts_with("cdsp") && id[4..].bytes().all(|byte| byte.is_ascii_digit()))) {
            continue;
        }
        let compatible = read(processor.join("device/of_node/compatible"));
        let firmware = read(processor.join("firmware"));
        let firmware = Path::new(&firmware).file_name().map(|name| name.to_string_lossy().into_owned())
            .filter(|name| !name.is_empty() && name != "unknown");
        let node = if id == "cdsp" { "/dev/fastrpc-cdsp".to_owned() } else { format!("/dev/fastrpc-{id}") };
        let dev = Path::new("/").join(node.trim_start_matches('/'));
        // Temperatures are per SoC, not per DSP: give them to the first one.
        let first = found.is_empty();
        let (vector, matrix) = if first {
            (hottest(temperatures, &["nsphvx"]), hottest(temperatures, &["nsphmx"]))
        } else {
            (None, None)
        };
        let hottest_unit = [vector, matrix].into_iter().flatten().reduce(f64::max);
        let soc = compatible.split('\0').next().and_then(|first| first.strip_prefix("qcom,"))
            .and_then(|rest| rest.split('-').next()).map(str::to_owned);
        found.push(json!({
            "id": id,
            "name": if id == "cdsp" { "Hexagon NPU".to_owned() } else { format!("Hexagon NPU {}", &id[4..]) },
            "vendor": "Qualcomm",
            "soc": soc,
            "state": read(processor.join("state")),
            "firmware": firmware,
            "temp": hottest_unit,
            "vectorTemp": vector,
            "matrixTemp": matrix,
            "device": node,
            "access": access(&dev),
            "runtime": runtime_installed(),
            "apps": if apps { json!(users_of(&[node.clone(), format!("{node}-secure")])) } else { Value::Null },
        }));
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::util::set_sys;

    #[test]
    fn hexagon() {
        let folder = std::env::temp_dir().join(format!("shrew-npu-{}", std::process::id()));
        for (number, name, state, firmware) in [("0", "adsp", "running", "qcom/x/qcadsp.mbn"),
                                                ("2", "cdsp", "running", "qcom/glymur/ASUSTeK/UX3607OA/qccdsp8480.mbn")] {
            let processor = folder.join(format!("class/remoteproc/remoteproc{number}"));
            fs::create_dir_all(processor.join("device/of_node")).unwrap();
            fs::write(processor.join("name"), format!("{name}\n")).unwrap();
            fs::write(processor.join("state"), format!("{state}\n")).unwrap();
            fs::write(processor.join("firmware"), format!("{firmware}\n")).unwrap();
            fs::write(processor.join("device/of_node/compatible"), b"qcom,glymur-cdsp-pas\0qcom,sm8550-cdsp-pas\0").unwrap();
        }
        set_sys(&folder);
        let temperatures = [json!({"name": "nsphvx-0-thermal", "value": 46.7}), json!({"name": "nsphvx-1-thermal", "value": 47.1}),
                            json!({"name": "nsphmx-0-thermal", "value": 45.9}), json!({"name": "gpuss-0-thermal", "value": 60.0})];
        let found = npus(&temperatures, false);
        assert_eq!(found.len(), 1, "only the compute DSP is an NPU");
        let npu = &found[0];
        assert_eq!(npu["id"], "cdsp");
        assert_eq!(npu["name"], "Hexagon NPU");
        assert_eq!(npu["soc"], "glymur");
        assert_eq!(npu["state"], "running");
        assert_eq!(npu["firmware"], "qccdsp8480.mbn");
        assert_eq!(npu["temp"], json!(47.1));
        assert_eq!(npu["vectorTemp"], json!(47.1));
        assert_eq!(npu["matrixTemp"], json!(45.9));
        assert_eq!(npu["apps"], Value::Null);
        // No sensors: unknown, not zero.
        assert_eq!(npus(&[], false)[0]["temp"], Value::Null);
        set_sys(&folder.join("missing"));
        assert!(npus(&temperatures, true).is_empty());
        fs::remove_dir_all(folder).unwrap();
    }
}

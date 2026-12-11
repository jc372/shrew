//! GPUs: sysfs and devfreq for every driver, the Intel xe memory query, and nvidia-smi.

use crate::util::*;
use serde_json::{json, Map, Value};
use std::fs;
use std::os::fd::AsRawFd;
use std::path::Path;

const FIELDS: [&str; 15] = ["busy", "memoryBusy", "clock", "maxClock", "memoryClock", "memory", "total", "temp", "hotspot",
                            "memoryTemp", "watts", "powerLimit", "fanRpm", "fanPercent", "linkWidth"];

pub fn pci_address(value: &str) -> String {
    regex!(r"^0*([0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7])$")
        .captures(&value.to_lowercase())
        .map(|found| found[1].to_owned())
        .unwrap_or_default()
}

pub fn gpu_record(name: &str, address: &str, driver: &str, readings: Vec<(&str, Value)>) -> Value {
    let mut record = Map::new();
    record.insert("name".into(), json!(name));
    record.insert("id".into(), json!(address));
    record.insert("address".into(), json!(pci_address(address)));
    record.insert("driver".into(), json!(driver));
    for field in FIELDS {
        record.insert(field.into(), Value::Null);
    }
    for (key, value) in readings {
        record.insert(key.into(), value);
    }
    Value::Object(record)
}

fn clock_state(path: &Path) -> Option<f64> {
    regex!(r"(?mi)^\d+:\s*(\d+)\s*Mhz\s*\*").captures(&read(path)).and_then(|found| found[1].parse().ok())
}

/// Milliseconds spent at each clock since boot, from devfreq's trans_stat: [[MHz, ms], ...].
pub(crate) fn clock_residency(devfreq: &Path) -> Vec<(f64, i64)> {
    let mut rows: Vec<(f64, i64)> = read(devfreq.join("trans_stat"))
        .lines()
        .filter_map(|line| regex!(r"^\*?\s*(\d+):.*?(\d+)\s*$").captures(line))
        .filter_map(|found| Some((found[1].parse::<f64>().ok()? / 1e6, found[2].parse().ok()?)))
        .collect();
    rows.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    rows
}

/// Device-local memory (used, total) in bytes from the Intel xe driver's memory-region query. xe has no VRAM files in
/// sysfs; the DRM_XE_DEVICE_QUERY ioctl on the render node is open to any user who can open it.
fn xe_vram(device: &Path) -> Option<(u64, u64)> {
    #[repr(C)]
    struct Query {
        extensions: u64,
        query: u32,
        size: u32,
        data: u64,
        reserved: [u64; 2],
    }
    // DRM_IOWR(DRM_COMMAND_BASE + DRM_XE_DEVICE_QUERY, struct drm_xe_device_query), 40 bytes.
    const REQUEST: u64 = 0xC000_0000 | (40 << 16) | ((b'd' as u64) << 8) | 0x40;
    const MEMORY_REGIONS: u32 = 1;
    const REGION_SIZE: usize = 88;
    const VRAM: u16 = 1;
    let node = glob(device, "drm/renderD*").into_iter().next()?;
    let file = fs::OpenOptions::new().read(true).write(true).open(Path::new("/dev/dri").join(node.file_name()?)).ok()?;
    let mut query = Query { extensions: 0, query: MEMORY_REGIONS, size: 0, data: 0, reserved: [0; 2] };
    if unsafe { libc::ioctl(file.as_raw_fd(), REQUEST as _, &mut query) } != 0 {
        return None;
    }
    let size = query.size as usize;
    if size < 8 {
        return None;
    }
    let mut buffer = vec![0u64; size.div_ceil(8)];
    query.data = buffer.as_mut_ptr() as u64;
    if unsafe { libc::ioctl(file.as_raw_fd(), REQUEST as _, &mut query) } != 0 {
        return None;
    }
    let bytes = unsafe { std::slice::from_raw_parts(buffer.as_ptr().cast::<u8>(), size) };
    let at = |offset: usize, width: usize| bytes[offset..offset + width].iter().rev().fold(0u64, |sum, byte| sum << 8 | u64::from(*byte));
    let count = at(0, 4) as usize;
    let (mut used, mut total) = (0, 0);
    for index in 0..count.min((size - 8) / REGION_SIZE) {
        let start = 8 + REGION_SIZE * index;
        if at(start, 2) as u16 == VRAM {
            total += at(start + 8, 8);
            used += at(start + 16, 8);
        }
    }
    (total > 0).then_some((used, total))
}

fn optional(value: Option<f64>) -> Value {
    value.map_or(Value::Null, |value| json!(value))
}

fn text_or<'a>(text: &'a str, fallback: &'a str) -> &'a str {
    if text.is_empty() { fallback } else { text }
}

fn linux_gpu(node: Option<&Path>, device: &Path, adreno_temperatures: &[f64]) -> Option<Value> {
    let address = name(device);
    let driver = if device.join("driver").exists() { name(&resolve(&device.join("driver"))) } else { String::new() };
    if driver == "msm_dpu" {
        return None;
    }
    let devfreq = glob(device, "devfreq/*").into_iter().next();
    let mut clock = devfreq.as_ref().and_then(|path| numeric(path.join("cur_freq"), 1e6));
    let mut max_clock = devfreq.as_ref().and_then(|path| numeric(path.join("max_freq"), 1e6));
    let steps = devfreq.as_ref().map_or(0, |path| read(path.join("available_frequencies")).split_whitespace().count());
    let residency = devfreq.as_ref().map(|path| clock_residency(path)).unwrap_or_default();
    let mut busy = numeric(device.join("gpu_busy_percent"), 1.0);
    if let (None, Some(path)) = (busy, &devfreq) {
        busy = regex!(r"^(\d+)%?$").captures(&read(path.join("gpu_load"))).and_then(|found| found[1].parse().ok());
    }

    let gt_paths = glob(device, "tile*/gt*/freq0");
    let gt_clock = largest(gt_paths.iter().filter_map(|gt| numeric(gt.join("act_freq"), 1.0)));
    let gt_max = largest(gt_paths.iter().filter_map(|gt| numeric(gt.join("max_freq"), 1.0)));
    if let Some(node) = node {
        clock = clock.or_else(|| numeric(node.join("gt_act_freq_mhz"), 1.0)).or_else(|| numeric(node.join("gt_cur_freq_mhz"), 1.0));
        max_clock = max_clock.or_else(|| numeric(node.join("gt_max_freq_mhz"), 1.0));
    }

    let vendor_id = read(device.join("vendor"));
    let mut vendor = match vendor_id.as_str() {
        "0x10de" => "NVIDIA",
        "0x1002" => "AMD",
        "0x8086" => "Intel",
        _ => "",
    };
    let mut model = text_or(&read(device.join("product_name")), &read(device.join("label"))).to_owned();
    let chips = glob(device, "hwmon/hwmon*");
    let telemetry = |file: &str, divisor: f64| chips.iter().find_map(|chip| numeric(chip.join(file), divisor));

    let mut temps = std::collections::HashMap::new();
    for chip in &chips {
        for sensor in glob(chip, "temp*_input") {
            let file = name(&sensor);
            let channel = file.trim_end_matches("_input");
            let label = read(chip.join(format!("{channel}_label"))).to_lowercase();
            if let Some(value) = numeric(&sensor, 1000.0) {
                temps.insert(text_or(&label, channel).to_owned(), value);
            }
        }
    }

    if driver == "adreno" || address.ends_with(".gpu") {
        model = read(device.join("of_node/compatible"))
            .split('\0')
            .find(|item| item.starts_with("qcom,adreno"))
            .map(|item| item.trim_start_matches("qcom,").to_owned())
            .unwrap_or_default();
        vendor = "Qualcomm";
    }

    let mut vram_used = optional(numeric(device.join("mem_info_vram_used"), 1.0));
    let mut vram_total = optional(numeric(device.join("mem_info_vram_total"), 1.0));
    if driver == "xe" && vram_total.is_null() {
        if let Some((used, total)) = xe_vram(device) {
            (vram_used, vram_total) = (json!(used), json!(total));
        }
    }

    let identity = if pci_address(&address).is_empty() {
        String::new()
    } else {
        format!("{}:{}", vendor_id.trim_start_matches("0x"), read(device.join("device")).trim_start_matches("0x"))
    };
    let fallback = if vendor.is_empty() { text_or(&driver, &address).to_owned() } else { format!("{vendor} GPU") };
    let temperature = temps.get("edge").or(temps.get("gpu")).or(temps.get("temp1")).copied()
        .or(if vendor == "Qualcomm" { largest(adreno_temperatures.iter().copied()) } else { None });
    Some(gpu_record(text_or(&model, &fallback), &address, &driver, vec![
        ("busy", optional(busy)),
        ("memoryBusy", optional(numeric(device.join("mem_busy_percent"), 1.0))),
        ("clock", optional(clock.or(gt_clock).or_else(|| telemetry("freq1_input", 1e6)).or_else(|| clock_state(&device.join("pp_dpm_sclk"))))),
        ("maxClock", optional(max_clock.or(gt_max))),
        ("memoryClock", optional(telemetry("freq2_input", 1e6).or_else(|| clock_state(&device.join("pp_dpm_mclk"))))),
        ("memory", vram_used),
        ("total", vram_total),
        ("temp", optional(temperature)),
        ("hotspot", optional(temps.get("junction").copied())),
        ("memoryTemp", optional(temps.get("mem").copied())),
        ("watts", optional(telemetry("power1_average", 1e6).or_else(|| telemetry("power1_input", 1e6)))),
        ("powerLimit", optional(telemetry("power1_cap", 1e6))),
        ("fanRpm", optional(telemetry("fan1_input", 1.0))),
        ("linkSpeed", json!(read(device.join("current_link_speed")))),
        ("linkWidth", optional(numeric(device.join("current_link_width"), 1.0))),
        ("pciId", json!(identity)),
        ("governor", json!(devfreq.as_ref().map(|path| read(path.join("governor"))).unwrap_or_default())),
        ("clockSteps", if steps > 0 { json!(steps) } else { Value::Null }),
        ("residency", json!(residency.iter().map(|(mhz, ms)| json!([mhz, ms])).collect::<Vec<_>>())),
    ]))
}

pub fn graphics_devices(temperatures: &[Value], include_nvidia: bool) -> Vec<Value> {
    let root = sys();
    let mut devices = Map::new();
    let adreno: Vec<f64> = temperatures
        .iter()
        .filter(|sensor| {
            let lower = get_str(sensor, "name").to_lowercase();
            ["gpu-", "gpuss-", "adreno-"].iter().any(|prefix| lower.starts_with(prefix))
        })
        .filter_map(|sensor| get_f64(sensor, "value"))
        .collect();
    let mut add = |device: &Path, node: Option<&Path>| {
        if !device.exists() {
            return;
        }
        let device = resolve(device);
        let key = name(&device);
        if !devices.contains_key(&key) {
            if let Some(gpu) = linux_gpu(node, &device, &adreno) {
                devices.insert(key, gpu);
            }
        }
    };
    for node in glob(&root, "class/drm/*") {
        if regex!(r"^(?:card|renderD)\d+$").is_match(&name(&node)) {
            add(&node.join("device"), Some(&node));
        }
    }
    let mut pci = glob(&root, "subsystem/pci/devices/*");
    if pci.is_empty() {
        pci = glob(&root, "bus/pci/devices/*");
    }
    for node in pci {
        if read(node.join("class")).starts_with("0x03") {
            add(&node, None);
        }
    }
    for devfreq in glob(&root, "class/devfreq/*.gpu") {
        add(&devfreq.join("device"), None);
    }
    if include_nvidia {
        for gpu in nvidia_gpus() {
            let address = text_or(get_str(&gpu, "address"), get_str(&gpu, "id")).to_owned();
            let mut merged = gpu.as_object().cloned().unwrap_or_default();
            if let Some(Value::Object(known)) = devices.get(&address) {
                merged.extend(known.clone());
            }
            for (key, value) in gpu.as_object().into_iter().flatten() {
                if !value.is_null() {
                    merged.insert(key.clone(), value.clone());
                }
            }
            devices.insert(address, Value::Object(merged));
        }
    }
    devices.into_iter().map(|(_, gpu)| gpu).collect()
}

const NVIDIA_BASE: [(&str, &str); 8] = [("name", "name"), ("address", "pci.bus_id"), ("busy", "utilization.gpu"),
    ("clock", "clocks.gr"), ("memory", "memory.used"), ("total", "memory.total"), ("temp", "temperature.gpu"), ("watts", "power.draw")];
const NVIDIA_EXTRAS: [(&str, &str); 9] = [("driverVersion", "driver_version"), ("memoryBusy", "utilization.memory"),
    ("maxClock", "clocks.max.graphics"), ("memoryClock", "clocks.mem"), ("fanPercent", "fan.speed"), ("powerLimit", "power.limit"),
    ("performance", "pstate"), ("linkGeneration", "pcie.link.gen.current"), ("linkWidth", "pcie.link.width.current")];
const NVIDIA_HEAT: [(&str, &str); 2] = [("heatSlowdown", "clocks_throttle_reasons.sw_thermal_slowdown"),
    ("heatSlowdownHard", "clocks_throttle_reasons.hw_thermal_slowdown")];

pub fn nvidia_gpus() -> Vec<Value> {
    if which("nvidia-smi").is_none() {
        return Vec::new();
    }
    let full: Vec<_> = NVIDIA_BASE.iter().chain(&NVIDIA_EXTRAS).chain(&NVIDIA_HEAT).copied().collect();
    let without_heat: Vec<_> = NVIDIA_BASE.iter().chain(&NVIDIA_EXTRAS).copied().collect();
    // Older drivers refuse fields they don't know, so ask for less until they answer.
    for fields in [full, without_heat, NVIDIA_BASE.to_vec()] {
        let query = format!("--query-gpu={}", fields.iter().map(|field| field.1).collect::<Vec<_>>().join(","));
        match run("nvidia-smi", &[&query, "--format=csv,noheader,nounits"], 1.5) {
            None => return Vec::new(),
            Some((false, _)) => continue,
            Some((true, output)) => return nvidia_rows(&output, &fields),
        }
    }
    Vec::new()
}

fn nvidia_rows(output: &str, fields: &[(&str, &str)]) -> Vec<Value> {
    let mut rows = Vec::new();
    for line in output.lines() {
        let parts: Vec<&str> = line.split(',').map(str::trim).collect();
        if parts.len() != fields.len() {
            continue;
        }
        let address = Some(pci_address(parts[1])).filter(|text| !text.is_empty()).unwrap_or_else(|| format!("nvidia:{}", rows.len()));
        let mut values = Vec::new();
        for ((key, _), part) in fields.iter().zip(&parts).skip(2) {
            if NVIDIA_HEAT.iter().any(|field| field.0 == *key) {
                values.push((*key, json!(*part == "Active")));
            } else if *key == "driverVersion" || *key == "performance" {
                if !part.is_empty() && !part.starts_with('[') {
                    values.push((*key, json!(part)));
                }
            } else if let Some(value) = number(part) {
                values.push((*key, json!(if *key == "memory" || *key == "total" { value * 1_048_576.0 } else { value })));
            }
        }
        rows.push(gpu_record(parts[0], &address, "nvidia", values));
    }
    rows
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses() {
        assert_eq!(pci_address("00000000:01:00.0"), "0000:01:00.0");
        assert_eq!(pci_address("0000:0A:00.1"), "0000:0a:00.1");
        assert_eq!(pci_address("3d00000.gpu"), "");
    }

    #[test]
    fn nvidia_output() {
        let fields: Vec<_> = NVIDIA_BASE.iter().chain(&NVIDIA_EXTRAS).chain(&NVIDIA_HEAT).copied().collect();
        let rows = nvidia_rows("NVIDIA GeForce RTX 4070, 00000000:01:00.0, 37, 2475, 1024, 12282, 61, 98.5, 570.86, 12, \
                                3105, 10501, 30, 200.00, P2, 4, 16, Not Active, Active", &fields);
        assert_eq!(rows.len(), 1);
        let gpu = &rows[0];
        assert_eq!(gpu["name"], "NVIDIA GeForce RTX 4070");
        assert_eq!(gpu["address"], "0000:01:00.0");
        assert_eq!(gpu["memory"], json!(1024.0 * 1_048_576.0));
        assert_eq!(gpu["performance"], "P2");
        assert_eq!(gpu["heatSlowdown"], false);
        assert_eq!(gpu["heatSlowdownHard"], true);
        assert_eq!(gpu["hotspot"], Value::Null);
        let missing = nvidia_rows("GPU, bad, [N/A], 1, 1, 1, 1, 1", &NVIDIA_BASE);
        assert_eq!(missing[0]["id"], "nvidia:0");
        assert_eq!(missing[0]["busy"], Value::Null);
    }
}

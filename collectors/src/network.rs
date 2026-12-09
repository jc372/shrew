//! Apps using the network (from `ss`), and Wi-Fi links (from `iw`).

use crate::util::*;
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

/// {pid: {connection: bytes sent and received}} from `ss -tinpHO`, without traffic inside this computer.
pub fn app_sockets(text: &str) -> BTreeMap<i64, Map<String, Value>> {
    let mut apps: BTreeMap<i64, Map<String, Value>> = BTreeMap::new();
    for line in text.lines() {
        let cells: Vec<&str> = line.split_whitespace().collect();
        let owner = regex!(r"\bpid=(\d+)").captures(line).and_then(|found| found[1].parse::<i64>().ok());
        let Some(owner) = owner else { continue };
        if cells.len() < 5 || regex!(r"^(?:127\.|\[::1\]|\[::ffff:127\.)").is_match(cells[4]) {
            continue;
        }
        let total: i64 = regex!(r"\bbytes_(?:sent|received):(\d+)")
            .captures_iter(line)
            .filter_map(|found| found[1].parse::<i64>().ok())
            .sum();
        apps.entry(owner).or_default().insert(format!("{}>{}", cells[3], cells[4]), json!(total));
    }
    apps
}

pub fn sockets_now() -> BTreeMap<i64, Map<String, Value>> {
    app_sockets(&command_line("ss", &["-tinpHO"]))
}

/// Your apps with open connections, for the Network page. Null without `ss`.
pub fn network_apps() -> Value {
    if which("ss").is_none() {
        return Value::Null;
    }
    let apps: Vec<Value> = sockets_now()
        .into_iter()
        .map(|(pid, sockets)| json!({"pid": pid, "name": read(format!("/proc/{pid}/comm")), "sockets": sockets}))
        .collect();
    json!(apps)
}

/// Network name, signal, channel and link speeds from `iw dev NAME link`.
pub fn wifi_link(text: &str) -> Option<Value> {
    let find = |pattern: &regex::Regex| pattern.captures(text).and_then(|found| found[1].parse::<f64>().ok());
    let signal = find(regex!(r"(?m)^\s*signal: (-?\d+)"))?;
    let clock = find(regex!(r"(?m)^\s*freq: ([\d.]+)"));
    let (band, channel) = match clock {
        Some(clock) => {
            let (band, base) = if clock < 3000.0 { ("2.4", 2407.0) } else if clock < 5925.0 { ("5", 5000.0) } else { ("6", 5950.0) };
            let channel = if clock == 2484.0 { 14.0 } else { ((clock - base) / 5.0).round_ties_even() };
            (json!(band), json!(channel as i64))
        }
        None => (Value::Null, Value::Null),
    };
    // iw writes anything but plain ASCII as \xNN bytes.
    let ssid = regex!(r"(?m)^\s*SSID: (.*)$").captures(text).map(|found| {
        let raw = found[1].as_bytes();
        let mut bytes = Vec::with_capacity(raw.len());
        let mut index = 0;
        while index < raw.len() {
            let hex = raw.get(index + 2..index + 4).and_then(|pair| std::str::from_utf8(pair).ok());
            match (raw.get(index..index + 2), hex.and_then(|pair| u8::from_str_radix(pair, 16).ok())) {
                (Some(br"\x"), Some(byte)) if hex.is_some_and(|pair| pair.bytes().all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))) => {
                    bytes.push(byte);
                    index += 4;
                }
                _ => {
                    bytes.push(raw[index]);
                    index += 1;
                }
            }
        }
        String::from_utf8_lossy(&bytes).into_owned()
    });
    Some(json!({
        "ssid": ssid.unwrap_or_default(), "signal": signal, "band": band, "channel": channel,
        "width": find(regex!(r"(?m)^\s*tx bitrate:.* (\d+)MHz")),
        "receive": find(regex!(r"(?m)^\s*rx bitrate: ([\d.]+)")), "send": find(regex!(r"(?m)^\s*tx bitrate: ([\d.]+)")),
    }))
}

/// An interface's IPv4 address, or "".
pub fn ipv4(interface: &str) -> String {
    const SIOCGIFADDR: libc::c_ulong = 0x8915;
    unsafe {
        let probe = libc::socket(libc::AF_INET, libc::SOCK_DGRAM | libc::SOCK_CLOEXEC, 0);
        if probe < 0 {
            return String::new();
        }
        let mut request = [0u8; 256];
        let name = interface.as_bytes();
        request[..name.len().min(15)].copy_from_slice(&name[..name.len().min(15)]);
        let result = libc::ioctl(probe, SIOCGIFADDR as _, request.as_mut_ptr());
        libc::close(probe);
        if result != 0 {
            return String::new();
        }
        format!("{}.{}.{}.{}", request[20], request[21], request[22], request[23])
    }
}

pub fn wifi_links() -> Vec<Value> {
    let mut links = Vec::new();
    for device in glob(&sys(), "class/net/*/phy80211") {
        let interface = device.parent().map(name).unwrap_or_default();
        if let Some(Value::Object(link)) = wifi_link(&command_line("iw", &["dev", &interface, "link"])) {
            let mut row = Map::new();
            row.insert("name".into(), json!(interface));
            row.insert("address".into(), json!(ipv4(&interface)));
            row.extend(link);
            links.push(Value::Object(row));
        }
    }
    links
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sockets() {
        let apps = app_sockets(concat!(
            "ESTAB 0 0 192.0.2.2:50000 192.0.2.1:443 users:((\"app\",pid=42,fd=3)) bbr bytes_sent:100 bytes_acked:101 bytes_received:900 segs_out:4\n",
            "ESTAB 0 0 192.0.2.2:50001 192.0.2.1:443 users:((\"app\",pid=42,fd=4)) bbr bytes_received:5\n",
            "ESTAB 0 0 127.0.0.1:50002 127.0.0.1:5432 users:((\"app\",pid=42,fd=5)) bbr bytes_sent:7\n",
            "ESTAB 0 0 192.0.2.2:50003 192.0.2.1:443 bbr bytes_sent:7\n"));
        assert_eq!(json!(apps), json!({"42": {"192.0.2.2:50000>192.0.2.1:443": 1000, "192.0.2.2:50001>192.0.2.1:443": 5}}));
    }

    #[test]
    fn wifi() {
        let link = wifi_link("\tSSID: Caf\\xc3\\xa9 signal: -1\n\tfreq: 5580.0\n\tsignal: -46 dBm\n\trx bitrate: 720.6 MBit/s 80MHz\n\ttx bitrate: 1080.6 MBit/s 80MHz HE-MCS 10");
        assert_eq!(link, Some(json!({"ssid": "Café signal: -1", "signal": -46.0, "band": "5", "channel": 116, "width": 80.0,
                                     "receive": 720.6, "send": 1080.6})));
        assert_eq!(wifi_link("Not connected."), None);
        assert_eq!(wifi_link("\tfreq: 2484\n\tsignal: -60 dBm").unwrap()["channel"], json!(14));
    }
}

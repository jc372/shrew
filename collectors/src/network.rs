//! Apps using the network (from `ss`), Wi-Fi links (from `iw`), and each adapter's details: addresses, routers,
//! DNS, kind and errors, in the same fields as the Windows collectors.

use crate::util::*;
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;
use std::ffi::CStr;
use std::net::{Ipv4Addr, Ipv6Addr};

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

/// Each interface's IPv4 and IPv6 addresses with their prefix length ("192.0.2.2/24"), from getifaddrs.
pub fn interface_addresses() -> BTreeMap<String, (Vec<String>, Vec<String>)> {
    let mut found: BTreeMap<String, (Vec<String>, Vec<String>)> = BTreeMap::new();
    unsafe {
        let mut list: *mut libc::ifaddrs = std::ptr::null_mut();
        if libc::getifaddrs(&mut list) != 0 {
            return found;
        }
        let mut entry = list;
        while !entry.is_null() {
            let item = &*entry;
            entry = item.ifa_next;
            if item.ifa_addr.is_null() || item.ifa_name.is_null() {
                continue;
            }
            let name = CStr::from_ptr(item.ifa_name).to_string_lossy().into_owned();
            match (*item.ifa_addr).sa_family as libc::c_int {
                libc::AF_INET => {
                    let address = Ipv4Addr::from(u32::from_be((*(item.ifa_addr as *const libc::sockaddr_in)).sin_addr.s_addr));
                    let prefix = if item.ifa_netmask.is_null() { 32 } else {
                        u32::from_be((*(item.ifa_netmask as *const libc::sockaddr_in)).sin_addr.s_addr).count_ones()
                    };
                    found.entry(name).or_default().0.push(format!("{address}/{prefix}"));
                }
                libc::AF_INET6 => {
                    let address = Ipv6Addr::from((*(item.ifa_addr as *const libc::sockaddr_in6)).sin6_addr.s6_addr);
                    let prefix: u32 = if item.ifa_netmask.is_null() { 128 } else {
                        (*(item.ifa_netmask as *const libc::sockaddr_in6)).sin6_addr.s6_addr.iter().map(|byte| byte.count_ones()).sum()
                    };
                    found.entry(name).or_default().1.push(format!("{address}/{prefix}"));
                }
                _ => {}
            }
        }
        libc::freeifaddrs(list);
    }
    found
}

/// Routers by interface, from `/proc/net/route` and `/proc/net/ipv6_route`: IPv4 first, each once.
pub fn routers(ipv4: &str, ipv6: &str) -> BTreeMap<String, Vec<String>> {
    let mut found: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut add = |interface: &str, router: String| {
        let list = found.entry(interface.to_owned()).or_default();
        if !list.contains(&router) {
            list.push(router);
        }
    };
    // Iface Destination Gateway Flags ...: the gateway in hex, in memory order. 2 is RTF_GATEWAY.
    for line in ipv4.lines().skip(1) {
        let cells: Vec<&str> = line.split_whitespace().collect();
        let (Some(gateway), Some(flags)) = (cells.get(2).and_then(|hex| u32::from_str_radix(hex, 16).ok()),
                                             cells.get(3).and_then(|hex| u32::from_str_radix(hex, 16).ok())) else { continue };
        if gateway != 0 && flags & 2 != 0 {
            add(cells[0], Ipv4Addr::from(gateway.to_le_bytes()).to_string());
        }
    }
    // Destination, length, source, length, next hop, metric, refs, use, flags, device.
    for line in ipv6.lines() {
        let cells: Vec<&str> = line.split_whitespace().collect();
        if cells.len() < 10 || u32::from_str_radix(cells[8], 16).map_or(true, |flags| flags & 2 == 0) {
            continue;
        }
        let Ok(hop) = u128::from_str_radix(cells[4], 16) else { continue };
        if hop != 0 {
            add(cells[9], Ipv6Addr::from(hop).to_string());
        }
    }
    found
}

/// DNS servers and search domains from resolv.conf text. A local stub (systemd-resolved's 127.0.0.53) isn't a server
/// anyone set, so it's left out.
pub fn resolv_conf(text: &str) -> (Vec<String>, Vec<String>) {
    let (mut servers, mut domains) = (Vec::new(), Vec::new());
    for line in text.lines() {
        let mut cells = line.split_whitespace();
        match cells.next() {
            Some("nameserver") => {
                if let Some(server) = cells.next().filter(|server| !server.starts_with("127.0.0.5")) {
                    servers.push(server.to_owned());
                }
            }
            Some("search") | Some("domain") => domains = cells.map(str::to_owned).collect(),
            _ => {}
        }
    }
    (servers, domains)
}

/// One link's DNS servers and domains from systemd-resolved's state file (`SERVERS=`, `DOMAINS=`).
pub fn resolved_link(text: &str) -> Option<(Vec<String>, Vec<String>)> {
    let field = |key: &str| text.lines().find_map(|line| line.strip_prefix(key)).map(|value| {
        value.split_whitespace().map(|cell| cell.split(['#', '%']).next().unwrap_or(cell).to_owned()).collect::<Vec<_>>()
    });
    let servers = field("SERVERS=");
    let domains = field("DOMAINS=");
    (servers.is_some() || domains.is_some()).then(|| (servers.unwrap_or_default(), domains.unwrap_or_default()))
}

/// A udev property of the device, such as its model from the hardware database.
fn udev_property(index: &str, key: &str) -> String {
    let text = read(format!("/run/udev/data/n{index}"));
    text.lines().find_map(|line| line.strip_prefix("E:").and_then(|line| line.strip_prefix(key)).and_then(|line| line.strip_prefix('=')))
        .unwrap_or_default().to_owned()
}

/// `networkInfo` for the interfaces named: state and speed, plus the details the Windows collectors give: kind,
/// description, MAC, MTU, IPv4 and IPv6 with prefix, routers, DNS servers and suffix, link speeds, errors and drops.
pub fn adapter_details<'a>(interfaces: impl IntoIterator<Item = &'a String>) -> Map<String, Value> {
    let root = sys();
    let addresses = interface_addresses();
    let routes = routers(&read("/proc/net/route"), &read("/proc/net/ipv6_route"));
    let mut global = resolv_conf(&read("/etc/resolv.conf"));
    if global.0.is_empty() {
        global = resolv_conf(&read("/run/systemd/resolve/resolv.conf"));
    }
    let mut info = Map::new();
    for interface in interfaces {
        let device = root.join("class/net").join(interface);
        let index = read(device.join("ifindex"));
        let state = read(device.join("operstate"));
        let speed = numeric(device.join("speed"), 1.0).filter(|speed| *speed > 0.0 && state == "up");
        let devtype = regex!(r"(?m)^DEVTYPE=(.*)$").captures(&read(device.join("uevent"))).map(|found| found[1].to_owned()).unwrap_or_default();
        let kind = match (devtype.as_str(), read(device.join("type")).as_str()) {
            ("wlan", _) => json!("Wi-Fi"),
            ("wwan", _) => json!("Mobile broadband"),
            ("wireguard", _) | (_, "65534" | "768" | "769" | "776" | "778" | "823") => json!("Tunnel"),
            (_, "772") => json!("Loopback"),
            ("", "1") if device.join("device").exists() => json!("Ethernet"),
            _ => Value::Null,
        };
        let mut description = udev_property(&index, "ID_MODEL_FROM_DATABASE");
        if description.is_empty() {
            description = std::fs::read_link(device.join("device/driver")).map(|driver| name(&driver)).unwrap_or_default();
        }
        let mac = read(device.join("address"));
        let (ipv4, ipv6) = addresses.get(interface).cloned().unwrap_or_default();
        let routers = routes.get(interface).cloned().unwrap_or_default();
        // systemd-resolved knows each link's own servers; otherwise resolv.conf's go with the links that have a router.
        let (dns, domains) = resolved_link(&read(format!("/run/systemd/resolve/netif/{index}")))
            .unwrap_or_else(|| if routers.is_empty() { Default::default() } else { global.clone() });
        let statistic = |name: &str| numeric(device.join("statistics").join(name), 1.0).map(|value| value as i64);
        let pair = |first: &str, second: &str| match (statistic(first), statistic(second)) {
            (Some(first), Some(second)) => json!([first, second]),
            _ => Value::Null,
        };
        info.insert(interface.clone(), json!({
            "state": state,
            "speed": numeric(device.join("speed"), 1.0),
            "receiveSpeed": speed, "sendSpeed": speed,
            "errors": pair("rx_errors", "tx_errors"), "dropped": pair("rx_dropped", "tx_dropped"),
            "kind": kind,
            "description": if description.is_empty() { Value::Null } else { json!(description) },
            "mac": if mac.is_empty() || mac.bytes().all(|byte| byte == b'0' || byte == b':') { Value::Null } else { json!(mac) },
            "mtu": numeric(device.join("mtu"), 1.0).map(|mtu| mtu as i64),
            "ipv4": ipv4, "ipv6": ipv6, "routers": routers, "dns": dns,
            "dnsSuffix": if domains.is_empty() { Value::Null } else { json!(domains.join(" ")) },
        }));
    }
    info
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

    #[test]
    fn router_tables() {
        let ipv4 = "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\n\
                    wlan0\t00000000\t010200C0\t0003\t0\t0\t600\t00000000\n\
                    wlan0\t000200C0\t00000000\t0001\t0\t0\t600\t00FFFFFF\n\
                    eth0\t00000000\t016433C6\t0003\t0\t0\t100\t00000000\n";
        let ipv6 = "00000000000000000000000000000000 00 00000000000000000000000000000000 00 fe800000000000000000000000000001 00000400 00000001 00000000 00450003 wlan0\n\
                    fe800000000000000000000000000000 40 00000000000000000000000000000000 00 00000000000000000000000000000000 00000100 00000001 00000000 00000001 wlan0\n";
        let found = routers(ipv4, ipv6);
        assert_eq!(found["wlan0"], vec!["192.0.2.1".to_owned(), "fe80::1".to_owned()]);
        assert_eq!(found["eth0"], vec!["198.51.100.1".to_owned()]);
    }

    #[test]
    fn dns() {
        assert_eq!(resolv_conf("# by NetworkManager\nsearch lan home\nnameserver 192.0.2.1\nnameserver 127.0.0.53\nnameserver 2001:db8::1\n"),
                   (vec!["192.0.2.1".to_owned(), "2001:db8::1".to_owned()], vec!["lan".to_owned(), "home".to_owned()]));
        assert_eq!(resolved_link("# This is private data.\nADMIN_STATE=yes\nSERVERS=192.0.2.1 1.1.1.1#cloudflare-dns.com\nDOMAINS=lan\n"),
                   Some((vec!["192.0.2.1".to_owned(), "1.1.1.1".to_owned()], vec!["lan".to_owned()])));
        assert_eq!(resolved_link("ADMIN_STATE=yes\n"), None);
    }

    #[test]
    fn loopback_addresses() {
        let found = interface_addresses();
        if let Some((ipv4, _)) = found.get("lo") {
            assert!(ipv4.contains(&"127.0.0.1/8".to_owned()));
        }
    }
}

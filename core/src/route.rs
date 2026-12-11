//! The default gateway, for pinging "My router". Without `/proc/net/route` the window reads the routing table itself (platform.cpp).

/// The default IPv4 gateway from the text of Linux's /proc/net/route, or None.
pub fn router_from_table(table: &str) -> Option<String> {
    for line in table.lines().skip(1) {
        let cells: Vec<&str> = line.split_whitespace().collect();
        if cells.len() < 3 || cells[1] != "00000000" || cells[2] == "00000000" {
            continue;
        }
        let Ok(address) = u32::from_str_radix(cells[2], 16) else { continue };
        let [a, b, c, d] = address.to_le_bytes(); // little-endian in the table
        return Some(format!("{a}.{b}.{c}.{d}"));
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_route_only() {
        let table = "Iface\tDestination\tGateway\tFlags\n\
                     wlan0\t0000A8C0\t00000000\t0001\n\
                     wlan0\t00000000\t010200C0\t0003\n";
        assert_eq!(router_from_table(table).as_deref(), Some("192.0.2.1"));
        assert_eq!(router_from_table("Iface\tDestination\tGateway\n"), None);
    }
}

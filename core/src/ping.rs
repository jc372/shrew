//! Lines of `ping` output.

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PingReply {
    pub number: i32,
    pub ms: Option<f64>, // None for a lost packet
}

fn digits_after<'a>(line: &'a str, key: &str, allowed: impl Fn(char) -> bool) -> Option<(&'a str, &'a str)> {
    let mut rest = line;
    while let Some(found) = rest.find(key) {
        let after = &rest[found + key.len()..];
        let end = after.find(|c: char| !allowed(c)).unwrap_or(after.len());
        if end > 0 {
            return Some((&after[..end], &after[end..]));
        }
        rest = after;
    }
    None
}

/// A reply, a lost packet, or nothing (other output).
pub fn ping_reply(line: &str) -> Option<PingReply> {
    let (sequence, _) = digits_after(line, "icmp_seq=", |c| c.is_ascii_digit())?;
    let number = sequence.parse().unwrap_or(0);
    let mut rest = line;
    while let Some((time, after)) = digits_after(rest, "time=", |c| c.is_ascii_digit() || c == '.') {
        if after.starts_with(" ms") {
            return Some(PingReply { number, ms: Some(time.parse().unwrap_or(0.0)) });
        }
        rest = after;
    }
    if ["no answer yet", "Unreachable", "exceeded", "prohibited"].iter().any(|word| line.contains(word)) {
        return Some(PingReply { number, ms: None });
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replies_and_losses() {
        assert_eq!(ping_reply("64 bytes from 1.1.1.1: icmp_seq=7 ttl=57 time=12.5 ms"), Some(PingReply { number: 7, ms: Some(12.5) }));
        assert_eq!(ping_reply("no answer yet for icmp_seq=8"), Some(PingReply { number: 8, ms: None }));
        assert_eq!(ping_reply("From 192.0.2.2 icmp_seq=9 Destination Host Unreachable"), Some(PingReply { number: 9, ms: None }));
        assert_eq!(ping_reply("PING 1.1.1.1 (1.1.1.1) 56(84) bytes of data."), None);
        assert_eq!(ping_reply("64 bytes: icmp_seq=3 ttl=57"), None);
    }
}

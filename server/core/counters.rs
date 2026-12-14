//! Linux /proc counters. Node handles filesystem access and non-Linux hosts.
use crate::INPUT;

fn network(text: &str) -> [f64; 3] {
    let (mut rx, mut tx) = (0.0, 0.0);
    for line in text.lines().skip(2) {
        let Some((name, fields)) = line.split_once(':') else {
            continue;
        };
        if name.trim() == "lo" {
            continue;
        }
        let mut f = fields.split_ascii_whitespace();
        let number = |s: Option<&str>| {
            s.and_then(|v| v.parse::<f64>().ok())
                .filter(|v| !v.is_nan())
                .unwrap_or_default()
        };
        rx += number(f.next());
        tx += number(f.nth(7));
    }
    [rx, tx, 0.0]
}

fn cpu(text: &str) -> Option<[f64; 3]> {
    let line = text.lines().find_map(|s| s.strip_prefix("cpu "))?;
    let mut fields = [0.0; 8];
    for (field, word) in fields.iter_mut().zip(line.split_ascii_whitespace()) {
        *field = word.parse().ok()?;
    }
    let [user, nice, system, _, _, irq, softirq, steal] = fields;
    Some([
        user + system + irq + softirq + steal,
        nice,
        fields.iter().sum(),
    ])
}

thread_local! {
    static RESULT: std::cell::Cell<[f64;3]> = const { std::cell::Cell::new([0.0;3]) };
}

#[no_mangle]
pub extern "C" fn counters(network_stats: bool) -> *const f64 {
    INPUT.with_borrow(|bytes| {
        let text = String::from_utf8_lossy(bytes);
        let values = if network_stats {
            network(&text)
        } else if let Some(v) = cpu(&text) {
            v
        } else {
            return std::ptr::null();
        };
        RESULT.with(|r| {
            r.set(values);
            r.as_ptr().cast()
        })
    })
}

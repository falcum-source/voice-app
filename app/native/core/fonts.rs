//! One UTF-16 batch per installed-font search. Dart lowercases names so
//! Unicode case handling and the final alphabetical tie-break stay identical.
fn separator(c: u16) -> bool {
    matches!(c, 9..=13 | 32 | 45 | 95 | 160 | 0x1680 | 0x2000..=0x200a | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000 | 0xfeff)
}

// Test only the edit-distance band that can still qualify. Three rows
// preserve adjacent transpositions without allocating for each name.
fn near(query: &[u16], name: &[u16], limit: usize) -> bool {
    if limit == 0 || name.len() + limit < query.len() {
        return false;
    }
    let width = name.len().min(query.len() + limit);
    let mut rows = [[10u16; 131]; 3];
    for j in 0..=limit {
        rows[0][j] = j as u16;
    }
    for i in 1..=query.len() {
        let cur = i % 3;
        let prev = (i + 2) % 3;
        let start = i.saturating_sub(limit).max(1);
        let end = width.min(i + limit);
        rows[cur][start - 1] = if start == 1 { i as u16 } else { 10 };
        if end < width {
            rows[cur][end + 1] = 10;
        }
        let mut least = 10;
        for j in start..=end {
            let mut cost = (rows[prev][j - 1] + u16::from(query[i - 1] != name[j - 1]))
                .min(rows[prev][j] + 1)
                .min(rows[cur][j - 1] + 1);
            if i >= 2 && j >= 2 && query[i - 1] == name[j - 2] && query[i - 2] == name[j - 1] {
                cost = cost.min(rows[(i + 1) % 3][j - 2] + 1);
            }
            rows[cur][j] = cost;
            least = least.min(cost);
        }
        if least > limit as u16 {
            return false;
        }
    }
    true
}

pub fn ranks(bytes: &[u8]) -> Option<Vec<u32>> {
    if bytes.len() % 2 != 0 || bytes.len() > 2 << 20 {
        return None;
    }
    let words: Vec<_> = bytes
        .chunks_exact(2)
        .map(|p| u16::from_le_bytes([p[0], p[1]]))
        .collect();
    let mut items = words.split(|&v| v == 0);
    let wanted = items.next()?;
    let key: Vec<_> = wanted.iter().copied().filter(|&v| !separator(v)).collect();
    if key.is_empty() || wanted.len() > 128 {
        return None;
    }
    let slips = match key.len() {
        0..=3 => 0,
        4..=7 => 1,
        _ => 2,
    };
    let mut plain = Vec::new();
    let mut result = Vec::new();
    for name in items {
        plain.clear();
        plain.extend(name.iter().copied().filter(|&v| !separator(v)));
        let rank = if name == wanted || plain == key {
            0
        } else if name.starts_with(wanted) || plain.starts_with(&key) {
            1
        } else if name
            .windows(wanted.len() + 1)
            .any(|s| s[0] == 32 && &s[1..] == wanted)
            || name.split(|&v| separator(v)).any(|w| w.starts_with(wanted))
        {
            2
        } else if name.windows(wanted.len()).any(|s| s == wanted)
            || plain.windows(key.len()).any(|s| s == key)
        {
            3
        } else if near(&key, &plain, slips) {
            4
        } else {
            5
        };
        result.push(rank);
    }
    Some(result)
}

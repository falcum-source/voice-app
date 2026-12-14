//! Numeric batches keep platform objects and IDs in Dart. Returned indices
//! always refer to the order in the input snapshot.
mod folders;

pub(super) fn run(op: u32, x: &[f64]) -> Option<Vec<u32>> {
    match op {
        5 => waveform(x),
        6 => evict(x),
        7 => page(x),
        8 => unread(x),
        9 => poll(x),
        10 => stream(x),
        11 => folders::layout(x),
        12 => refresh(x),
        13 => trim(x),
        14 => loss(x),
        17 => delivered(x),
        _ => None,
    }
}

fn waveform(x: &[f64]) -> Option<Vec<u32>> {
    let (&count, values) = x.split_first()?;
    if values.iter().any(|v| !(0.0..=1.0).contains(v)) {
        return None;
    }
    let n = values.len().min(count as usize);
    Some(
        (0..n)
            .map(|i| {
                let at = |j: usize| (j as u64 * values.len() as u64 / n as u64) as usize;
                let peak = values[at(i)..at(i + 1)].iter().copied().fold(0., f64::max);
                (peak * 9.).round() as u32
            })
            .collect(),
    )
}

// File operations stay with the platform. Only decide which existing
// files to remove, oldest first, after expired files were excluded.
fn evict(x: &[f64]) -> Option<Vec<u32>> {
    let (&limit, files) = x.split_first()?;
    if files.len() % 2 != 0 {
        return None;
    }
    let mut total: f64 = files.chunks_exact(2).map(|f| f[1]).sum();
    let mut indices: Vec<_> = (0..files.len() / 2).collect();
    indices.sort_by(|&a, &b| files[2 * a].total_cmp(&files[2 * b]));
    let mut out = vec![];
    for i in indices {
        if total <= limit {
            break;
        }
        total -= files[2 * i + 1];
        out.push(i as u32);
    }
    Some(out)
}

// The newest page supersedes its entire sequence range, even if its first
// item is deleted. Unconfirmed local sends stay at the end.
fn page(x: &[f64]) -> Option<Vec<u32>> {
    let [loaded, count, rows @ ..] = x else {
        return None;
    };
    let count = *count as usize;
    if count > rows.len() {
        return None;
    }
    let (old, new) = rows.split_at(count);
    if new.len() % 2 != 0 {
        return None;
    }
    let mut out = vec![];
    if *loaded != 0. && !new.is_empty() {
        for (i, &seq) in old.iter().enumerate() {
            if seq > 0. && seq < new[0] {
                out.push(i as u32)
            }
        }
    }
    for (i, m) in new.chunks_exact(2).enumerate() {
        if m[1] == 0. {
            out.push((count + i) as u32)
        }
    }
    for (i, &seq) in old.iter().enumerate() {
        if seq == 0. {
            out.push(i as u32)
        }
    }
    Some(out)
}

fn unread(x: &[f64]) -> Option<Vec<u32>> {
    let [read, newest, more, rows @ ..] = x else {
        return None;
    };
    let mut first = 0;
    let mut count = 0;
    let mut oldest = None;
    for (i, m) in rows.chunks_exact(2).enumerate() {
        if m[0] > 0. {
            oldest.get_or_insert(m[0]);
        }
        if m[0] > *read && m[0] <= *newest && m[1] == 0. {
            if count == 0 {
                first = i as u32 + 1
            }
            count += 1;
        }
    }
    let complete = *more == 0. || oldest.is_some_and(|seq| seq <= *read + 1.);
    Some(vec![
        count,
        complete as u32,
        if complete { first } else { 0 },
    ])
}

fn poll(x: &[f64]) -> Option<Vec<u32>> {
    let [voters, picks, rows @ ..] = x else {
        return None;
    };
    let mut had = false;
    let mut out = vec![0];
    for option in rows.chunks_exact(3) {
        had |= option[1] != 0.;
        let votes = option[0] - option[1] + option[2];
        if votes < 0. || votes > u32::MAX as f64 {
            return None;
        }
        out.push(votes as u32);
    }
    let total = *voters + *picks - (had as u32) as f64;
    if total < 0. || total > u32::MAX as f64 {
        return None;
    }
    out[0] = total as u32;
    Some(out)
}

// Keep the first encoding on ties. Levels match StreamLevel in voice.dart.
fn stream(x: &[f64]) -> Option<Vec<u32>> {
    let (&target, rows) = x.split_first()?;
    let mut best: Option<(usize, &[f64])> = None;
    for (i, row) in rows.chunks_exact(3).enumerate() {
        if best.is_none_or(|(_, b)| row[0] > b[0]) {
            best = Some((i, row))
        }
    }
    let (index, b) = best?;
    let level = if b[0] < 30. {
        0
    } else if b[2] == 2. || b[1] < target * 0.7 {
        3
    } else if b[2] == 1. || b[1] < target * 0.9 {
        2
    } else {
        1
    };
    Some(vec![index as u32, level])
}

// Long poll timeout: refresh all followed resources, or calls only in
// the background. Actual changes take priority over a quiet refresh.
fn refresh(x: &[f64]) -> Option<Vec<u32>> {
    let (&away, flags) = x.split_first()?;
    let changed = flags.iter().any(|&v| v == 1.);
    Some(
        flags
            .iter()
            .enumerate()
            .filter_map(|(i, &v)| {
                (if changed {
                    v == 1.
                } else {
                    away == 0. || v == 2.
                })
                .then_some(i as u32)
            })
            .collect(),
    )
}

// An ordered in-memory cache can have pinned items (visible avatars or
// the newest image). A negative size marks one that must not be evicted.
fn trim(x: &[f64]) -> Option<Vec<u32>> {
    let [max_count, max_bytes, total, sizes @ ..] = x else {
        return None;
    };
    let mut count = sizes.len();
    let mut remaining = *total;
    let mut out = vec![];
    for (i, &size) in sizes.iter().enumerate() {
        if count <= *max_count as usize && remaining <= *max_bytes {
            break;
        }
        if size < 0. {
            continue;
        }
        count -= 1;
        remaining -= size;
        out.push(i as u32);
    }
    Some(out)
}

// Ignore counter resets and short silent intervals. Use the best incoming
// stream so one remote speaker's poor connection doesn't penalize the room.
fn loss(x: &[f64]) -> Option<Vec<u32>> {
    let [minimum, sent, lost, received @ ..] = x else {
        return None;
    };
    let fraction = |got: f64, missing: f64| {
        let n = got + missing;
        (got >= 0. && missing >= 0. && n >= *minimum && n > 0.).then(|| missing / n)
    };
    let send = fraction(sent - lost, *lost);
    let incoming = received
        .chunks_exact(2)
        .filter_map(|r| fraction(r[0], r[1]))
        .reduce(f64::min);
    let worst = send.into_iter().chain(incoming).reduce(f64::max);
    Some(
        worst
            .into_iter()
            .map(|f| {
                if f <= 0.03 {
                    3
                } else if f <= 0.08 {
                    2
                } else {
                    1
                }
            })
            .collect(),
    )
}

// A send can finish before or after a live refresh. Replace its temporary
// row only if the confirmed one hasn't already arrived. The index after
// the last local row denotes the new server object.
fn delivered(x: &[f64]) -> Option<Vec<u32>> {
    let [seq, rows @ ..] = x else { return None };
    if rows.len() % 2 != 0 {
        return None;
    }
    let saved = (rows.len() / 2) as u32;
    let arrived = rows.chunks_exact(2).any(|r| r[1] == 2.);
    let mut order = Vec::new();
    for (i, row) in rows.chunks_exact(2).enumerate() {
        if row[1] == 1. {
            if !arrived {
                order.push((*seq, saved));
            }
        } else {
            order.push((row[0], i as u32))
        }
    }
    order.sort_by(|a, b| {
        (a.0 == 0.)
            .cmp(&(b.0 == 0.))
            .then_with(|| a.0.total_cmp(&b.0))
    });
    Some(order.into_iter().map(|(_, i)| i).collect())
}

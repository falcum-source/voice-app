//! COM ticket selection and team balancing. A ticket is an indivisible party.
//! Inputs are in queue order. Return signed, one-based indices in captain order.
use std::cell::RefCell;

thread_local! {
    static QUEUE: RefCell<Vec<f64>> = const { RefCell::new(Vec::new()) };
}

#[no_mangle]
pub extern "C" fn com_queue_buffer(count: usize) -> *mut f64 {
    QUEUE.with_borrow_mut(|data| {
        data.resize(count * 4, 0.);
        data.as_mut_ptr()
    })
}

struct Ticket {
    players: usize,
    sum: f64,
    // The highest Elo in the party, which it searches by.
    top: f64,
    range: f64,
}

// Keep the first way to fill each pair of team capacities, in discovery
// order. Only visit states that existed *before* adding this ticket.
fn fill(size: usize, tickets: &[Ticket], anchor: usize, others: &[usize]) -> Option<Vec<usize>> {
    let stride = size + 1;
    let full = stride * stride - 1;
    let mut ways = [0u64; 36];
    let mut keys = [0; 36];
    keys[0] = tickets[anchor].players * stride;
    ways[keys[0]] = 1;
    let mut len = 1;
    for (i, &id) in others.iter().enumerate() {
        let n = tickets[id].players;
        for j in 0..len {
            let key = keys[j];
            for step in [stride, 1] {
                if key / step % stride + n > size {
                    continue;
                }
                let next = key + n * step;
                if ways[next] != 0 {
                    continue;
                }
                ways[next] = ways[key] | (2 << i);
                if next == full {
                    return Some(
                        std::iter::once(anchor)
                            .chain(others.iter().copied())
                            .enumerate()
                            .filter(|(k, _)| ways[next] & (1 << k) != 0)
                            .map(|(_, index)| index)
                            .collect(),
                    );
                }
                keys[len] = next;
                len += 1;
            }
        }
    }
    None
}

fn select(size: usize, tickets: &[Ticket]) -> Option<Vec<usize>> {
    // At most 2 * floor(size / n) parties of n players fit in a lobby.
    // Further parties of the same size cannot add a new capacity pair.
    // Index both directions, earliest first on a tie, so even a queue of
    // thousands of incompatible parties needs <= 40 candidates per anchor.
    let mut by_size: [[Vec<usize>; 2]; 6] = Default::default();
    for (i, ticket) in tickets.iter().enumerate() {
        by_size[ticket.players][0].push(i);
    }
    for [up, down] in &mut by_size {
        let rating = |&i: &usize| tickets[i].top;
        down.extend_from_slice(up);
        up.sort_unstable_by(|a, b| rating(a).total_cmp(&rating(b)).then(a.cmp(b)));
        down.sort_unstable_by(|a, b| rating(b).total_cmp(&rating(a)).then(a.cmp(b)));
    }
    let mut others = Vec::with_capacity(40);
    for (anchor, first) in tickets.iter().enumerate() {
        others.clear();
        let distance = |&i: &usize| (tickets[i].top - first.top).abs();
        for (n, [up, down]) in by_size.iter().enumerate().skip(1) {
            let higher = up.partition_point(|&i| tickets[i].top < first.top);
            let lower = down.partition_point(|&i| tickets[i].top >= first.top);
            for side in [&up[higher..], &down[lower..]] {
                others.extend(
                    side.iter()
                        .copied()
                        .filter(|&i| i != anchor)
                        .take(2 * (size / n))
                        .take_while(|i| distance(i) <= first.range),
                );
            }
        }
        others.sort_unstable_by(|a, b| distance(a).total_cmp(&distance(b)).then(a.cmp(b)));
        if let Some(selected) = fill(size, tickets, anchor, &others) {
            return Some(selected);
        }
    }
    None
}

// Mirror assignments have the same gap. Fix the anchor on the left,
// visiting left before right to preserve the original tie-break.
fn balance(size: usize, tickets: &[Ticket], selected: &[usize]) -> usize {
    let mut best = 0;
    let mut gap = f64::INFINITY;
    for mask in 0..1 << (selected.len() - 1) {
        let mut left = 0;
        let mut score = 0f64;
        for (bit, &i) in selected.iter().rev().enumerate() {
            if mask & (1 << bit) == 0 {
                left += tickets[i].players;
                score += tickets[i].sum;
            } else {
                score -= tickets[i].sum;
            }
        }
        if left == size && score.abs() < gap {
            gap = score.abs();
            best = mask;
            if gap == 0. {
                break;
            }
        }
    }
    best
}

#[no_mangle]
pub extern "C" fn com_teams(size: usize) -> usize {
    if !matches!(size, 1 | 2 | 5) {
        return 0;
    }
    QUEUE.with_borrow_mut(|data| {
        let mut tickets = Vec::with_capacity(data.len() / 4);
        // Bit n records whether whole parties could fill n seats even
        // without Elo limits. A queue of only trios cannot fill a 5v5.
        let mut reachable = 1u32;
        for row in data.chunks_exact(4) {
            let players = row[0] as usize;
            if players == 0 || players > size || !row[1].is_finite() || !row[2].is_finite() {
                return 0;
            }
            reachable |= reachable << players;
            tickets.push(Ticket {
                players,
                sum: row[1],
                top: row[2],
                range: row[3],
            });
        }
        if reachable & (1 << size) == 0 {
            return 0;
        }
        let Some(selected) = select(size, &tickets) else {
            return 0;
        };
        let right = balance(size, &tickets, &selected);
        for (i, &id) in selected.iter().enumerate() {
            let sign = if right & (1 << (selected.len() - 1 - i)) == 0 {
                1.
            } else {
                -1.
            };
            data[i] = sign * (id + 1) as f64;
        }
        selected.len()
    })
}

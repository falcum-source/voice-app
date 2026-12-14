// Positive IDs are one-based indices in the group list. Negative IDs are
// folder positions in the saved layout. Zero represents a missing server.
struct Entry {
    key: i32,
    children: Vec<i32>,
}
impl Entry {
    fn single(id: i32) -> Self {
        Self {
            key: id,
            children: vec![],
        }
    }
}
pub(super) fn layout(x: &[f64]) -> Option<Vec<u32>> {
    let [size, action, drag, target, data @ ..] = x else {
        return None;
    };
    let n = *size as usize;
    if n > 1_000_000 {
        return None;
    }
    let mut used = vec![false; n + 1];
    let mut accept =
        |k: i32| k > 0 && k as usize <= n && !std::mem::replace(&mut used[k as usize], true);
    let mut rows = data.iter().map(|&v| v as i32);
    let mut saved = vec![];
    while let Some(key) = rows.next() {
        if key < 0 {
            let count = rows.next()? as usize;
            if count > rows.len() {
                return None;
            }
            let children: Vec<_> = rows.by_ref().take(count).filter(|&k| accept(k)).collect();
            if !children.is_empty() {
                saved.push(Entry { key, children })
            }
        } else if accept(key) {
            saved.push(Entry::single(key))
        }
    }
    let mut top: Vec<_> = (1..=n)
        .rev()
        .filter(|&k| !used[k])
        .map(|k| Entry::single(k as i32))
        .collect();
    top.extend(saved);
    if *action != 0. && move_item(&mut top, *action as i32, *drag as i32, *target as i32).is_none()
    {
        return Some(vec![]);
    }
    let mut out = vec![];
    for item in top {
        if item.key < 0 && item.children.is_empty() {
            continue;
        }
        out.push(item.key as u32);
        if item.key < 0 {
            out.push(item.children.len() as u32);
            out.extend(item.children.into_iter().map(|v| v as u32));
        }
    }
    Some(out)
}
fn move_item(top: &mut Vec<Entry>, action: i32, drag: i32, target: i32) -> Option<()> {
    if drag == 0 || target == 0 || drag == target {
        return None;
    }
    let taken = if let Some(i) = top.iter().position(|e| e.key == drag) {
        top.remove(i)
    } else {
        let parent = top.iter_mut().find(|e| e.children.contains(&drag))?;
        parent.children.retain(|&id| id != drag);
        Entry::single(drag)
    };
    let at = top.iter().position(|e| e.key == target);
    if action == 1 {
        if drag < 0 {
            return None;
        }
        let entry = &mut top[at?];
        if target < 0 {
            entry.children.push(drag)
        } else {
            // The caller supplies a secure random ID for this new folder.
            *entry = Entry {
                key: i32::MIN,
                children: vec![target, drag],
            };
        }
    } else {
        let offset = usize::from(action == 3);
        if let Some(i) = at {
            top.insert(i + offset, taken)
        } else {
            let i = top.iter().position(|e| e.children.contains(&target))?;
            if drag < 0 {
                top.insert(i + offset, taken)
            } else {
                let children = &mut top[i].children;
                let pos = children.iter().position(|&id| id == target)?;
                children.insert(pos + offset, drag);
            }
        }
    }
    Some(())
}

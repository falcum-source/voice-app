//! Inline chat grammar. Offsets refer to Dart UTF-16 code units so emoji,
//! combining marks and even isolated surrogates survive unchanged.
const BOLD: u32 = 1;
const ITALIC: u32 = 2;
const UNDERLINE: u32 = 4;
const STRIKE: u32 = 8;
const CODE: u32 = 16;
const SPOILER: u32 = 32;

fn word(c: u8) -> bool {
    c.is_ascii_alphanumeric() || c == b'_'
}
fn space(c: u8) -> bool {
    matches!(c, 9..=13 | 32)
}
fn url(s: &[u8]) -> Option<usize> {
    let start = if s.get(..8)?.eq_ignore_ascii_case(b"https://") {
        8
    } else if s[..7].eq_ignore_ascii_case(b"http://") {
        7
    } else {
        return None;
    };
    let mut end = start;
    for &c in &s[start..] {
        if space(c) || b"<>\"".contains(&c) {
            break;
        }
        end += 1;
    }
    while end > start && b".,;:!?)]".contains(&s[end - 1]) {
        end -= 1
    }
    (end >= start + 2).then_some(end)
}

struct Parser {
    out: Vec<u32>,
    spoilers: u32,
}
impl Parser {
    fn push(&mut self, from: usize, to: usize, style: u32, spoiler: u32) {
        self.out.extend([from as u32, to as u32, style, spoiler])
    }
    fn walk(
        &mut self,
        s: &[u8],
        base: usize,
        style: u32,
        spoiler: u32,
        depth: usize,
    ) -> Option<()> {
        if depth > 64 {
            return None;
        }
        let mut start = 0;
        let mut i = 0;
        while i < s.len() {
            let rest = &s[i..];
            let hit = match rest[0] {
                b'`' => rest[1..]
                    .iter()
                    .position(|&c| c == b'`' || c == 10)
                    .filter(|&j| j > 0 && rest[j + 1] == b'`')
                    .map(|j| (1, j + 1, j + 2, CODE)),
                b'h' | b'H' => url(rest).map(|n| (0, n, n, 0)),
                b'\\' if rest.len() > 1 && b"*_~`|\\>#-".contains(&rest[1]) => Some((1, 2, 2, 0)),
                b'*' | b'_' | b'~' | b'|' => mark(rest, i == start || !word(s[i - 1])),
                _ => None,
            };
            let Some((a, b, n, kind)) = hit else {
                i += 1;
                continue;
            };
            if i > start {
                self.push(base + start, base + i, style, spoiler)
            }
            if kind == CODE || kind == 0 {
                self.push(base + i + a, base + i + b, style | kind, spoiler)
            } else {
                let (flags, hidden) = if kind == SPOILER {
                    self.spoilers += 1;
                    (style, self.spoilers)
                } else {
                    (style | kind, spoiler)
                };
                self.walk(&rest[a..b], base + i + a, flags, hidden, depth + 1)?;
            }
            i += n;
            start = i;
        }
        if start < s.len() {
            self.push(base + start, base + s.len(), style, spoiler)
        }
        Some(())
    }
}

fn mark(s: &[u8], boundary: bool) -> Option<(usize, usize, usize, u32)> {
    // At the same position triple stars win over double and single.
    for (tag, kind) in [
        (b"||".as_slice(), SPOILER),
        (b"***", BOLD | ITALIC),
        (b"**", BOLD),
        (b"__", UNDERLINE),
        (b"~~", STRIKE),
        (b"*", ITALIC),
        (b"_", ITALIC),
    ] {
        let n = tag.len();
        if s.len() <= 2 * n || !s.starts_with(tag) {
            continue;
        }
        let between_words = tag == b"_";
        if between_words && !boundary {
            continue;
        }
        let bad = |c| kind != SPOILER && (space(c) || (n == 1 && c == tag[0]));
        if bad(s[n]) {
            continue;
        }
        for j in n + 1..=s.len() - n {
            if s[j] == tag[0]
                && !bad(s[j - 1])
                && s[j..].starts_with(tag)
                && !(between_words && s.get(j + n).is_some_and(|&c| word(c)))
            {
                return Some((n, j, j + n, kind));
            }
        }
    }
    None
}

pub(super) fn inline(bytes: &[u8]) -> Option<Vec<u32>> {
    if bytes.len() % 2 != 0 || bytes.len() > 32768 {
        return None;
    }
    // Normalize only for matching, never for the returned text.
    let text: Vec<_> = bytes
        .chunks_exact(2)
        .map(|pair| match u16::from_le_bytes([pair[0], pair[1]]) {
            0xa0
            | 0x1680
            | 0x2000..=0x200a
            | 0x2028
            | 0x2029
            | 0x202f
            | 0x205f
            | 0x3000
            | 0xfeff => 32,
            c @ 0..=127 => c as u8,
            _ => 128,
        })
        .collect();
    let mut parser = Parser {
        out: vec![],
        spoilers: 0,
    };
    parser.walk(&text, 0, 0, 0, 0)?;
    Some(parser.out)
}

// Block tokens are (kind, start, end, heading, marker start, marker end,
// indent). Keep offsets in the original normalized string, even for code
// spanning multiple lines. Line kinds: words, quote, code, fold, fold body.
struct Blocks<'a> {
    text: &'a [u8],
    tokens: Vec<u32>,
}
impl Blocks<'_> {
    fn emit(&mut self, kind: u32, s: &[u8], heading: u32, bullet: &[u8], indent: bool) {
        let start = (s.as_ptr() as usize - self.text.as_ptr() as usize) as u32;
        let marker = if bullet.is_empty() {
            0
        } else {
            (bullet.as_ptr() as usize - self.text.as_ptr() as usize) as u32
        };
        self.tokens.extend([
            kind,
            start,
            start + s.len() as u32,
            heading,
            marker,
            marker + bullet.len() as u32,
            indent as u32,
        ]);
    }
    fn line(&mut self, kind: u32, s: &[u8]) {
        let hashes = s.iter().take_while(|&&c| c == b'#').count();
        if (1..=3).contains(&hashes) && s.get(hashes) == Some(&32) && s.len() > hashes + 1 {
            let at = s.iter().skip(hashes).take_while(|&&c| c == 32).count() + hashes;
            self.emit(kind, &s[at.min(s.len() - 1)..], hashes as u32, &[], false);
            return;
        }
        let spaces = s.iter().take_while(|&&c| c == 32).count();
        let body = &s[spaces..];
        let digits = body.iter().take_while(|c| c.is_ascii_digit()).count();
        let len = if matches!(body.first(), Some(b'-' | b'*')) {
            1
        } else if (1..=3).contains(&digits) && body.get(digits) == Some(&b'.') {
            digits + 1
        } else {
            0
        };
        if len > 0 && body.get(len) == Some(&32) {
            let at = len + body[len..].iter().take_while(|&&c| c == 32).count();
            self.emit(kind, &body[at..], 0, &body[..len], spaces >= 2)
        } else {
            self.emit(kind, s, 0, &[], false)
        }
    }
}

pub(super) fn blocks(bytes: &[u8]) -> Option<Vec<u32>> {
    if bytes.len() % 2 != 0 || bytes.len() > 32768 {
        return None;
    }
    let mut text = Vec::with_capacity(bytes.len() / 2);
    for pair in bytes.chunks_exact(2) {
        let c = u16::from_le_bytes([pair[0], pair[1]]);
        // Dart regex and trim handle Unicode separators differently.
        if c == 0xfeff || (c > 127 && char::from_u32(c.into()).is_some_and(char::is_whitespace)) {
            return None;
        }
        text.push(c.min(128) as u8)
    }
    let mut out = Blocks {
        text: &text,
        tokens: vec![],
    };
    let mut lines = text.split(|&v| v == 10).peekable();
    let fence = |line: &[u8]| trim_left(line).starts_with(b"```");
    let fold = |line: &[u8]| line.starts_with(b">>>") && !trim_left(&line[3..]).is_empty();
    while let Some(line) = lines.next() {
        if fence(line) {
            let rest = &trim_left(line)[3..];
            if let Some(end) = rest.windows(3).position(|w| w == b"```") {
                out.emit(2, &rest[..end], 0, &[], false);
                let after = trim_left(trim_right(&rest[end + 3..]));
                if !after.is_empty() {
                    out.line(0, after)
                }
                continue;
            }
            let mut first = None;
            let mut last = 0;
            let mut add = |part: &[u8]| {
                let pos = part.as_ptr() as usize - text.as_ptr() as usize;
                first.get_or_insert(pos);
                last = pos + part.len();
            };
            if trim_left(trim_right(rest)).contains(&32) {
                add(rest)
            }
            for next in lines.by_ref() {
                if let Some(before) = trim_right(next).strip_suffix(b"```") {
                    if !trim_left(before).is_empty() {
                        add(before)
                    }
                    break;
                }
                add(next);
            }
            out.emit(2, &text[first.unwrap_or(0)..last], 0, &[], false)
        } else if fold(line) {
            out.emit(3, trim_right(trim_left(&line[3..])), 0, &[], false);
            while let Some(&next) = lines.peek() {
                if fold(next) || fence(next) {
                    break;
                }
                lines.next();
                if trim_left(next).is_empty() {
                    break;
                }
                out.line(4, next)
            }
        } else if line == b">" || line.starts_with(b"> ") {
            out.line(1, &line[2.min(line.len())..])
        } else {
            out.line(0, line)
        }
    }
    Some(out.tokens)
}
fn trim_left(mut s: &[u8]) -> &[u8] {
    while s.first().is_some_and(|&c| space(c)) {
        s = &s[1..]
    }
    s
}
fn trim_right(mut s: &[u8]) -> &[u8] {
    while s.last().is_some_and(|&c| space(c)) {
        s = &s[..s.len() - 1]
    }
    s
}

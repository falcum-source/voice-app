//! A temporary 256-bit filter per lowercased message. Dart owns Unicode
//! casing and checks exact matches. We only rule out impossible substrings.
//! Each row is a little-endian u16 length followed by UTF-16 code units.
//! No delimiter is reserved, even NUL and unpaired surrogates are valid.
pub fn filters(mut bytes: &[u8]) -> Option<Vec<u32>> {
    let mut result = Vec::new();
    while !bytes.is_empty() {
        if result.len() >= 256 * 8 {
            return None;
        }
        let (header, tail) = bytes.split_at_checked(2)?;
        let len = u16::from_le_bytes(header.try_into().ok()?) as usize;
        let (row, next) = tail.split_at_checked(2 * len)?;
        bytes = next;
        let mut bits = [0u32; 8];
        let mut previous = None;
        for &pair in row.as_chunks::<2>().0 {
            let code = u16::from_le_bytes(pair) as usize;
            if let Some(first) = previous {
                // Same pair hash as SearchFilters in Dart.
                let hash: usize = (first * 131 + code) & 255;
                bits[hash / 32] |= 1 << (hash % 32);
            }
            previous = Some(code);
        }
        result.extend_from_slice(&bits);
    }
    Some(result)
}

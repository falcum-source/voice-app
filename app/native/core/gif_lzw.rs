//! GIF89a image data for one frame of 8-bit palette indices.
//! The dictionary holds at most 3838 phrases. Pack each (prefix, byte)
//! key and its 12-bit code into one slot, keeping load below 50%.
const CLEAR: u32 = 256;
const END: u32 = 257;
const SLOTS: usize = 8192;

pub fn encode(frame: &[u8]) -> Option<Vec<u32>> {
    if frame.len() > 8 << 20 {
        return None;
    }
    let (&first, rest) = frame.split_first()?;
    let mut table = vec![0u32; SLOTS];
    let mut stream = Stream::default();
    let mut prefix = first as u32;
    let mut next = END + 1;
    let mut width = 9;
    stream.emit(CLEAR, width);
    for &byte in rest {
        let key = prefix << 8 | byte as u32;
        let mut slot = (key.wrapping_mul(0x9e3779b9) >> 19) as usize;
        while table[slot] != 0 && table[slot] >> 12 != key {
            slot = (slot + 1) & (SLOTS - 1);
        }
        if table[slot] != 0 {
            prefix = table[slot] & 4095;
            continue;
        }
        stream.emit(prefix, width);
        prefix = byte as u32;
        if next == 4096 {
            stream.emit(CLEAR, width);
            table.fill(0);
            next = END + 1;
            width = 9;
        } else {
            // The decoder learns this phrase one code later.
            if next == 1 << width {
                width += 1;
            }
            table[slot] = key << 12 | next;
            next += 1;
        }
    }
    stream.emit(prefix, width);
    if width < 12 && next == 1 << width {
        width += 1;
    }
    stream.emit(END, width);
    Some(stream.finish())
}

#[derive(Default)]
struct Stream {
    bits: u32,
    used: u32,
    bytes: Vec<u8>,
}

impl Stream {
    fn emit(&mut self, code: u32, width: u32) {
        self.bits |= code << self.used;
        self.used += width;
        while self.used >= 8 {
            self.bytes.push(self.bits as u8);
            self.bits >>= 8;
            self.used -= 8;
        }
    }

    fn finish(mut self) -> Vec<u32> {
        if self.used != 0 {
            self.bytes.push(self.bits as u8);
        }
        // Keep the block boundaries of the Dart encoder. The first
        // word carries the payload size before alignment to the ABI.
        let mut data = vec![0u8; 4];
        data.push(8);
        for block in self.bytes.chunks(254) {
            data.push(block.len() as u8);
            data.extend_from_slice(block);
        }
        data.push(0);
        let len = (data.len() - 4) as u32;
        data[..4].copy_from_slice(&len.to_le_bytes());
        data.resize(data.len().next_multiple_of(4), 0);
        data.as_chunks::<4>()
            .0
            .iter()
            .map(|&word| u32::from_le_bytes(word))
            .collect()
    }
}

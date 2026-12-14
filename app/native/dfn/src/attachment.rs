// The packet format is shared with Dart cryptography, Web Crypto and CryptoKit.
// The caller supplies a fresh nonce on encryption, and the same chat binding
// on both paths. No key or packet pointer is retained.
use aes_gcm::{AeadInPlace, Aes256Gcm, KeyInit};

/// # Safety
/// The caller lends a 32-byte key, aad_len bytes of associated data and a
/// separate writable packet containing nonce || data || tag for this call.
/// 0 means success, 1 means authentication failed, -1 means unavailable.
#[no_mangle]
pub unsafe extern "C" fn attachment_aes_rs(
    key: *const u8,
    aad: *const u8,
    aad_len: usize,
    packet: *mut u8,
    len: usize,
    seal: i32,
) -> i32 {
    if key.is_null()
        || aad.is_null()
        || packet.is_null()
        || len < 28
        || len > isize::MAX as usize
        || aad_len > isize::MAX as usize
    {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let cipher = Aes256Gcm::new((&*key.cast::<[u8; 32]>()).into());
        let binding = std::slice::from_raw_parts(aad, aad_len);
        let packet = std::slice::from_raw_parts_mut(packet, len);
        let (nonce, rest) = packet.split_at_mut(12);
        let (data, tag) = rest.split_at_mut(len - 28);
        let nonce = aes_gcm::Nonce::from_slice(nonce);
        match seal {
            1 => match cipher.encrypt_in_place_detached(nonce, binding, data) {
                Ok(mac) => {
                    tag.copy_from_slice(&mac);
                    0
                }
                Err(_) => -1,
            },
            0 => match cipher.decrypt_in_place_detached(
                nonce,
                binding,
                data,
                aes_gcm::Tag::from_slice(tag),
            ) {
                Ok(()) => 0,
                Err(_) => 1,
            },
            _ => -1,
        }
    })
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aes256_gcm_known_answer() {
        // Zero key, 96-bit IV, one zero block and empty associated data.
        let key = [0u8; 32];
        let mut packet = [0u8; 44];
        let apply = |buf: &mut [u8], seal| unsafe {
            attachment_aes_rs(
                key.as_ptr(),
                b"".as_ptr(),
                0,
                buf.as_mut_ptr(),
                buf.len(),
                seal,
            )
        };
        assert_eq!(apply(&mut packet, 1), 0);
        assert_eq!(
            &packet[12..],
            &[
                0xce, 0xa7, 0x40, 0x3d, 0x4d, 0x60, 0x6b, 0x6e, 0x07, 0x4e, 0xc5, 0xd3, 0xba, 0xf3,
                0x9d, 0x18, 0xd0, 0xd1, 0xc8, 0xa7, 0x99, 0x99, 0x6b, 0xf0, 0x26, 0x5b, 0x98, 0xb5,
                0xd4, 0x8a, 0xb9, 0x19,
            ]
        );
        let mut invalid = packet;
        invalid[43] ^= 1;
        let before = invalid;
        assert_eq!(apply(&mut invalid, 0), 1);
        assert_eq!(invalid, before);
        assert_eq!(apply(&mut packet, 0), 0);
        assert_eq!(packet[..28], [0; 28]);
    }
}

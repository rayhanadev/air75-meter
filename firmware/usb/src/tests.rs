// All tests are offline. Valid images go only through the pure validator.
use super::*;
use std::{ffi::CStr, ptr};

#[test]
fn accepts_only_complete_consistent_board_replies() {
    let ok = [2, 0, 2, 0xaa, 8, 0, 0, 0];
    let mut other = ok;
    other[4] = 9;
    let check = |first: &[u8], second: &[u8], leds: &[u8]| {
        let mut responses = [(0xa1, 8, first), (0xa1, 8, second), (0xd1, 1, leds)].into_iter();
        identify_with(|cmd, len| {
            let (expected_cmd, expected_len, answer) = responses.next().unwrap();
            assert_eq!((cmd, len), (expected_cmd, expected_len));
            Ok(answer.to_vec())
        })
    };
    assert!(check(&ok, &ok, &[104]).is_ok());
    assert!(check(&ok[..6], &ok, &[104]).is_err());
    assert!(check(&other, &ok, &[104]).is_err());
    assert!(check(&ok, &other, &[104]).is_err());
    assert!(check(&ok, &ok, &[103]).is_err());
    assert!(check(&ok, &ok, &[]).is_err());
}

#[test]
fn pins_a_nonzero_port() {
    for port in [1, 0x12340000, u32::MAX] {
        assert!(check_port(port, None).is_ok());
        assert!(check_port(port, Some(port)).is_ok());
        assert!(check_port(port, Some(port - 1)).is_err());
    }
    assert!(check_port(0, None).is_err());
    assert!(check_port(0, Some(0)).is_err());
}

#[test]
fn invalid_c_inputs_fail_before_usb() {
    let mut error = [0i8; 256];
    let invalid = vec![0; PATCHED_LEN];
    let cases = [
        (0, invalid.as_ptr(), 1, "USB port"),
        (1, ptr::null(), PATCHED_LEN, "Missing firmware"),
        (1, invalid.as_ptr(), PATCHED_LEN - 1, "size"),
        (1, invalid.as_ptr(), STOCK_LEN, "SHA-256"),
        (1, invalid.as_ptr(), PATCHED_LEN, "SHA-256"),
    ];
    for (location, image, length, reason) in cases {
        // SAFETY: Valid bounded buffers or explicitly rejected null pointers.
        let rc = unsafe {
            air75_install(
                location,
                image,
                length,
                None,
                error.as_mut_ptr(),
                error.len(),
            )
        };
        assert_eq!(rc, 1);
        assert!(
            CStr::from_bytes_until_nul(&error.map(|v| v as u8))
                .unwrap()
                .to_str()
                .unwrap()
                .contains(reason)
        );
    }
    // A reentrant probe must stop at the lock, before even touching the output.
    let mut location = 42;
    let guard = lock_port().unwrap();
    unsafe { assert_eq!(air75_probe(&mut location, ptr::null_mut(), 0), 1) };
    assert_eq!(location, 42);
    drop(guard);
    unsafe { assert_eq!(air75_probe(ptr::null_mut(), ptr::null_mut(), 0), 1) };
}

#[test]
fn ffi_writes_only_whole_utf8_characters_and_a_terminator() {
    let mut buf = [5i8; 8];
    for (len, count) in [(0, 0), (1, 0), (3, 1), (4, 3), (8, 4)] {
        buf.fill(5);
        let rc = unsafe { guarded(buf.as_mut_ptr(), len, || Err("aéz".into())) };
        assert_eq!(rc, 1);
        if len > 0 {
            assert_eq!(&buf.map(|v| v as u8)[..count], &"aéz".as_bytes()[..count]);
            assert_eq!(buf[count], 0);
        }
        assert!(buf[len..].iter().all(|v| *v == 5));
    }
    assert_eq!(
        unsafe { guarded(buf.as_mut_ptr(), buf.len(), || Ok(())) },
        0
    );
    assert_eq!(buf[0], 0);
    assert_eq!(unsafe { guarded(ptr::null_mut(), 0, || panic!("test")) }, 2);
}

#[test]
fn write_and_verify_cover_each_byte_once() {
    static EVENTS: Mutex<Vec<(i32, i32, i32)>> = Mutex::new(Vec::new());
    extern "C" fn report(phase: i32, done: i32, total: i32) {
        EVENTS.lock().unwrap().push((phase, done, total));
    }
    for (length, blocks, last) in [(STOCK_LEN, 6488, 20), (PATCHED_LEN, 6507, 12)] {
        let img: Vec<u8> = (0..length).map(|i| i as u8).collect();
        check_frames(&img).unwrap();
        for (cmd, phase) in [(0x80, 3), (0x82, 4)] {
            let mut seen = 0;
            transfer_with(cmd, &img, Some(report), |packet| {
                assert_eq!(packet[0], cmd);
                let n = packet[1] as usize;
                assert_eq!(n, if seen + BLOCK > length { last } else { BLOCK });
                assert_eq!(&packet[2..6], &(seen as u32).to_le_bytes());
                assert_eq!(packet[6..6 + n], img[seen..seen + n]);
                assert!(packet[6 + n..].iter().all(|b| *b == 0));
                seen += n;
                Ok(())
            })
            .unwrap();
            assert_eq!(seen, length);
            let mut events = EVENTS.lock().unwrap();
            assert_eq!(events.first(), Some(&(phase, 0, blocks)));
            assert_eq!(events.last(), Some(&(phase, blocks, blocks)));
            assert!(
                events
                    .iter()
                    .all(|&(p, _, total)| p == phase && total == blocks)
            );
            assert!(events.windows(2).all(|pair| pair[0].1 < pair[1].1));
            events.clear();
        }
    }
    assert!(check_frames(&[0; BLOCK + 1]).is_err());
    assert!(transfer_with(0x81, &[0; BLOCK], None, |_| unreachable!()).is_err());
}

#[test]
fn failed_block_cannot_advance() {
    let mut attempts = 0;
    let err = transfer_with(0x82, &[7; 3 * BLOCK], None, |p| {
        attempts += 1;
        if attempts == 1 {
            return Ok(());
        }
        assert_eq!(&p[2..6], &(BLOCK as u32).to_le_bytes());
        Err("no acknowledgement".into())
    })
    .unwrap_err();
    assert_eq!(attempts, 4);
    assert!(err.to_string().contains("verify block 2 of 3"));
}

#[test]
#[ignore = "set AIR75_STOCK and AIR75_PATCHED to independently built local images"]
fn local_images_pass_only_with_exact_contents() {
    for (name, size) in [("AIR75_STOCK", STOCK_LEN), ("AIR75_PATCHED", PATCHED_LEN)] {
        let mut data = std::fs::read(std::env::var_os(name).unwrap()).unwrap();
        assert_eq!(data.len(), size);
        validate(&data).unwrap();
        data[size - 1] ^= 1;
        assert!(validate(&data).is_err());
    }
}

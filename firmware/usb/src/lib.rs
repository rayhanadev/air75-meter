//! Synchronous, in-process updater for the Air75 V3 ANSI 2.0.2.8 only.
//! No firmware images are embedded. All USB access is serialized.
// Protocol per NuPhyIO and pda/kbvu hardware notes. No raw device parameters.
use hidapi::{BusType, HidApi, HidDevice};
use std::{
    error::Error,
    ffi::c_char,
    io::Read,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::Mutex,
    thread::sleep,
    time::{Duration, Instant},
};

type Result<T> = std::result::Result<T, Box<dyn Error>>;
type Progress = Option<extern "C" fn(i32, i32, i32)>;

const BLOCK: usize = 56;
const HOOK: usize = 0x116d2;
const STOCK_LEN: usize = 363_292;
const PATCHED_LEN: usize = 364_508;
const STOCK_HASH: &str = "a5a0450dc2a6cf2d5e4906264f4c0fce00c5d1e053d763e1822c485d1ab256f0";
const PATCHED_HASH: &str = "4ed004a0f2468bf064327294ac96409dae6a2105e6184f31e1961d7a93c5942d";
const USB: u16 = 0x1028;
const UPDATER: u16 = 0x0722;

// A successful probe is required before each install. A changed port or failed
// probe invalidates the previous selection. Never hold references to C buffers.
static PROBED: Mutex<Option<u32>> = Mutex::new(None);

fn notify(cb: Progress, phase: i32, done: usize, total: usize) {
    if let Some(report) = cb {
        report(phase, done as i32, total as i32);
    }
}

fn require(c: bool, what: &str) -> Result<()> {
    if !c {
        return Err(what.to_string().into());
    }
    Ok(())
}

fn digest(data: &[u8]) -> String {
    unsafe extern "C" {
        fn CC_SHA256(ptr: *const u8, n: u32, out: *mut u8) -> *mut u8;
    }
    let mut b = [0; 32];
    // SAFETY: validate accepts only two fixed lengths, both below u32::MAX.
    // CommonCrypto writes the 32-byte SHA-256 result to this local array.
    unsafe {
        CC_SHA256(data.as_ptr(), data.len() as u32, b.as_mut_ptr());
    }
    b.iter().map(|v| format!("{v:02x}")).collect()
}

fn validate(img: &[u8]) -> Result<()> {
    let (expected, render, receive, usb) = match img.len() {
        STOCK_LEN => (
            STOCK_HASH,
            [0xef, 0xf0, 0xaf, 0xac],
            [0x6f, 0x90, 0x30, 0x2f],
            [0xef, 0x00, 0x70, 0x12],
        ),
        PATCHED_LEN => (
            PATCHED_HASH,
            [0xef, 0x70, 0xa4, 0x52],
            [0x6f, 0x50, 0xa4, 0x63],
            [0xef, 0xc0, 0x03, 0x43],
        ),
        _ => return Err("Unexpected firmware size.".into()),
    };
    require(
        digest(img) == expected,
        "Firmware SHA-256 mismatch. Use the exact approved Air75 V3 ANSI image.",
    )?;
    require(
        img[HOOK..HOOK + 4] == render
            && img[0x138ec..0x138f0] == receive
            && img[0x1cab8..0x1cabc] == usb
            && (img.len() - 1) / 4096 == (STOCK_LEN - 1) / 4096,
        "Unexpected firmware layout.",
    )?;
    check_frames(img)
}

fn check_frames(img: &[u8]) -> Result<()> {
    for cmd in [0x80, 0x82] {
        let mut seen = 0;
        for (i, data) in img.chunks(BLOCK).enumerate() {
            let p = frame(cmd, i * BLOCK, data);
            require(
                p[0] == cmd
                    && p[1] as usize == data.len()
                    && data.len() % 4 == 0
                    && u32::from_le_bytes(p[2..6].try_into()?) as usize == seen
                    && p[6..6 + data.len()] == *data
                    && p[6 + data.len()..].iter().all(|x| *x == 0),
                "invalid image packet",
            )?;
            seen += data.len();
        }
        require(seen == img.len(), "short transfer")?;
    }
    Ok(())
}

fn check_port(location: u32, pinned: Option<u32>) -> Result<()> {
    require(
        location != 0,
        "Could not determine the keyboard's USB port.",
    )?;
    require(
        pinned.is_none_or(|p| p == location),
        "USB port changed. Reconnect the keyboard to the original port and check again.",
    )
}

fn device(api: &mut HidApi, pid: u16, pinned: Option<u32>) -> Result<Option<(HidDevice, u32)>> {
    api.refresh_devices()?;
    let mut candidates = api.device_list().filter(|d| {
        d.vendor_id() == 0x19f5
            && match d.product_id() {
                USB => d.usage_page() == 1 && d.usage() == 0,
                UPDATER => d.usage_page() == 0xff00 && d.usage() == 1,
                _ => false,
            }
    });
    let Some(info) = candidates.next() else {
        return Ok(None);
    };
    require(
        candidates.next().is_none(),
        "Multiple keyboards or updaters found. Connect only one Air75 V3.",
    )?;
    let name = if info.product_id() == USB {
        "Air75 V3"
    } else {
        "Air75 V3 Upgrader"
    };
    require(
        info.product_string() == Some(name) && matches!(info.bus_type(), BusType::Usb),
        "Unexpected USB device name or transport.",
    )?;
    if info.product_id() != pid {
        // The previous interface can remain visible while the device restarts.
        return Ok(None);
    }
    let d = info.open_device(api).map_err(|e| {
        format!("Cannot open the Air75 V3. Close Keylight and NuPhyIO, then retry. ({e})")
    })?;
    let location = d.get_location_id()?;
    check_port(location, pinned)?;
    let actual = d.get_device_info()?;
    require(
        d.is_open_exclusive()?
            && actual.vendor_id() == 0x19f5
            && actual.product_id() == pid
            && actual.product_string() == Some(name)
            && matches!(actual.bus_type(), BusType::Usb),
        "The open USB interface does not match the selected keyboard.",
    )?;
    Ok(Some((d, location)))
}

fn checked_app(api: &mut HidApi, pinned: Option<u32>) -> Result<(HidDevice, u32)> {
    let (app, location) = device(api, USB, pinned)?.ok_or(
        "Connect one Air75 V3 ANSI directly by USB in wired mode. \
         The keyboard must be running normally.",
    )?;
    identify(&app)?;
    Ok((app, location))
}

fn wait_for(api: &mut HidApi, pid: u16, location: u32, seconds: u64) -> Result<HidDevice> {
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(seconds) {
        sleep(Duration::from_millis(200));
        if let Some((d, _)) = device(api, pid, Some(location))? {
            return Ok(d);
        }
    }
    let what = if pid == UPDATER {
        "the keyboard to enter update mode"
    } else {
        "the keyboard to restart"
    };
    Err(format!("Timed out waiting for {what} on the same USB port.").into())
}

fn transmit(d: &HidDevice, p: &[u8; 64]) -> Result<()> {
    let mut buf = [0u8; 65];
    buf[1..].copy_from_slice(p);
    require(
        d.write(&buf)? == 65,
        "The USB command was only partially sent.",
    )
}

fn receipt(d: &HidDevice, ms: i32, minimum: usize) -> Result<[u8; 64]> {
    let mut buf = [0u8; 64];
    let len = d.read_timeout(&mut buf, ms)?;
    require(
        len >= minimum,
        "The keyboard returned an incomplete reply or did not respond.",
    )?;
    Ok(buf)
}

fn app_send(d: &HidDevice, mut p: [u8; 64]) -> Result<()> {
    require(
        matches!(p[1], 0xee | 0xa1 | 0xd1 | 0xef),
        "unknown app command",
    )?;
    p[0] = 0x55;
    p[3] = p[4..].iter().fold(0u8, |a, b| a.wrapping_add(*b));
    transmit(d, &p)
}

fn app_reply(d: &HidDevice, cmd: u8) -> Result<[u8; 64]> {
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(2) {
        let size = match cmd {
            0xa1 => 16,
            0xd1 => 9,
            _ => 3,
        };
        let r = receipt(d, 1200, size)?;
        if r[..2] == [0xaa, cmd] {
            require(r[2] == 0, "The keyboard rejected the USB command.")?;
            return Ok(r);
        }
    }
    Err("The keyboard did not reply in time.".into())
}

fn hello(d: &HidDevice) -> Result<u8> {
    let mut req = [0u8; 64];
    req[1] = 0xee;
    std::fs::File::open("/dev/urandom")?.read_exact(&mut req[8..])?;
    if req[28] == 0 {
        req[28] = 0xaa;
    }
    app_send(d, req)?;
    app_reply(d, 0xee)?;
    Ok(req[28])
}

fn query(d: &HidDevice, cmd: u8, n: u8) -> Result<Vec<u8>> {
    require(
        (cmd == 0xa1 && n == 8) || (cmd == 0xd1 && n == 1),
        "invalid query",
    )?;
    let k = hello(d)?;
    let mut req = [0u8; 64];
    req[1] = cmd;
    req[4..8].copy_from_slice(&[k ^ n, k, k, k]);
    app_send(d, req)?;
    let r = app_reply(d, cmd)?;
    Ok(r[8..8 + n as usize].iter().map(|v| v ^ k).collect())
}

fn identify(d: &HidDevice) -> Result<()> {
    identify_with(|cmd, n| query(d, cmd, n))
}

fn identify_with(mut read: impl FnMut(u8, u8) -> Result<Vec<u8>>) -> Result<()> {
    for _ in 0..2 {
        let version = read(0xa1, 8)?;
        require(
            version.len() == 8 && version.starts_with(&[2, 0, 2, 0xaa, 8, 0]),
            "The Air75 V3 ANSI must report firmware version 2.0.2.8.",
        )?;
    }
    require(
        read(0xd1, 1)? == [104],
        "The keyboard must report exactly 104 LEDs.",
    )?;
    Ok(())
}

fn enter(d: HidDevice) -> Result<()> {
    let k = hello(&d)?;
    let mut p = [0u8; 64];
    p[1] = 0xef;
    p[4..12].copy_from_slice(&[4 ^ k, k, k, k, 2 ^ k, k, k, k]);
    let _reply = app_send(&d, p).and_then(|_| app_reply(&d, 0xef));
    // The board disconnects. Only the distinct updater identity can advance this step.
    drop(d);
    sleep(Duration::from_millis(1500));
    Ok(())
}

fn frame(cmd: u8, offset: usize, b: &[u8]) -> [u8; 64] {
    let mut p = [0u8; 64];
    p[0] = cmd;
    p[1] = b.len() as u8;
    p[2..6].copy_from_slice(&(offset as u32).to_le_bytes());
    p[6..6 + b.len()].copy_from_slice(b);
    p
}

fn transfer(d: &HidDevice, cmd: u8, img: &[u8], cb: Progress) -> Result<()> {
    transfer_with(cmd, img, cb, |p| {
        transmit(d, p)?;
        let ack = receipt(d, 1800, 2)?;
        require(ack[..2] == [0, 0], "Block was rejected.")
    })
}

fn transfer_with(
    cmd: u8,
    img: &[u8],
    cb: Progress,
    mut exchange: impl FnMut(&[u8; 64]) -> Result<()>,
) -> Result<()> {
    let total = img.len().div_ceil(BLOCK);
    let (phase, label) = match cmd {
        0x80 => (3, "write"),
        0x82 => (4, "verify"),
        _ => return Err("Invalid transfer command.".into()),
    };
    notify(cb, phase, 0, total);
    for (i, b) in img.chunks(BLOCK).enumerate() {
        let p = frame(cmd, i * BLOCK, b);
        for attempt in 0..3 {
            if attempt > 0 {
                sleep(Duration::from_millis(500));
            }
            if exchange(&p).is_ok() {
                break;
            }
            if attempt == 2 {
                return Err(format!(
                    "Could not {label} block {} of {total}. Keep the keyboard connected \
                     and follow NuPhy recovery guidance.",
                    i + 1
                )
                .into());
            }
        }
        if (i + 1) % 16 == 0 || i + 1 == total {
            notify(cb, phase, i + 1, total)
        }
    }
    Ok(())
}

fn flash(d: HidDevice, location: u32, img: &[u8], cb: Progress) -> Result<()> {
    check_port(d.get_location_id()?, Some(location))?;
    notify(cb, 2, 0, 1);
    let mut clear = [0u8; 64];
    clear[..2].copy_from_slice(&[0x81, 7]);
    transmit(&d, &clear)?;
    let ack = receipt(&d, 7500, 2)?;
    require(
        ack[..2] == [0, 0],
        "The bootloader rejected the application erase request.",
    )?;
    notify(cb, 2, 1, 1);
    transfer(&d, 0x80, img, cb)?;
    transfer(&d, 0x82, img, cb)?;
    notify(cb, 5, 0, 1);
    let mut end = [0u8; 64];
    end[..2].copy_from_slice(&[0x83, 2]);
    if transmit(&d, &end)
        .and_then(|_| receipt(&d, 1200, 2))
        .is_ok()
    {
        let mut next = [0u8; 64];
        next[..3].copy_from_slice(&[0x84, 1, 1]);
        let _ = transmit(&d, &next).and_then(|_| receipt(&d, 900, 2));
    }
    drop(d);
    Ok(())
}

fn install(api: &mut HidApi, location: u32, img: &[u8], cb: Progress) -> Result<()> {
    let (app, _) = checked_app(api, Some(location))?;
    notify(cb, 1, 0, 1);
    enter(app)?;
    let boot = wait_for(api, UPDATER, location, 45)?;
    notify(cb, 1, 1, 1);
    flash(boot, location, img, cb)?;
    let app = wait_for(api, USB, location, 35)?;
    sleep(Duration::from_millis(550));
    identify(&app)?;
    notify(cb, 5, 1, 1);
    Ok(())
}

// Serialize access to hidapi's process-wide open mode and restore it on exit.
struct Exclusive(HidApi, bool);
impl Exclusive {
    fn new() -> Result<Self> {
        let api = HidApi::new()?;
        let previous = api.get_open_exclusive();
        api.set_open_exclusive(true);
        Ok(Self(api, previous))
    }
}
impl Drop for Exclusive {
    fn drop(&mut self) {
        self.0.set_open_exclusive(self.1)
    }
}

// SAFETY: error must be null or point to capacity writable bytes throughout this call.
unsafe fn guarded(error: *mut c_char, capacity: usize, op: impl FnOnce() -> Result<()>) -> i32 {
    let (status, message) = match catch_unwind(AssertUnwindSafe(op)) {
        Ok(Ok(())) => (0, String::new()),
        Ok(Err(e)) => (1, e.to_string()),
        Err(_) => (
            2,
            String::from("The installer stopped unexpectedly. Check the keyboard before retrying."),
        ),
    };
    if !error.is_null() && capacity > 0 {
        let mut n = message.len().min(capacity - 1);
        while !message.is_char_boundary(n) {
            n -= 1;
        }
        // SAFETY: Both exported functions require a disjoint writable error buffer.
        unsafe {
            std::ptr::copy_nonoverlapping(message.as_ptr(), error.cast::<u8>(), n);
            error.add(n).write(0);
        }
    }
    status
}

fn lock_port() -> Result<std::sync::MutexGuard<'static, Option<u32>>> {
    PROBED.try_lock().map_err(|e| match e {
        std::sync::TryLockError::WouldBlock => "A keyboard operation is already running.".into(),
        std::sync::TryLockError::Poisoned(_) => {
            "Reopen Air75 Meter before using the installer again.".into()
        }
    })
}

/// Probe one normal USB keyboard without entering update mode.
///
/// # Safety
/// location must be writable and error must be null or point to error_len
/// writable bytes. These buffers must stay disjoint for the entire call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn air75_probe(
    location: *mut u32,
    error: *mut c_char,
    error_len: usize,
) -> i32 {
    let operation = || {
        let mut previous = lock_port()?;
        *previous = None;
        require(
            !location.is_null() && location.is_aligned(),
            "A USB location output is required.",
        )?;
        // SAFETY: The caller provides an aligned, writable location.
        unsafe {
            location.write(0);
        }
        let mut usb = Exclusive::new()?;
        let (_, port) = checked_app(&mut usb.0, None)?;
        *previous = Some(port);
        // SAFETY: The caller keeps this output alive until the function returns.
        unsafe {
            location.write(port);
        }
        Ok(())
    };
    // SAFETY: The caller provides a writable, disjoint buffer or a null pointer.
    unsafe { guarded(error, error_len, operation) }
}

/// Install one checked app image at the location returned by air75_probe.
///
/// # Safety
/// image must point to length readable bytes. error must be null or address
/// error_len writable bytes. Keep buffers disjoint and alive throughout this call.
/// A non-null progress callback must never throw or unwind across this boundary.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn air75_install(
    location: u32,
    image: *const u8,
    length: usize,
    progress: Progress,
    error: *mut c_char,
    error_len: usize,
) -> i32 {
    let operation = || {
        let mut guard = lock_port()?;
        let previous = guard.take();
        check_port(location, None)?;
        require(!image.is_null(), "Missing firmware data.")?;
        require(
            matches!(length, STOCK_LEN | PATCHED_LEN),
            "Unexpected firmware size.",
        )?;
        // SAFETY: The caller guarantees this bounded input. Own a copy so no
        // later callback or change to the caller's buffer can alter the transfer.
        let img = unsafe { std::slice::from_raw_parts(image, length) }.to_vec();
        validate(&img)?;
        require(
            previous == Some(location),
            "Check the keyboard again before installing firmware.",
        )?;
        let mut usb = Exclusive::new()?;
        install(&mut usb.0, location, &img, progress)
    };
    // SAFETY: The caller provides a writable, disjoint buffer or a null pointer.
    unsafe { guarded(error, error_len, operation) }
}

#[cfg(test)]
mod tests;

// Standalone local device updater for two fixed Air75 V3 ANSI images only.
// Protocol per NuPhyIO and pda/kbvu hardware notes. No raw device parameters.
use hidapi::{HidApi, HidDevice};
use std::{
    error::Error,
    io::Read,
    thread::sleep,
    time::{Duration, Instant},
};
type Result<T> = std::result::Result<T, Box<dyn Error>>;
const STOCK: &[u8; 363292] = include_bytes!("../../../firmware/new.bin");
const TRIAL: &[u8; 363984] = include_bytes!("../../../firmware/voice.bin");
const STOCK_HASH: &str = "a5a0450dc2a6cf2d5e4906264f4c0fce00c5d1e053d763e1822c485d1ab256f0";
const TRIAL_HASH: &str = "b3f6723e3e1aba8e62b38f6d33448c8058fda4d3a52961008d880e64d292f663";
const USB: u16 = 0x1028;
const UPDATER: u16 = 0x0722;
const LOCATION: u32 = 0x01100000;
const BLOCK: usize = 56;
const HOOK: usize = 0x116d2;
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
    unsafe {
        CC_SHA256(data.as_ptr(), data.len() as u32, b.as_mut_ptr());
    }
    b.iter().map(|v| format!("{v:02x}")).collect()
}
fn validate() -> Result<()> {
    require(
        digest(STOCK) == STOCK_HASH && digest(TRIAL) == TRIAL_HASH,
        "image digest mismatch",
    )?;
    require(
        STOCK[..HOOK] == TRIAL[..HOOK]
            && STOCK[HOOK + 4..0x138ec] == TRIAL[HOOK + 4..0x138ec]
            && STOCK[0x138ec..0x138f0] == [0x6f, 0x90, 0x30, 0x2f]
            && TRIAL[0x138ec..0x138f0] == [0x6f, 0x50, 0xe4, 0x48]
            && STOCK[0x138f0..] == TRIAL[0x138f0..STOCK.len()]
            && STOCK[HOOK..HOOK + 4] == [0xef, 0xf0, 0xaf, 0xac]
            && TRIAL[HOOK..HOOK + 4] == [0xef, 0x70, 0xa4, 0x52]
            && TRIAL.len() - STOCK.len() == 692
            && (TRIAL.len() - 1) / 4096 == (STOCK.len() - 1) / 4096,
        "unexpected patch",
    )?;
    for img in [&STOCK[..], &TRIAL[..]] {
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
        println!(
            "Validated {} bytes, {} blocks, {}",
            img.len(),
            img.len().div_ceil(BLOCK),
            digest(img)
        );
    }
    Ok(())
}
fn device(api: &mut HidApi, pid: u16) -> Result<Option<HidDevice>> {
    api.refresh_devices()?;
    let candidates: Vec<_> = api
        .device_list()
        .filter(|d| {
            d.vendor_id() == 0x19f5
                && match d.product_id() {
                    USB => d.usage_page() == 1 && d.usage() == 0,
                    UPDATER => d.usage_page() == 0xff00 && d.usage() == 1,
                    _ => false,
                }
        })
        .collect();
    require(candidates.len() <= 1, "multiple candidate devices")?;
    let Some(info) = candidates.first() else {
        return Ok(None);
    };
    if info.product_id() != pid {
        return Ok(None);
    }
    let name = if pid == USB {
        "Air75 V3"
    } else {
        "Air75 V3 Upgrader"
    };
    require(
        info.product_string() == Some(name),
        "unexpected device name",
    )?;
    let d = info.open_device(api)?;
    require(d.get_location_id()? == LOCATION, "USB port changed")?;
    Ok(Some(d))
}
fn wait_for(api: &mut HidApi, pid: u16, seconds: u64) -> Result<HidDevice> {
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(seconds) {
        sleep(Duration::from_millis(200));
        if let Some(d) = device(api, pid)? {
            return Ok(d);
        }
    }
    Err(format!("Timed out waiting for 19f5:{pid:04x}").into())
}
fn transmit(d: &HidDevice, p: &[u8; 64]) -> Result<()> {
    let mut buf = [0u8; 65];
    buf[1..].copy_from_slice(p);
    require(d.write(&buf)? == 65, "short HID write")
}
fn receipt(d: &HidDevice, ms: i32) -> Result<[u8; 64]> {
    let mut buf = [0u8; 64];
    let len = d.read_timeout(&mut buf, ms)?;
    require(len >= 2, "missing HID reply")?;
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
        let r = receipt(d, 1200)?;
        if r[..2] == [0xaa, cmd] {
            require(r[2] == 0, "app rejected request")?;
            return Ok(r);
        }
    }
    Err("app timeout".into())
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
    for _ in 0..2 {
        require(
            query(d, 0xa1, 8)?[..6] == [2, 0, 2, 0xaa, 8, 0],
            "not 2.0.2.8",
        )?;
    }
    require(query(d, 0xd1, 1)? == [104], "unexpected LED count")?;
    println!("Verified Air75 V3 ANSI 19f5:1028, 2.0.2.8, 104 LEDs on same USB port");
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
fn transfer(d: &HidDevice, cmd: u8, img: &[u8]) -> Result<()> {
    let total = img.len().div_ceil(BLOCK);
    let phase = if cmd == 0x80 { "write" } else { "verify" };
    for (i, b) in img.chunks(BLOCK).enumerate() {
        let p = frame(cmd, i * BLOCK, b);
        let mut confirmed = false;
        for attempt in 0..3 {
            if attempt > 0 {
                sleep(Duration::from_millis(500));
            }
            let ack = transmit(d, &p).and_then(|_| receipt(d, 1800));
            match ack {
                Ok(v) if v[0] == 0 && v[1] == 0 => {
                    confirmed = true;
                    break;
                }
                Ok(v) => eprintln!("{phase} reply at {}: {:02x?}", i * BLOCK, &v[..6]),
                Err(e) => eprintln!("{phase} error at {}: {e}", i * BLOCK),
            }
        }
        require(confirmed, "stopping, block was not acknowledged")?;
        if (i + 1) % 512 == 0 || i + 1 == total {
            println!("{phase} {}/{total}", i + 1);
        }
    }
    Ok(())
}
fn flash(d: HidDevice, img: &[u8]) -> Result<()> {
    require(d.get_location_id()? == LOCATION, "unexpected location")?;
    require(img == &TRIAL[..] || img == &STOCK[..], "invalid firmware")?;
    println!(
        "19f5:0722 Air75 V3 Upgrader on the same port. Replacing application only, preserving settings."
    );
    let mut clear = [0u8; 64];
    clear[..2].copy_from_slice(&[0x81, 7]);
    transmit(&d, &clear)?;
    let ack = receipt(&d, 7500)?;
    println!("Application erase reply {:02x?}", &ack[..6]);
    require(ack[..2] == [0, 0], "unexpected erase response")?;
    transfer(&d, 0x80, img)?;
    transfer(&d, 0x82, img)?;
    println!("Every block verified by keyboard. Finishing.");
    let mut end = [0u8; 64];
    end[..2].copy_from_slice(&[0x83, 2]);
    if transmit(&d, &end).and_then(|_| receipt(&d, 1200)).is_ok() {
        let mut next = [0u8; 64];
        next[..3].copy_from_slice(&[0x84, 1, 1]);
        let _ = transmit(&d, &next).and_then(|_| receipt(&d, 900));
    }
    drop(d);
    Ok(())
}
fn main() -> Result<()> {
    validate()?;
    let args: Vec<_> = std::env::args().skip(1).collect();
    if args.is_empty() {
        println!("Offline only.");
        return Ok(());
    }
    require(args.len() == 1, "wrong argument count")?;
    let action = args[0].as_str();
    require(
        matches!(
            action,
            "--check-usb"
                | "--install-voice-meter"
                | "--restore-stock"
                | "--recover-stock-from-updater"
        ),
        "unknown mode",
    )?;
    let mut api = HidApi::new()?;
    api.set_open_exclusive(true);
    if action != "--recover-stock-from-updater" {
        let app = device(&mut api, USB)?.ok_or("application not found")?;
        identify(&app)?;
        if action == "--check-usb" {
            return Ok(());
        }
        println!("Switching the verified keyboard to update mode.");
        enter(app)?;
    }
    let boot = wait_for(&mut api, UPDATER, 45)?;
    let image: &[u8] = if action == "--install-voice-meter" {
        TRIAL
    } else {
        STOCK
    };
    flash(boot, image)?;
    let app = wait_for(&mut api, USB, 35)?;
    sleep(Duration::from_millis(550));
    identify(&app)?;
    println!(
        "Device rebooted normally. Application SHA256 {}",
        digest(image)
    );
    Ok(())
}

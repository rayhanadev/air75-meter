#!/usr/bin/swift
// NuPhy Air75 V3 ANSI with the 2.0.2.8 sidelight trial. LED outputs only.
import Foundation
import IOKit.hid
import CoreGraphics

func fail(_ s:String) -> Never {
    FileHandle.standardError.write(Data((s+"\n").utf8)); exit(1)
}
let presets:[String:UInt8] = ["red":0x11,"green":0x14,"blue":0x15,"off":0x18,
                             "amber":0x19,"cyan":0x1c,"split":0x1d]
let choice="demo"
let m=IOHIDManagerCreate(kCFAllocatorDefault,0)
let match:[String:Any] = [kIOHIDVendorIDKey:0x07d7,kIOHIDTransportKey:"Bluetooth Low Energy",
                         kIOHIDPrimaryUsagePageKey:1,kIOHIDPrimaryUsageKey:6]
IOHIDManagerSetDeviceMatching(m, match as CFDictionary)
let devices = (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> ?? []).filter {
    let name=IOHIDDeviceGetProperty($0,kIOHIDProductKey as CFString) as? String ?? ""
    return ["Air75 V3-1","Air75 V3-2","Air75 V3-3"].contains(name)
}
guard devices.count==1, let d=devices.first else { fail("Connect one Air75 V3 by Bluetooth. No reports sent.") }
let name=IOHIDDeviceGetProperty(d,kIOHIDProductKey as CFString) as? String ?? "Air75 V3"
let items=(IOHIDDeviceCopyMatchingElements(d,nil,0) as? [IOHIDElement] ?? []).filter {
    IOHIDElementGetType($0)==kIOHIDElementTypeOutput && IOHIDElementGetReportID($0)==6 &&
    IOHIDElementGetUsagePage($0)==8 && (1...5).contains(IOHIDElementGetUsage($0))
}
guard Set(items.map{IOHIDElementGetUsage($0)}) == Set<UInt32>([1,2,3,4,5]) else {
    fail("The LED output descriptor is different. No reports sent.")
}
guard IOHIDDeviceOpen(d,0)==kIOReturnSuccess else {fail("Cannot open the Bluetooth keyboard.")}
func caps() -> Bool { CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift) }
func raw() -> UInt8? {
    var a:[UInt8]=[6,0];var n=2
    let result=IOHIDDeviceGetReport(d,kIOHIDReportTypeOutput,6,&a,&n)
    if result==kIOReturnSuccess && n==2 && a[0]==6 { return a[1] }
    return nil
}
func cached() -> UInt8? {
    var report:UInt8=0
    for item in items {
        let ptr=UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity:1)
        defer {ptr.deallocate()}
        if IOHIDDeviceGetValue(d,item,ptr) != kIOReturnSuccess {return nil}
        if IOHIDValueGetIntegerValue(ptr.pointee.takeUnretainedValue()) != 0 {
            report |= 1 << (IOHIDElementGetUsage(item)-1)
        }
    }
    return report
}
func writeLED(_ byte:UInt8) -> Bool {
    let data:[UInt8]=[6,byte]
    let code=IOHIDDeviceSetReport(d,kIOHIDReportTypeOutput,6,data,data.count)
    if code != kIOReturnSuccess {print(String(format:"I/O error 0x%08x",code))}
    return code==kIOReturnSuccess
}
func describe(_ byte:UInt8?) -> String { byte.map {String(format:"%02X",$0)} ?? "unavailable" }
let initialRaw=raw(), initialCached=cached()
print("\(name) BLE report 6 • raw \(describe(initialRaw)) • cached \(describe(initialCached)) • Caps Lock \(caps())")
if choice=="check" { IOHIDDeviceClose(d,0); exit(0) }
guard let initial=initialRaw ?? initialCached, initial<32 else { fail("Couldn't read the original indicators. No reports sent.") }
guard choice=="restore" || (!caps() && initial & 2==0 && !presets.values.contains(initial)) else {
    fail("Turn off Caps Lock or release an earlier trial with restore first.")
}
let baseline:UInt8 = choice=="restore" && presets.values.contains(initial) ? 0 : initial & 0xfd
func restore() -> Bool {
    for _ in 0..<3 {
        let v:UInt8=baseline | (caps() ? 2 : 0)
        if writeLED(v) {
            usleep(170000)
            let a=raw(), b=cached()
            print("Restored output \(describe(v)) • raw \(describe(a)) • cached \(describe(b))")
            if a==v || (a==nil && b==v) {return true}
        }
    }
    return false
}
var interrupted: Int32=0
func stopTrial(_ sig:Int32) { interrupted=1 }
for sig in [SIGINT,SIGTERM,SIGHUP] { signal(sig,stopTrial) }

func packed(_ n:Int)->UInt8 {precondition((0...111).contains(n)); return UInt8(((16+n)&126)<<1 | (n&1))}
func send(_ numbers:[Int], _ ms:UInt32) -> Bool {
    if interrupted != 0 || caps() {return false}
    for n in numbers {if !writeLED(packed(n)) {return false}}
    usleep(ms*1000)
    return true
}
func demo()->Bool {
    print("Single pixel up on the left, down on the right.");fflush(stdout)
    for p in (0...9).reversed() { if !send([111,p+10],180){return false} }
    for p in 10...19 { if !send([111,p+10],180){return false} }
    for (l,r) in [(2,8),(8,2),(10,0),(0,10),(10,10)] {
        print("Stereo",l,r);fflush(stdout)
        if !send(l==10 && r<10 ? [111,r] : [l==10 ? 110 : 11*l+r],1800){return false}
    }
    for _ in 0...2 { for v in Array(0...10)+Array((1...9).reversed()) {
        if !send(v==10 ? [111,0] : [10+10*v],60){return false}
    }}
    return true
}
let success=demo()
let restored=restore()
IOHIDDeviceClose(d,0)
if !success || !restored {fail("Incomplete test or restore")}

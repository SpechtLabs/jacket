import Darwin
import Foundation
import IOKit
import IOKit.usb
import IOKit.usb.IOUSBLib

/// What macOS knows about the disk behind a volume and the way to it. All of it comes from the I/O Registry, which any
/// program may read; the iPod isn't asked anything.
public struct DiskRegistry: Sendable, Hashable, Codable {
    public struct USB: Sendable, Hashable, Codable {
        public var vendorID: Int, productID: Int
        public var serialNumber: String?
        /// Bits per second the link was set up with.
        public var linkSpeed: Int?
        /// Milliamperes the port has for the device, and what the device is expected to draw.
        public var available: Int?, allocated: Int?
        public var powerWasRefused = false
        /// Names of the hubs between the Mac and the iPod.
        public var hubs: [String] = []
        public init(vendorID: Int, productID: Int, serialNumber: String? = nil, linkSpeed: Int? = nil, available: Int? = nil, allocated: Int? = nil, hubs: [String] = []) {
            self.vendorID = vendorID; self.productID = productID; self.serialNumber = serialNumber; self.linkSpeed = linkSpeed
            self.available = available; self.allocated = allocated; self.hubs = hubs
        }
    }
    public struct Partition: Sendable, Hashable, Codable {
        public var name: String, content: String, start: Int64, size: Int64
        public init(name: String, content: String, start: Int64, size: Int64) { self.name = name; self.content = content; self.start = start; self.size = size }
    }
    /// Counted by macOS since the disk was connected.
    public struct Counters: Sendable, Hashable, Codable {
        public var bytesRead = 0, bytesWritten = 0, reads = 0, readErrors = 0, writeErrors = 0, readRetries = 0, writeRetries = 0
        /// Nanoseconds.
        public var readTime = 0
        public init() {}
        /// What was added since `earlier`.
        public func since(_ earlier: Counters) -> Counters {
            var d = Counters()
            for k in [\Counters.bytesRead, \.bytesWritten, \.reads, \.readErrors, \.writeErrors, \.readRetries, \.writeRetries, \.readTime] { d[keyPath: k] = max(0, self[keyPath: k] - earlier[keyPath: k]) }
            return d
        }
    }

    public var usb: USB?
    public var size: Int64, sectorSize: Int
    /// Content of the whole disk: its partition scheme.
    public var scheme: String
    public var partitions: [Partition]
    /// Where the volume begins on the disk.
    public var volumeStart: Int64
    public var counters: Counters?
    /// Vendor, product and revision, as the iPod gave them when it was connected.
    public var inquiry: String?
    /// "Solid State" or "Rotational", if the disk says so.
    public var medium: String?
    /// Whether macOS can ask this disk for SMART values.
    public var offersSMART: Bool
    public init(usb: USB?, size: Int64, sectorSize: Int, scheme: String, partitions: [Partition], volumeStart: Int64 = 0, counters: Counters? = nil, inquiry: String? = nil, medium: String? = nil, offersSMART: Bool = false) {
        self.usb = usb; self.size = size; self.sectorSize = sectorSize; self.scheme = scheme; self.partitions = partitions; self.volumeStart = volumeStart
        self.counters = counters; self.inquiry = inquiry; self.medium = medium; self.offersSMART = offersSMART
    }

    /// The device name of the disk a folder is on, such as "disk4s2". Nil for network volumes.
    static func bsdName(of volume: URL) -> String? {
        var fs = statfs()
        guard statfs(volume.path, &fs) == 0 else { return nil }
        let source = withUnsafeBytes(of: fs.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return source.hasPrefix("/dev/") ? String(source.dropFirst(5)) : nil
    }

    /// Nil if the volume isn't on a disk macOS knows, such as a network drive.
    public init?(behind volume: URL) {
        guard let name = Self.bsdName(of: volume), let media = Entry(bsdName: name) else { return nil }
        self.init(media)
    }

    private init?(_ media: Entry) {
        volumeStart = Int64(media.int("Base") ?? 0)
        var whole: Entry?, usb: USB?, counters: Counters?, inquiry: String?, medium: String?, smart = false
        for e in sequence(first: media, next: \.parent) {
            if whole == nil, e.conforms("IOMedia"), e.bool("Whole") == true { whole = e }
            if whole == nil { continue }
            if counters == nil, e.conforms("IOBlockStorageDriver") { counters = Self.counters(e) }
            if e.bool("SMART Capable") == true || e.bool("NVMe SMART Capable") == true { smart = true }
            if let d = e.property("Device Characteristics") as? [String: Any] {
                medium = medium ?? d["Medium Type"] as? String
                let parts = ["Vendor Name", "Product Name", "Product Revision Level"].compactMap { (d[$0] as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if inquiry == nil, !parts.isEmpty { inquiry = parts.joined(separator: " ") }
            }
            if e.conforms("IOUSBHostDevice"), let vendor = e.int("idVendor"), let product = e.int("idProduct") {
                if usb == nil {
                    usb = USB(vendorID: vendor, productID: product, serialNumber: e.string("USB Serial Number") ?? e.string("kUSBSerialNumberString"),
                              linkSpeed: e.int("UsbLinkSpeed"), available: USBQuestion(e.service)?.power, allocated: e.int("UsbPowerSinkAllocation"))
                    usb?.powerWasRefused = (e.int("kUSBFailedRequestedPower") ?? 0) > 0
                } else if e.int("bDeviceClass") == 9 {
                    usb?.hubs.append(e.string("USB Product Name") ?? e.string("kUSBProductString") ?? "a hub without a name")
                }
            }
        }
        guard let whole else { return nil }
        size = Int64(whole.int("Size") ?? 0)
        sectorSize = whole.int("Preferred Block Size") ?? 0
        scheme = whole.string("Content") ?? ""
        partitions = whole.descendants.filter { $0.conforms("IOMedia") && $0.bool("Whole") == false }
            .map { Partition(name: $0.name, content: $0.string("Content") ?? "", start: Int64($0.int("Base") ?? 0), size: Int64($0.int("Size") ?? 0)) }.sorted { $0.start < $1.start }
        self.usb = usb; self.counters = counters; self.inquiry = inquiry; self.medium = medium; offersSMART = smart
    }

    private static func counters(_ driver: Entry) -> Counters? {
        guard let s = driver.property("Statistics") as? [String: Any] else { return nil }
        func n(_ key: String) -> Int { s[key] as? Int ?? 0 }
        var c = Counters()
        c.bytesRead = n("Bytes (Read)"); c.bytesWritten = n("Bytes (Write)"); c.reads = n("Operations (Read)"); c.readTime = n("Total Time (Read)")
        c.readErrors = n("Errors (Read)"); c.writeErrors = n("Errors (Write)"); c.readRetries = n("Retries (Read)"); c.writeRetries = n("Retries (Write)")
        return c
    }

    /// Asks the iPod for its description of itself with the USB request 0x40, as libgpod and others do. The request only
    /// reads, uses the control channel next to the disk's traffic, and needs neither rights nor the device to itself.
    public static func readSysInfo(behind volume: URL) throws(SysInfoFailure) -> SysInfo {
        guard let name = bsdName(of: volume), let media = Entry(bsdName: name) else { throw SysInfoFailure("the volume isn't on a disk of its own") }
        guard let device = sequence(first: media, next: \.parent).first(where: { $0.conforms("IOUSBHostDevice") }) else { throw SysInfoFailure("the volume isn't on a USB device") }
        // Other makers may use this number for anything, so only an iPod gets the request.
        guard device.int("idVendor") == 0x05AC, let product = device.int("idProduct"), (0x1201...0x1267).contains(product) else { throw SysInfoFailure("jacket sends its question only to iPods with a dock connector and their successors, and this device isn't one") }
        guard let question = USBQuestion(device.service) else { throw SysInfoFailure("macOS didn't give access to the USB device") }
        let info = try SysInfoPages.collect { page throws(SysInfoFailure) in try question.vendorRead(request: 0x40, value: 2, index: UInt16(page), length: SysInfoPages.pageSize) }
        if let serial = info["SerialNumber"], let id = device.id { SerialNumbers.shared.keep(serial, for: id) }
        return info
    }

    /// Apple's serial number, from the iPod itself. Waits for at most `limit` seconds and asks once per connection, so it
    /// can be called whenever the iPod is looked at. Nil if there's no answer. It isn't the USB serial number, which is the FireWire GUID.
    public static func serialNumber(behind volume: URL, limit: Double = 1.5) -> String? {
        guard let name = bsdName(of: volume), let media = Entry(bsdName: name),
              let id = sequence(first: media, next: \.parent).first(where: { $0.conforms("IOUSBHostDevice") })?.id else { return nil }
        return SerialNumbers.shared.number(of: id, limit: limit) { (try? readSysInfo(behind: volume))?["SerialNumber"] }
    }
}

/// A node of the I/O Registry.
private final class Entry {
    let service: io_registry_entry_t
    init(_ service: io_registry_entry_t) { self.service = service }
    init?(bsdName: String) {
        guard let match = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { return nil }
    }
    deinit { IOObjectRelease(service) }

    var parent: Entry? {
        var p: io_registry_entry_t = 0
        return IORegistryEntryGetParentEntry(service, kIOServicePlane, &p) == KERN_SUCCESS ? Entry(p) : nil
    }
    var name: String {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(service, &buffer) == KERN_SUCCESS else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
    /// Different each time a device is plugged in.
    var id: UInt64? { var id: UInt64 = 0; return IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS ? id : nil }
    func conforms(_ type: String) -> Bool { IOObjectConformsTo(service, type) != 0 }
    func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
    func int(_ key: String) -> Int? { property(key) as? Int }
    func bool(_ key: String) -> Bool? { property(key) as? Bool }
    func string(_ key: String) -> String? { (property(key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
    var descendants: [Entry] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(service, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [Entry] = []
        while case let e = IOIteratorNext(iterator), e != 0 { out.append(Entry(e)) }
        return out
    }
}

/// Access to a USB device without opening it, which leaves it with the driver that runs its disk.
/// Apple's IOUSBLib.h: "The device does not have to be open to use this function."
private final class USBQuestion {
    private typealias Interface = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface182>>
    private let device: Interface

    init?(_ service: io_service_t) {
        // The constants are macros in IOKit's headers, which Swift doesn't see.
        let plugInType = CFUUIDGetConstantUUIDWithBytes(nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4, 0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F)
        let clientType = CFUUIDGetConstantUUIDWithBytes(nil, 0x9D, 0xC7, 0xB7, 0x80, 0x9E, 0xC0, 0x11, 0xD4, 0xA5, 0x4F, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)
        let interfaceID = CFUUIDGetConstantUUIDWithBytes(nil, 0x15, 0x2F, 0xC4, 0x96, 0x48, 0x91, 0x11, 0xD5, 0x9D, 0x52, 0x00, 0x0A, 0x27, 0x80, 0x1E, 0x86)
        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?, score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, clientType, plugInType, &plugIn, &score) == KERN_SUCCESS, let plugIn, let functions = plugIn.pointee else { return nil }
        defer { _ = functions.pointee.Release(plugIn) }
        var raw: UnsafeMutableRawPointer?
        _ = withUnsafeMutablePointer(to: &raw) { functions.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(interfaceID), $0) }
        guard let raw else { return nil }
        device = raw.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface182>.self)
    }
    deinit { _ = device.pointee.pointee.Release(device) }

    /// Milliamperes the port can give. IOKit counts in steps of 2.
    var power: Int? {
        var steps: UInt32 = 0
        return device.pointee.pointee.GetDeviceBusPowerAvailable(device, &steps) == KERN_SUCCESS && steps > 0 ? Int(steps) * 2 : nil
    }

    func vendorRead(request: UInt8, value: UInt16, index: UInt16, length: Int) throws(SysInfoFailure) -> Data {
        var data = Data(count: length)
        let (result, done) = data.withUnsafeMutableBytes { buffer -> (IOReturn, Int) in
            // 0xC0: from the device, vendor request, to the device itself.
            var r = IOUSBDevRequestTO(bmRequestType: 0xC0, bRequest: request, wValue: value, wIndex: index, wLength: UInt16(length), pData: buffer.baseAddress, wLenDone: 0,
                                      noDataTimeout: 2000, completionTimeout: 4000)
            let result = device.pointee.pointee.DeviceRequestTO(device, &r)
            return (result, Int(r.wLenDone))
        }
        guard result == KERN_SUCCESS else { throw SysInfoFailure("the iPod didn't accept the request (0x\(String(UInt32(bitPattern: result), radix: 16)))") }
        return data.prefix(done)
    }
}

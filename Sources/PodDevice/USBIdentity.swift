import Darwin
import Foundation
import IOKit

/// What the USB device says about itself. Read from the I/O Registry, which needs no special rights.
public struct USBIdentity: Sendable, Hashable, Codable {
    public let vendorID: Int, productID: Int
    public let serialNumber: String?

    public static let apple = 0x05AC
    /// The product number shared by every iPod classic.
    public static let classicProduct = 0x1261

    var isApple: Bool { vendorID == Self.apple }
    public var isIPod: Bool { vendorID == Self.apple && (0x1201...0x1267).contains(productID) }
    public var isClassic: Bool { vendorID == Self.apple && productID == Self.classicProduct }

    /// The USB device a mounted disk hangs on, or nil for disk images, network volumes and internal disks.
    static func behind(bsdName: String) -> USBIdentity? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        while entry != 0 {
            // The first USB device going up is the one with the disk in it. Hubs are further up and must not count.
            if IOObjectConformsTo(entry, "IOUSBHostDevice") != 0 || IOObjectConformsTo(entry, "IOUSBDevice") != 0 {
                defer { IOObjectRelease(entry) }
                return USBIdentity(entry: entry)
            }
            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = result == KERN_SUCCESS ? parent : 0
        }
        return nil
    }

    /// iPods on the USB bus, with or without a mounted disk.
    public static func attachedIPods() -> [USBIdentity] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [USBIdentity] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let id = USBIdentity(entry: entry), id.isIPod { out.append(id) }
        }
        return out
    }

    private init?(entry: io_registry_entry_t) {
        func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        guard let vendor = property("idVendor") as? Int, let product = property("idProduct") as? Int else { return nil }
        vendorID = vendor
        productID = product
        serialNumber = (property("USB Serial Number") ?? property("kUSBSerialNumberString")) as? String
    }

    init(vendorID: Int, productID: Int, serialNumber: String?) { self.vendorID = vendorID; self.productID = productID; self.serialNumber = serialNumber }
}

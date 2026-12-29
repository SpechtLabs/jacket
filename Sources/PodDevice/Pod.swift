import Darwin
import Foundation
import PodDB

/// Where things are on an iPod.
public struct PodLayout: Sendable, Hashable {
    public let volume: URL
    public init(volume: URL) { self.volume = volume }

    public var control: URL { volume.appending(path: "iPod_Control", directoryHint: .isDirectory) }
    public var itunes: URL { control.appending(path: "iTunes", directoryHint: .isDirectory) }
    public var music: URL { control.appending(path: "Music", directoryHint: .isDirectory) }
    public var artwork: URL { control.appending(path: "Artwork", directoryHint: .isDirectory) }
    public var device: URL { control.appending(path: "Device", directoryHint: .isDirectory) }
    /// jacket's own record and journal.
    public var jacket: URL { control.appending(path: "jacket", directoryHint: .isDirectory) }
    public var database: URL { itunes.appending(path: "iTunesDB") }
    public var artworkDatabase: URL { artwork.appending(path: "ArtworkDB") }
    public var playCounts: URL { itunes.appending(path: "Play Counts") }

    /// A file named in a database. Nil if the path tries to leave the iPod's music folder.
    public func file(_ relativePath: String) -> URL? {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].lowercased() == "ipod_control", parts[1].lowercased() == "music",
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("\0") }) else { return nil }
        return volume.appending(path: relativePath)
    }
}

/// A mounted iPod, or a folder or disk image laid out like one.
public struct Pod: Sendable, Hashable, Identifiable {
    public enum GUIDSource: String, Sendable, Codable { case usb, sysInfoExtended, sysInfo }
    public enum Filesystem: String, Sendable, Codable { case hfsPlus, fat32, other }

    public let layout: PodLayout
    public let guid: FireWireGUID?
    public let guidSource: GUIDSource?
    public let usb: USBIdentity?
    /// Order number without its first letter, such as "C293", if the iPod has it on file.
    public let modelNumber: String?
    public let firmwareVersion: String?
    public let volumeName: String
    public let filesystem: Filesystem
    public let isReadOnly: Bool
    public let capacity: Int64
    public let freeSpace: Int64
    /// The disk has no `iPod_Control` folder, as after erasing or restoring. ``WriteAccess/initializing(_:named:)`` can make it.
    public let isBlank: Bool

    public var id: String { guid?.description ?? layout.volume.path }

    /// Which iPod it is, from the USB product number and what's on file about it.
    public let model: PodModel

    public var modelName: String { model.name }

    /// Looks at one volume or folder. Without an `iPod_Control` folder it's only accepted if the USB device says it's an iPod classic.
    /// Changes nothing.
    public init?(at volume: URL) { self.init(at: volume, usb: USBIdentity.behind(bsdName:)) }

    /// `usb` finds the device a disk hangs on.
    init?(at volume: URL, usb identify: (String) -> USBIdentity?) {
        let volume = volume.standardizedFileURL
        layout = PodLayout(volume: volume)
        var fs = statfs()
        guard statfs(volume.path, &fs) == 0 else { return nil }
        func text<T>(_ field: T) -> String { withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        let mountPoint = text(fs.f_mntonname), source = text(fs.f_mntfromname)
        let isWholeVolume = URL(filePath: mountPoint).standardizedFileURL.path == volume.path || mountPoint == volume.resolvingSymlinksInPath().path
        usb = isWholeVolume && source.hasPrefix("/dev/") ? identify(String(source.dropFirst(5))) : nil
        var isFolder: ObjCBool = false
        let hasControl = FileManager.default.fileExists(atPath: layout.control.path, isDirectory: &isFolder)
        if hasControl {
            guard isFolder.boolValue else { return nil }
            isBlank = false
        } else {
            // A disk that jacket isn't allowed to read must not pass for an empty one, so its root has to be listed.
            guard usb?.isClassic == true, let names = try? FileManager.default.contentsOfDirectory(atPath: volume.path),
                  !names.contains(where: { $0.lowercased() == "ipod_control" }) else { return nil }
            isBlank = true
        }
        filesystem = switch text(fs.f_fstypename) { case "hfs": .hfsPlus; case "msdos": .fat32; default: .other }
        isReadOnly = fs.f_flags & UInt32(MNT_RDONLY) != 0
        capacity = Int64(fs.f_blocks) * Int64(fs.f_bsize)
        freeSpace = Int64(fs.f_bavail) * Int64(fs.f_bsize)
        volumeName = volume.lastPathComponent

        let info = Self.sysInfo(layout.device.appending(path: "SysInfo"))
        let extended = (try? String(contentsOf: layout.device.appending(path: "SysInfoExtended"), encoding: .utf8)) ?? ""
        if let usb {
            // On a real iPod only the device itself is believed: a copied SysInfo would give a signature it rejects.
            guid = usb.isIPod ? usb.serialNumber.flatMap(FireWireGUID.init) : nil
            guidSource = guid == nil ? nil : .usb
        } else if let g = Self.value("FireWireGUID", in: extended).flatMap(FireWireGUID.init) {
            guid = g; guidSource = .sysInfoExtended
        } else if let g = info["FirewireGuid"].flatMap(FireWireGUID.init) {
            guid = g; guidSource = .sysInfo
        } else { guid = nil; guidSource = nil }

        let order = info["ModelNumStr"] ?? Self.value("ModelNumStr", in: extended)
        modelNumber = order.flatMap(PodModel.shortened(orderNumber:))
        model = PodModel.identify(usbProduct: usb.map { $0.isIPod ? $0.productID : 0 }, orderNumber: order,
                                  serialNumber: Self.value("SerialNumber", in: extended) ?? info["pszSerialNumber"])
        firmwareVersion = Self.value("VisibleBuildID", in: extended)
            ?? info["visibleBuildID"].flatMap { v in v.firstIndex(of: "(").map { String(v[v.index(after: $0)...].prefix { $0 != ")" }) } }
    }

    /// Current free space; the property is a snapshot from when the iPod was found.
    public func currentFreeSpace() -> Int64 {
        var fs = statfs()
        return statfs(layout.volume.path, &fs) == 0 ? Int64(fs.f_bavail) * Int64(fs.f_bsize) : 0
    }

    private static func sysInfo(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            out[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    /// The first string value of a key. These files aren't always valid property lists, so they aren't parsed as such.
    private static func value(_ key: String, in plist: String) -> String? {
        guard let k = plist.range(of: "<key>\(key)</key>"), let open = plist.range(of: "<string>", range: k.upperBound..<plist.endIndex),
              plist[k.upperBound..<open.lowerBound].allSatisfy(\.isWhitespace),
              let close = plist.range(of: "</string>", range: open.upperBound..<plist.endIndex) else { return nil }
        return String(plist[open.upperBound..<close.lowerBound])
    }
}

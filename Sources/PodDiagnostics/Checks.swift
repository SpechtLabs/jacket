import Foundation
import PodDevice

/// Limits, each with its origin. Nothing here comes from Apple unless it says so.
enum Limits {
    static let own = "jacket's own judgement"
    static let reallocated = "Google, “Failure Trends in a Large Disk Drive Population” (2007): after the first reallocated sector a drive was 14 times as likely to fail within 60 days. Those were large drives in servers."
    /// More than this many reallocated sectors.
    static let manyReallocated = 10
    /// Days between two readings before growth counts.
    static let growthDays = 3.0
    static let repairer = "a rule of thumb of MRG Studio, who repair iPods: more than 10. Not Apple's"
    /// How far the disk may be from the size on the box. Real 80, 120 and 160 GB disks are within a thousandth.
    static let sizeTolerance = 0.03
    /// Half a turn at 4,200 rpm, the speed of 1.8-inch disks, takes 7 ms. A disk with moving parts can't average less than that.
    static let flashJump = 0.003
    static let batteryShare = 0.8
    static let millivolts = 3300...4700
    /// The slowest plausible average of a healthy disk over USB 2.
    static let slowDisk = 8e6
    /// USB 2 can't carry more than 60 MB/s, so anything faster came out of the Mac's memory.
    static let usb2 = 60e6
}

private enum Origin {
    static let live = "The iPod itself, over USB (SysInfoExtended)"
    static let stored = "iPod_Control/Device/SysInfoExtended on the iPod"
    static let text = "iPod_Control/Device/SysInfo on the iPod"
    static let registry = "macOS, I/O Registry"
    static let fileSystem = "macOS, file system"
    static let database = "iPod_Control/iTunes/iTunesDB"
    static let typed = "Typed in from the iPod's diagnostic mode"
    static let test = "jacket's read test"
}

extension Report {
    /// Turns facts into findings. Does nothing but compute, so the same facts always give the same report.
    public init(_ f: Facts) {
        let model = f.model
        self.init(date: f.date, name: model.name + (model.generation == .unknown ? ", model not known" : ", " + (model.colour?.name ?? "colour not known")), groups: [
            .init(kind: .identity, findings: Self.identity(f)), .init(kind: .connection, findings: Self.connection(f)), .init(kind: .disk, findings: Self.disk(f)),
            .init(kind: .smart, findings: Self.smart(f)), .init(kind: .battery, findings: Self.battery(f)), .init(kind: .music, findings: Self.music(f)),
        ], readTest: f.readTest, readings: f.readings, secrets: [f.serial, f.guid, f.registry?.usb?.serialNumber, f.volumePath].compactMap(\.self))
    }

    // MARK: Identity

    private static func identity(_ f: Facts) -> [Finding] {
        var out: [Finding] = []
        let source = f.sysInfo.value != nil ? Origin.live : f.storedSysInfo != nil ? Origin.stored : Origin.text
        let why = f.sysInfo.reason.map { "The iPod couldn't be asked: \($0)." } ?? "The iPod's answer doesn't contain it."

        let m = f.model
        let about = m.family == .shuffle ? "" : " Settings > About on the iPod shows"
        let family = f.info?.number("UpdaterFamilyID")
        let how: String = switch m.source {
        case .orderNumber: "iPod_Control/Device on the iPod, order number\(f.order.map { " " + $0 } ?? "")"
        case .serialNumber: "\(source), end of the serial number"
        case .usb, .none: (f.usbProduct.map { "\(Origin.registry), USB product number 0x\(String($0, radix: 16))" } ?? source) + (family.map { "; \(source), updater family \($0)" } ?? "")
        }
        if m.generation == .unknown {
            out.append(.init("identity.model", "Model", nil, .notAvailable, source: how, "\(why)\(about.isEmpty ? "" : about + " the model; press the centre button for more screens.")"))
        } else {
            let open = m.source == .usb || m.source == .none
            out.append(.init("identity.model", "Model", m.name, .fact, source: how, open ? "More can't be told: the USB product number is the same for several models." : "As it was sold. A changed disk or front doesn't show here."))
        }
        if m.generation != .unknown {
            let gate = "jacket's check before writing", limits = "The guides and limits here were made for the classic."
            if let c = m.generation.capabilities {
                if c.isExperimental { out.append(.init("identity.sync", "Syncing with jacket", "experimental", .fact, source: gate, "Nobody has tried jacket on a real iPod of this model yet, only on disk images. It asks you before the first sync. \(limits)")) }
            } else { out.append(.init("identity.sync", "Syncing with jacket", "not possible", .fact, source: gate, "\(m.generation.refusal) It can still read what follows. \(limits)")) }
        }
        if let c = m.colour { out.append(.init("identity.colour", "Colour", c.name, .fact, source: how, "The colour it was sold in.")) }
        else if m.generation != .unknown { out.append(.init("identity.colour", "Colour", nil, .notAvailable, source: how, "Only the order number and the end of the serial number give it away, and they're missing or say different things. You can pick it on the iPod's page.")) }
        // Judged separately, because a model that's in doubt is left open above.
        if let a = f.order.flatMap(PodModel.init(orderNumber:)), let b = f.serial.flatMap(PodModel.init(serialNumber:)), a.disagrees(with: b) {
            func text(_ m: PodModel) -> String { m.name + (m.colour.map { ", " + $0.name } ?? "") }
            out.append(.init("identity.mismatch", "Serial number and model file", "\(text(b)) against \(text(a))", .look, source: "\(source); \(Origin.text)",
                             "The two name different models. The logic board or the disk may come from another iPod, or a program wrote the wrong model file."))
        }
        if let s = f.serial {
            out.append(.init("identity.serial", "Serial number", s, .fact, source: source, "Compare it with the engraving on the back. If they differ, the back or the logic board was replaced.", isPrivate: true))
            if m.family == .classic, let made = Classic.made(serial: s) {
                out.append(.init("identity.made", "Made", "week \(made.week) of \(made.year)", .fact, source: "Third to fifth character of the serial number", "How Apple built serial numbers then isn't officially documented. If the battery is the original one, it's as old as this."))
            }
        } else {
            out.append(.init("identity.serial", "Serial number", nil, .notAvailable, source: source, "\(why) It's engraved on the back.\(about.isEmpty ? "" : about + " it, too.")"))
        }
        let isSigned = m.generation.capabilities?.signature != PodCapabilities.Signature.none
        if let g = f.guid {
            out.append(.init("identity.guid", "FireWire GUID", g, .fact, source: f.registry?.usb != nil ? "\(Origin.registry), USB serial number" : "\(Origin.stored) or SysInfo", isSigned ? "The number the music database is signed for." : "The number by which jacket tells this iPod from others.", isPrivate: true))
            let stored = (f.storedSysInfo?["FireWireGUID"] ?? f.sysInfoText["FirewireGuid"])?.uppercased().replacingOccurrences(of: "0X", with: "")
            if f.registry?.usb != nil, let stored, stored != g.uppercased() {
                out.append(.init("identity.guid.stored", "GUID on the disk", "belongs to another iPod", .look, source: "\(Origin.stored) or SysInfo", "The disk, or its contents, come from a different iPod. jacket uses the number of the device, so that does no harm."))
            }
        } else { out.append(.init("identity.guid", "FireWire GUID", nil, .notAvailable, source: Origin.registry, "Without it jacket can't \(isSigned ? "sign a music database" : "write to the iPod"). Plug the iPod in directly, without a hub.")) }

        let version = f.info?["VisibleBuildID"] ?? f.sysInfoText["visibleBuildID"].flatMap { v in v.firstIndex(of: "(").map { String(v[v.index(after: $0)...].prefix { $0 != ")" }) } }
        let last = m.family == .classic || m.family == .unknown ? " The last ones for the classic were 1.1.2 (2007), 2.0.1 (2008), and 2.0.4 or 2.0.5 (2009)." : ""
        let list = "Apple's list for iTunes and Finder (\(ClassicFirmware.listAddress)), as of \(ClassicFirmware.checked)"
        if let v = version {
            let build = f.info?["BuildID"].map { ", build \($0)" } ?? ""
            if let family, let newest = ClassicFirmware.newest[family] {
                if ClassicFirmware.isOlder(v, than: newest) {
                    out.append(.init("identity.firmware", "Firmware", v + build, .fact, source: source, "\(newest) is the newest for this iPod. Finder may offer it as an update. Never choose Restore, which erases the iPod.", basis: list))
                } else {
                    let twin = family == 35 ? " There's a 2.0.5 as well, but only for a later version of the hardware." : ""
                    out.append(.init("identity.firmware", "Firmware", v + build, .fine, source: source, "That's the newest for this iPod.\(twin)", basis: list))
                }
            } else {
                out.append(.init("identity.firmware", "Firmware", v + build, .fact, source: source, last.isEmpty ? "jacket only knows the newest versions for the classic." : "Whether it's the newest can't be told, because the kind of hardware isn't known.\(last)", basis: last.isEmpty ? nil : list))
            }
        } else {
            out.append(.init("identity.firmware", "Firmware", nil, .notAvailable, source: source, "\(why)\(about.isEmpty ? "" : about + " it.")\(last)", basis: last.isEmpty ? nil : list))
        }
        if let family { out.append(.init("identity.hardware", "Hardware", "updater family \(family)", .fact, source: source, "The number by which Apple tells kinds of hardware apart when it picks a firmware. The classic doesn't give the name of its logic board.")) }
        else { out.append(.init("identity.hardware", "Hardware", nil, .notAvailable, source: source, why)) }
        if let ram = f.info?.number("RAM") {
            out.append(.init("identity.memory", "Memory", "\(ram) MB", .fact, source: source, f.info?.number("MaxTracks").map { "The firmware says it takes up to \(Format.number($0)) songs." } ?? "What the firmware has to work with."))
        }
        if let live = f.sysInfo.value {
            if live.flag("CorruptDataPartition") == true { out.append(.init("identity.partition", "The iPod's own check", "says its data partition is damaged", .problem, source: Origin.live, "Copy what you need off the iPod, then check the disk.")) }
            else if live.flag("CorruptDataPartition") == false { out.append(.init("identity.partition", "The iPod's own check", "data partition is in order", .fine, source: Origin.live, "The firmware sets a flag when it can't use its data partition. It isn't set.")) }
            if live.flag("ForcedDiskMode") == true { out.append(.init("identity.diskmode", "Disk mode", "forced", .fact, source: Origin.live, "Somebody started the iPod in disk mode. Menu and the centre button restart it.")) }
            if live.isCutOff { out.append(.init("identity.cutoff", "The iPod's answer", "ended early", .look, source: Origin.live, "Some values may be missing above. Another cable or port may help.")) }
        }
        if f.hasRockbox { out.append(.init("identity.rockbox", "Rockbox", "is installed", .fact, source: "The folder .rockbox on the iPod", "Another operating system next to Apple's, or its leftovers. Its own menus show battery and disk values too.")) }
        return out
    }

    // MARK: Connection

    private static func connection(_ f: Facts) -> [Finding] {
        guard let r = f.registry else { return [.init("connection.usb", "USB", nil, .notAvailable, source: Origin.registry, "macOS has no entry for the disk behind this volume.")] }
        guard let usb = r.usb else { return [.init("connection.usb", "USB", nil, .notAvailable, source: Origin.registry, "This volume isn't on a USB device. It's a folder, a disk image or an internal disk.")] }
        var out: [Finding] = []
        switch usb.linkSpeed {
        case let s? where s >= 480_000_000: out.append(.init("connection.speed", "Speed", "\(s / 1_000_000) Mbit/s", .fine, source: Origin.registry, "USB 2.0 High Speed, the fastest an iPod classic can do."))
        case let s? where ![.classic, .unknown].contains(f.model.family): out.append(.init("connection.speed", "Speed", "\(s / 1_000_000) Mbit/s", .fact, source: Origin.registry, "jacket doesn't know what this iPod can do. If it seems slow, try another cable."))
        case let s?: out.append(.init("connection.speed", "Speed", "\(s / 1_000_000) Mbit/s", .problem, source: Origin.registry, "An iPod classic can do 480. At this speed a sync takes days. It's usually the cable, a dirty dock connector or a hub: try another one.", basis: "USB 2.0; every iPod classic supports High Speed"))
        case nil: out.append(.init("connection.speed", "Speed", nil, .notAvailable, source: Origin.registry, "macOS doesn't say how fast the link is."))
        }
        out.append(usb.hubs.isEmpty ? .init("connection.hub", "Hub", "none", .fine, source: Origin.registry, "The iPod is connected to the Mac directly.")
            : .init("connection.hub", "Hub", usb.hubs.joined(separator: ", "), .look, source: Origin.registry, "It may work without trouble. If the iPod disconnects or reads fail, plug it in directly first, before you blame the disk.", basis: Limits.own))
        if usb.powerWasRefused { out.append(.init("connection.power", "Power", "less than the iPod asked for", .look, source: Origin.registry, "The port couldn't give it all. The disk may stop under load. Use another port, without a hub.")) }
        else if let mA = usb.allocated ?? usb.available {
            out.append(.init("connection.power", "Power", "\(mA) mA\(usb.allocated == nil ? " available" : "")", mA >= 500 ? .fine : .look, source: usb.allocated == nil ? "macOS, IOUSBLib" : Origin.registry,
                             mA >= 500 ? "What macOS sets aside for the iPod on this port, not a measurement." : "A USB 2 port gives 500. The disk may stop under load, and the battery charges slowly or not at all.", basis: mA >= 500 ? nil : "USB 2.0: 500 mA for a device that asks for it"))
        } else { out.append(.init("connection.power", "Power", nil, .notAvailable, source: Origin.registry, "macOS doesn't say how much current the port gives.")) }
        if let c = r.counters {
            let bad = c.readErrors + c.writeErrors, retries = c.readRetries + c.writeRetries
            let value = "\(Format.count(bad, "error")), \(Format.count(retries, "retry", "retries"))"
            let since = "in \(Format.size(c.bytesRead)) read since it was plugged in"
            out.append(bad > 0 ? .init("connection.errors", "Transfer errors", value, .problem, source: "\(Origin.registry), counters of the disk driver", "macOS failed to read or write \(since). Try another cable and port. If errors stay, it's the disk.", basis: "any error; a sound disk has none")
                : retries > 0 ? .init("connection.errors", "Transfer errors", value, .look, source: "\(Origin.registry), counters of the disk driver", "macOS had to ask again \(since). Try another cable and port.", basis: Limits.own)
                : .init("connection.errors", "Transfer errors", "none", .fine, source: "\(Origin.registry), counters of the disk driver", "None \(since). The counters start at zero with every connection."))
        } else { out.append(.init("connection.errors", "Transfer errors", nil, .notAvailable, source: Origin.registry, "macOS keeps no counters for this disk.")) }
        return out
    }

    // MARK: Disk

    private static func disk(_ f: Facts) -> [Finding] {
        var out: [Finding] = []
        let r = f.registry
        if let r, r.usb != nil {
          if let sold = f.model.family == .unknown ? [80, 120, 160] : Classic.sizes(f.model) {
            let fits = sold.contains { abs(Double(r.size) / (Double($0) * 1e9) - 1) <= Limits.sizeTolerance }
            let was = sold.count == 1 ? "the \(sold[0]) GB it was sold with" : "any size Apple sold (\(sold.dropLast().map(String.init).joined(separator: ", ")) or \(sold.last!) GB)"
            out.append(fits ? .init("disk.size", "Size", Format.size(r.size), .fine, source: Origin.registry, "That matches \(sold.count > 1 ? "a size Apple sold" : was). It doesn't rule out a replacement of the same size.")
                : .init("disk.size", "Size", Format.size(r.size), .look, source: Origin.registry, "That isn't \(was). The disk was replaced, probably by flash memory, or part of it is missing.", basis: "\(Limits.own): more than 3 percent off"))
          } else { out.append(.init("disk.size", "Size", Format.size(r.size), .fact, source: Origin.registry, "jacket only judges the size for the classic.")) }
        } else if let r { out.append(.init("disk.size", "Size", Format.size(r.size), .fact, source: Origin.registry, "The disk behind the volume. It isn't an iPod's.")) }
        else { out.append(.init("disk.size", "Size", nil, .notAvailable, source: Origin.registry, "macOS has no entry for the disk behind this volume.")) }

        out.append(kindOfDisk(f))
        if let r {
            if let who = r.inquiry { out.append(.init("disk.name", "Name", who, .fact, source: "\(Origin.registry), SCSI inquiry", "The iPod answers with its own name, not the disk's maker. HDSpecs in the diagnostic mode shows the real one.")) }
            let schemes = ["Apple_partition_scheme": "Apple partition map", "FDisk_partition_scheme": "MBR partition map", "GUID_partition_scheme": "GUID partition map"]
            if r.usb != nil, !r.partitions.isEmpty {
                out.append(.init("disk.partitions", "Partitions", schemes[r.scheme] ?? r.scheme, .fact, source: Origin.registry, "The iPod keeps its firmware in a small partition in front of the music.",
                                 details: r.partitions.map { p in
                                     // Some partition maps repeat the volume's name, which may be somebody's.
                                     let name = p.name.isEmpty || p.name == f.name ? p.content : p.name
                                     return "\(name): \(Format.size(p.size))" + (name == p.content || p.content.isEmpty ? "" : ", \(p.content)")
                                 }))
            }
            if r.sectorSize > 0 { out.append(.init("disk.sectors", "Sectors", "\(Format.number(r.sectorSize)) bytes", .fact, source: Origin.registry, "The size the iPod reports over USB.")) }
        }
        out.append(f.isReadOnly ? .init("disk.filesystem", "File system", "\(f.fileSystem), read-only", .problem, source: Origin.fileSystem, "macOS doesn't allow changes. It does that when a file system is damaged. Check it with Disk Utility, after you've copied what you need.")
            : .init("disk.filesystem", "File system", f.fileSystem + (f.isJournaled ? ", journaled" : ""), ["HFS+", "FAT32"].contains(f.fileSystem) ? .fine : .look, source: Origin.fileSystem,
                    f.fileSystem == "HFS+" ? "Set up on a Mac." : f.fileSystem == "FAT32" ? "Set up on Windows. It works on a Mac too." : "An iPod only works with HFS+ and FAT32."))
        out.append(.init("disk.free", "Free space", "\(Format.size(f.free)) of \(Format.size(f.capacity))", .fact, source: Origin.fileSystem, "Allocated in blocks of \(Format.size(f.clusterSize))."))
        out.append(.init("disk.check", "File system check", nil, .notChecked, source: "diskutil verifyVolume", "jacket leaves this out, because the check may take the disk away from the Mac while it runs. In Terminal, “diskutil verifyVolume '\(f.volumePath)'” checks without repairing. First Aid in Disk Utility repairs, so copy what you need before you use that."))
        out += readTest(f)
        return out
    }

    /// Hard disk or flash. Hints only: the iPod doesn't tell.
    private static func kindOfDisk(_ f: Facts) -> Finding {
        if f.model.hasFlash { return .init("disk.kind", "Hard disk or flash", "flash memory", .fact, source: "The model", "Every \(f.model.family == .nano ? "iPod nano" : "iPod shuffle") has it.") }
        let medium = f.registry?.medium
        if let t = f.readTest, t.jumps != nil, t.musicBytes < ReadPlan.enoughToTell {
            return .init("disk.kind", "Hard disk or flash", medium, medium == nil ? .notAvailable : .fact, source: medium == nil ? Origin.test : Origin.registry, "The read test can tell from about 1 GB of music upwards. With less, it stays in one corner of the disk, where a hard disk is fast as well.", basis: medium == nil ? Limits.own : nil)
        }
        if let j = f.readTest?.jumps, let speed = f.readTest?.medianSpeed, speed <= Limits.usb2 || f.registry?.usb == nil {
            let basis = "a 1.8-inch disk turns 4,200 times a minute, so half a turn alone takes 7 ms"
            if j.median < Limits.flashJump {
                return .init("disk.kind", "Hard disk or flash", "looks like flash memory", .fact, source: "\(Origin.test), \(j.count) small reads all over the music", "Getting to a new place takes \(Format.milliseconds(j.median)), too fast for a turning disk. That's a hint, not proof. SMART values don't apply to flash.", basis: basis)
            }
            if j.median >= 0.007 {
                return .init("disk.kind", "Hard disk or flash", "looks like a hard disk", .fact, source: "\(Origin.test), \(j.count) small reads all over the music", "Getting to a new place takes \(Format.milliseconds(j.median)), as with a turning disk. That's a hint, not proof.", basis: basis)
            }
            return .init("disk.kind", "Hard disk or flash", "can't be told", .fact, source: "\(Origin.test), \(j.count) small reads all over the music", "Getting to a new place takes \(Format.milliseconds(j.median)), which is between the two.", basis: basis)
        }
        if let medium { return .init("disk.kind", "Hard disk or flash", medium, .fact, source: Origin.registry, "What the device says about itself.") }
        return .init("disk.kind", "Hard disk or flash", nil, .notChecked, source: Origin.test, "The iPod doesn't say. The read test measures how long the disk takes to get somewhere else, which gives it away.")
    }

    private static func readTest(_ f: Facts) -> [Finding] {
        guard let t = f.readTest else {
            return [.init("disk.read", "Read test", nil, .notChecked, source: Origin.test, f.files.isEmpty ? "There are no music files to read." : "Run it to see whether the songs can be read, and how fast. It only reads.")]
        }
        var out: [Finding] = []
        let share = t.musicBytes > 0 ? Double(t.bytesRead) / Double(t.musicBytes) : 0
        let percent = share >= 0.995 ? "all" : String(format: share < 0.1 ? "%.1f percent" : "%.0f percent", share * 100)
        let scope = "\(Format.size(t.bytesRead)), \(percent) of the music, in \(Format.duration(t.seconds))"
        let isBroken = t.ending == .disconnected || t.ending == .noAnswer
        let again = "Repeat the test with another cable and port before you decide anything."
            + (t.uncertainErrors > 0 ? " The \(t.uncertainErrors == 1 ? "error" : "\(t.uncertainErrors) errors") right before the end \(t.uncertainErrors == 1 ? "doesn't" : "don't") count as unreadable songs, because a loose cable looks the same." : "")
        let ending: (String, Finding.State) = switch t.ending {
        case .complete: (share >= 0.995 ? "Every song was read." : "A sample from all over the disk. It can show that a disk is bad, but not that it's good; the full test reads everything.", .fact)
        case .cancelled: ("Cancelled before the end. The rest wasn't checked.", .fact)
        case .disconnected: ("The iPod went away during the test. If nobody pulled the cable and the Mac didn't go to sleep, the disk or the connection gave up. \(again)", .problem)
        case .noAnswer: ("The disk stopped answering, so jacket ended the test. Unplug the iPod, restart it and copy what you need before anything else. \(again)", .problem)
        }
        out.append(.init("disk.read", "Read test", scope, ending.1, source: Origin.test, ending.0))

        let bad = t.unreadableFiles
        out.append(bad.isEmpty ? .init("disk.unreadable", "Unreadable songs", "none", .fine, source: Origin.test, share >= 0.995 ? "Every byte of every song came back." : "None among what was read.")
            : .init("disk.unreadable", "Unreadable songs", Format.count(bad.count, "file"), .problem, source: Origin.test, isBroken ? "The disk didn't give these back, but the test didn't end properly either. Repeat it with another cable and port before you decide anything." : "The disk can't give these back. Save what matters, then plan to replace the disk. Deleting and copying the songs again may move them to a sound place, but it doesn't mend the disk.",
                    basis: "any unreadable file", details: bad.map { p in "\(p): \(t.unreadable.first { $0.path == p }!.reason)" }))
        if !t.short.isEmpty { out.append(.init("disk.short", "Songs that end early", Format.count(t.short.count, "file"), .problem, source: Origin.test, "The file system promises more than it delivers. Check it with diskutil.", details: t.short)) }

        if !t.slow.isEmpty {
            let sure = t.confirmedSlow
            out.append(.init("disk.slow", "Slow spots", Format.count(t.slow.count, "place"), .look, source: Origin.test,
                             "The disk needed several attempts there, or something else kept it busy. \(sure.isEmpty ? "None was slow again when read a second time." : "Of the \(t.slow.count { $0.again != nil }) that were read again, \(sure.count) \(sure.count == 1 ? "was" : "were") slow once more, which speaks for a worn surface.")",
                             basis: "\(Limits.own): 1 MB takes over half a second and 8 times as long as usual",
                             details: t.slow.sorted { $0.seconds > $1.seconds }.prefix(200).map { "\($0.path), \(Format.size($0.offset)) in: \(String(format: "%.1f", $0.seconds)) s\($0.again.map { String(format: ", then %.1f s", $0) } ?? "")" }))
        } else if t.medianSpeed > 0 { out.append(.init("disk.slow", "Slow spots", "none", .fine, source: Origin.test, "No read of 1 MB took unusually long.", basis: "\(Limits.own): over half a second and 8 times as long as usual")) }
        if t.stalls > 0 { out.append(.init("disk.stalls", "Hanging reads", "\(Format.count(t.stalls, "time")), up to \(Format.duration(t.longestStall))", .problem, source: Origin.test, "The disk kept the Mac waiting for more than \(Int(ReadTest.stallLimit)) seconds. That's how a dying disk behaves.", basis: "\(Limits.own): \(Int(ReadTest.stallLimit)) seconds")) }

        if t.medianSpeed > 0 {
            let cached = f.registry?.usb != nil && t.medianSpeed > Limits.usb2
            let slow = f.registry?.usb != nil && t.averageSpeed < Limits.slowDisk
            let atFull = f.registry?.usb?.linkSpeed.map { $0 >= 480_000_000 } ?? true
            out.append(cached ? .init("disk.speed", "Read speed", nil, .notAvailable, source: Origin.test, "It read faster than USB 2 can carry, so the Mac took part of it from its own memory. Unplug the iPod, plug it in again and repeat the test.", basis: "USB 2.0: 480 Mbit/s")
                : .init("disk.speed", "Read speed", "\(Format.speed(t.averageSpeed)) on average", slow ? .look : .fact, source: Origin.test,
                        slow ? (atFull ? "That's slow for this disk over USB 2." : "The slow USB connection explains it. Fix that first.") : "A hard disk gets slower towards its end, because the inner tracks are shorter.", basis: slow ? "\(Limits.own): under 8 MB/s" : nil))
        }
        if let j = t.jumps { out.append(.init("disk.jumps", "Access time", "\(Format.milliseconds(j.median)) in the middle, \(Format.milliseconds(j.slowest)) at most", .fact, source: "\(Origin.test), \(j.count) reads of 4 KB", "How long the disk takes to move its head and read a little.")) }
        if let c = t.counters {
            let bad = c.readErrors + c.readRetries
            out.append(.init("disk.counters", "Errors during the test", bad == 0 ? "none" : "\(Format.count(c.readErrors, "error")), \(Format.count(c.readRetries, "retry", "retries"))", bad == 0 ? .fine : isBroken ? .look : .problem, source: "\(Origin.registry), counters of the disk driver, before and after",
                             (c.bytesRead > 0 ? "macOS fetched \(Format.size(c.bytesRead)) from the disk meanwhile." : "macOS counted nothing read from the disk, so the counters don't work here.")
                                + (c.bytesWritten > 0 ? " Something wrote \(Format.size(c.bytesWritten)) to it. That wasn't the test; macOS keeps notes on disks." : "")
                                + (bad == 0 ? "" : isBroken ? " \(again)" : " With unreadable songs or slow spots in the same test, that points to the disk. Without them, try another cable and port first."), basis: bad == 0 ? nil : "any error"))
        }
        return out
    }

    // MARK: SMART

    private static func smart(_ f: Facts) -> [Finding] {
        var out: [Finding] = []
        out.append(f.registry?.offersSMART == true
            ? .init("smart.usb", "Over USB", "offered by macOS", .fact, source: Origin.registry, "macOS could ask this disk, but it isn't what an iPod does. jacket doesn't read it.")
            : .init("smart.usb", "Over USB", nil, .notAvailable, source: "\(Origin.registry): no “SMART Capable” entry on the way to the disk", "The iPod shows up as a plain USB disk, and macOS has no way to ask such a disk for SMART values. The iPod shows them itself, in its diagnostic mode."))
        if f.model.hasFlash { return out + [.init("smart.values", "Values", nil, .notAvailable, source: "The model", "These values are about hard disks, and this iPod has flash memory.")] }
        let list = f.readings.filter { $0.retracts != nil || $0.reallocs != nil || $0.pending != nil || $0.hours != nil || $0.startStops != nil || $0.temperature != nil }
        guard let now = list.last else {
            return out + [.init("smart.values", "Values", nil, .notChecked, source: Origin.typed, "Nobody has typed them in yet. They're the best evidence for the state of a hard disk: the guide shows how to get them.\(f.model.family == .classic || f.model.family == .unknown ? "" : " It's written for the classic, and this iPod's menus may differ.")")]
        }
        let source = "\(Origin.typed) on \(Format.day(now.date))"
        /// The last earlier value, and how much was added since.
        func change(_ key: KeyPath<Reading, Int?>) -> (Int, Date)? {
            guard let v = now[keyPath: key], let old = list.dropLast().last(where: { $0[keyPath: key] != nil }) else { return nil }
            return (v - old[keyPath: key]!, old.date)
        }
        func trend(_ key: KeyPath<Reading, Int?>) -> String {
            guard let (d, date) = change(key) else { return "" }
            return d == 0 ? " Unchanged since \(Format.day(date))." : " That's \(Format.number(abs(d))) \(d > 0 ? "more" : "fewer") than on \(Format.day(date))."
        }
        if let n = now.reallocs {
            // Compared with a reading that's a few days old, so that a typing mistake put right doesn't count as growth.
            let old = list.dropLast().last { $0.reallocs != nil && now.date.timeIntervalSince($0.date) >= Limits.growthDays * 86400 }
            let grew = old.map { n > $0.reallocs! } ?? false
            let state: Finding.State = n == 0 ? .fine : grew || n > Limits.manyReallocated ? .problem : .look
            out.append(.init("smart.reallocs", "Reallocs", Format.number(n), state, source: source,
                             (n == 0 ? "The disk hasn't had to replace a bad sector." : "The number of bad sectors that the disk has replaced with spare ones. They're out of use and do no harm themselves, but a surface that starts to go tends to go on.\(grew ? " It's still growing: plan to replace the disk." : n > Limits.manyReallocated ? " Plan to replace the disk." : " Note the value again in a few weeks.")") + trend(\.reallocs),
                             basis: grew ? "\(Limits.own): any growth over at least \(Int(Limits.growthDays)) days. \(Limits.reallocated)" : n > Limits.manyReallocated ? Limits.repairer : n > 0 ? Limits.reallocated : nil))
        }
        if let n = now.pending {
            let grew = (change(\.pending)?.0 ?? 0) > 0
            out.append(.init("smart.pending", "Pending Sectors", Format.number(n), n == 0 ? .fine : grew ? .problem : .look, source: source,
                             (n == 0 ? "No sector is waiting for a decision." : "The number of sectors that the disk had trouble reading. Songs there may skip or stop. When they're written again, the disk either takes them back or replaces them. Run the full read test to see which songs are hit.") + trend(\.pending),
                             basis: n == 0 ? nil : grew ? "\(Limits.own): any growth" : "Google's study of 2007 calls it an early but weaker sign"))
        }
        if let n = now.retracts { out.append(.init("smart.retracts", "Retracts", Format.number(n), .fact, source: source, "Times the disk had to pull its head back in a hurry, after a knock or a loss of power." + trend(\.retracts))) }
        if let n = now.hours { out.append(.init("smart.hours", "PowerOn Hours", Format.number(n), .fact, source: source, "How long the disk has been running. An iPod only runs it in short bursts, so this is far less than the hours of music played." + trend(\.hours))) }
        if let n = now.startStops { out.append(.init("smart.starts", "Start/Stops", Format.number(n), .fact, source: source, "Times the disk spun up. An iPod does that all the time to save its battery." + trend(\.startStops))) }
        if let n = now.temperature {
            let range = [now.coldest.map { "coldest \($0) °C" }, now.hottest.map { "hottest \($0) °C" }].compactMap(\.self).joined(separator: ", ")
            out.append(.init("smart.temperature", "Temperature", "\(n) °C", .fact, source: source, range.isEmpty ? "The disk's own thermometer." : "So far: \(range)."))
        }
        return out
    }

    // MARK: Battery

    private static func battery(_ f: Facts) -> [Finding] {
        var out: [Finding] = []
        let asks = f.info?.number("BatteryPollInterval").map { " The iPod's description says a program may ask every \($0) seconds, but how to ask isn't documented anywhere." } ?? ""
        out.append(.init("battery.usb", "Over USB", nil, .notAvailable, source: "\(Origin.live); \(Origin.registry)", "No charge, voltage, capacity or number of cycles appears in what an iPod classic says about itself or in macOS's entries for it.\(asks) jacket doesn't guess."))
        if let r = f.readings.last(where: { $0.millivolts != nil }), let v = r.millivolts {
            let ok = Limits.millivolts.contains(v)
            out.append(.init("battery.voltage", "Voltage", "\(Format.number(v)) mV", ok ? .fact : .look, source: "\(Origin.typed) on \(Format.day(r.date))",
                             ok ? "Within what Apple accepted in its service tests. It shows how full the battery is now, not how much it still holds. Only the run time tells that."
                                : "Outside what Apple accepted in its service tests. Charge the iPod for four hours and read it again.",
                             basis: "3,300 to 4,700 mV in Apple's testing procedures for the iPod of 2005. None are known for the classic."))
        } else { out.append(.init("battery.voltage", "Voltage", nil, .notChecked, source: Origin.typed, "The iPod's diagnostic mode shows it. The guide says where.")) }
        if let r = f.readings.last(where: { $0.hoursPlayed != nil }), let h = r.hoursPlayed {
            let hours = h.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US")))
            if let promised = Classic.hoursOfMusic(f.model) {
                let share = h / Double(promised)
                out.append(.init("battery.runtime", "Run time", "\(hours) hours", share >= Limits.batteryShare ? .fine : .look, source: "Typed in on \(Format.day(r.date))",
                                 "Apple promised up to \(promised) hours for this model, so that's \(Int((share * 100).rounded())) percent.\(share < Limits.batteryShare ? " A new battery is worth it if that's too short for you. The screen, the equaliser and large files shorten it as well." : "")",
                                 basis: "\(Limits.own), after Apple's statement that an iPod battery keeps up to 80 percent of its capacity at 400 charge cycles"))
            } else { out.append(.init("battery.runtime", "Run time", "\(hours) hours", .fact, source: "Typed in on \(Format.day(r.date))", [.classic, .unknown].contains(f.model.family) ? "Apple promised up to 30 hours for the classic of 2007 with 80 GB, 40 for the one with 160 GB, and 36 for the later ones." : "jacket only knows Apple's figures for the classic.")) }
        } else { out.append(.init("battery.runtime", "Run time", nil, .notChecked, source: "A test you do yourself", "Play music from a full battery until the iPod switches off. It's the only honest test of an iPod battery.")) }
        return out
    }

    // MARK: Music

    private static func music(_ f: Facts) -> [Finding] {
        guard let m = f.music.value else { return [.init("music.database", "Music database", nil, .notAvailable, source: Origin.database, "No answer here, because \(f.music.reason ?? "it wasn't read").")] }
        var out: [Finding] = []
        switch m.signature {
        case .valid: out.append(.init("music.signature", "Signature", "valid", .fine, source: Origin.database, "The database is signed for this iPod, so the iPod accepts it."))
        case .notNeeded: out.append(.init("music.signature", "Signature", "not needed", .fine, source: Origin.database, "This model doesn't check for one."))
        case .wrong: out.append(.init("music.signature", "Signature", "doesn't match", .problem, source: Origin.database, "The database was signed for another iPod, or was changed afterwards. The iPod shows no music with it. jacket won't write to it."))
        case .unchecked(let why): out.append(.init("music.signature", "Signature", nil, .notAvailable, source: Origin.database, "It can't be checked, because \(why)."))
        }
        if let p = m.writeProblem { out.append(.init("music.writable", "Syncing with jacket", "not possible", .look, source: "jacket's check before writing", "\(p) jacket won't write to this iPod. It plays all the same.")) }
        out.append(.init("music.database", "Music database", "version \(m.databaseVersion), sections \(m.sections.map(String.init).joined(separator: " "))", .fact, source: Origin.database, "Which program wrote it last, more or less: newer versions of iTunes write higher numbers."))
        out.append(.init("music.songs", "Songs", "\(Format.number(m.songs)), \(Format.size(m.bytes))", .fact, source: Origin.database, "\(Format.number(m.fromJacket)) of them from jacket, and \(Format.count(m.playlists, "playlist"))."))
        func files(_ id: String, _ title: String, _ list: [String], _ state: Finding.State, good: String, bad: String) {
            out.append(.init(id, title, list.isEmpty ? "none" : Format.count(list.count, "song"), list.isEmpty ? .fine : state, source: "\(Origin.database), compared with iPod_Control/Music", list.isEmpty ? good : bad, details: list))
        }
        files("music.missing", "Songs without a file", m.missing, .problem, good: "Every song in the list has its file.", bad: "The iPod lists them but skips them. A sync that puts them back mends it.")
        files("music.empty", "Empty files", m.empty, .problem, good: "No song file is empty.", bad: "Nothing is in these files. They were probably being copied when the cable came off. Copy them again.")
        files("music.short", "Cut-off files", m.short, .problem, good: "No song file is shorter than the list says.", bad: "They're shorter than the list says and end early. Copy them again.")
        if !m.otherSize.isEmpty { files("music.size", "Files with another size", m.otherSize, .look, good: "", bad: "They're longer than the list says. A program may have changed their tags without telling the database.") }
        out.append(m.unused.paths.isEmpty ? .init("music.unused", "Files nobody lists", "none", .fine, source: "iPod_Control/Music, compared with \(Origin.database)", "Every file belongs to a song.")
            : .init("music.unused", "Files nobody lists", "\(Format.count(m.unused.paths.count, "file")), \(Format.size(m.unused.bytes))", .look, source: "iPod_Control/Music, compared with \(Origin.database)", "They take up room and never play. They do no harm.", details: m.unused.paths))
        out.append(m.leftovers.isEmpty ? .init("music.leftovers", "Interrupted sync", "none", .fine, source: "jacket's journal, and temporary files", "No half-copied files of jacket's are lying around.")
            : .init("music.leftovers", "Interrupted sync", "\(Format.count(m.leftovers.count, "file")) left over", .look, source: "jacket's journal, and temporary files", "jacket removes them at the next sync.", details: m.leftovers))
        out.append(m.pictureProblems.isEmpty ? .init("music.covers", "Covers", "\(Format.number(m.withPicture)) songs with a cover", .fine, source: "iPod_Control/Artwork/ArtworkDB", "All of them point to a picture that exists.")
            : .init("music.covers", "Covers", Format.count(m.pictureProblems.count, "problem"), .look, source: "iPod_Control/Artwork/ArtworkDB", "Some covers will be missing or wrong. The music isn't affected.", details: m.pictureProblems))
        func date(_ id: String, _ title: String, _ d: Date?, _ source: String, _ none: String, _ text: String) {
            out.append(d.map { .init(id, title, Format.day($0), .fact, source: source, text) } ?? .init(id, title, nil, .notAvailable, source: source, none))
        }
        date("music.played", "Last played", m.lastPlayed, "\(Origin.database) and Play Counts", "No song has a date of its last play.", "By the iPod's clock, which may be wrong after an empty battery.")
        date("music.added", "Last song added", m.lastAdded, Origin.database, "No song has a date.", "The newest date among the songs.")
        date("music.synced", "Last sync with jacket", m.lastSync, "iPod_Control/jacket/record.json", "jacket hasn't filled this iPod. Finder and iTunes don't leave a date.", "Finished on that day.")
        return out
    }
}

extension PodModel {
    fileprivate var hasFlash: Bool { family == .nano || family == .shuffle }
    /// Whether the two can't be the same iPod.
    fileprivate func disagrees(with other: PodModel) -> Bool {
        Set(generation.candidates).isDisjoint(with: other.generation.candidates) || finish != nil && other.finish != nil && finish != other.finish || gigabytes != nil && other.gigabytes != nil && gigabytes != other.gigabytes
    }
}

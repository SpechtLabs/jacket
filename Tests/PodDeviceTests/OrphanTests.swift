import Foundation
import Testing
@testable import TestSupport

@Suite struct OrphanTests {
    private func isMounted(_ volume: URL) -> Bool {
        var there = stat(), around = stat()
        return stat(volume.path, &there) == 0 && stat(volume.deletingLastPathComponent().path, &around) == 0 && there.st_dev != around.st_dev
    }

    @Test func onlyImagesOfDeadProcessesAreDetached() throws {
        let gone = Process(), running = Process()
        gone.executableURL = URL(filePath: "/usr/bin/true")
        running.executableURL = URL(filePath: "/bin/sleep"); running.arguments = ["600"]
        try gone.run(); gone.waitUntilExit()
        try running.run(); defer { running.terminate() }

        let other = try DiskImage(.hfsPlusJournaled, megabytes: 10, owner: running.processIdentifier), mine = try DiskImage(.hfsPlusJournaled, megabytes: 10)
        let orphan = try DiskImage(.hfsPlusJournaled, megabytes: 10, owner: gone.processIdentifier)
        defer { orphan.forget() }
        try DiskImage.detachOrphans()
        #expect(!isMounted(orphan.volume)); #expect(isMounted(mine.volume)); #expect(isMounted(other.volume))
    }

    @Test func otherPeoplesImagesAreNeverOrphans() throws {
        let gone = Process()
        gone.executableURL = URL(filePath: "/usr/bin/true")
        try gone.run(); gone.waitUntilExit()
        let temporary = URL.temporaryDirectory.path, id = UUID().uuidString, dead = gone.processIdentifier
        #expect(DiskImage.isOrphan("\(temporary)/jacket-test-\(dead)-\(id)/disk.dmg"))
        for path in ["\(temporary)/jacket-test-\(getpid())-\(id)/disk.dmg", "\(temporary)/jacket-test-1-\(id)/disk.dmg", "\(temporary)/jacket-test-\(id)/disk.dmg", "\(temporary)/jacket-test-0-\(id)/disk.dmg",
                     "\(temporary)/jacket-test-\(dead)-notes/disk.dmg", "\(temporary)/jacket-demo-\(dead)-\(id)/disk.dmg", "/Users/Shared/jacket-test-\(dead)-\(id)/disk.dmg", "/Volumes/nas/mac.sparsebundle"] {
            #expect(!DiskImage.isOrphan(path), "\(path)")
        }
    }
}

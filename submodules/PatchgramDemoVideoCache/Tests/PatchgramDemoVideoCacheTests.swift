import Foundation
import XCTest
@testable import PatchgramDemoVideoCache

final class PatchgramDemoVideoCacheTests: XCTestCase {
    private var root: String!
    private var account: String!
    private var temporary: String!
    private var sweeper: PatchgramDemoVideoSweeper!

    override func setUp() {
        super.setUp()
        self.root = NSTemporaryDirectory() + "PatchgramDemoVideoCacheTests-\(UUID().uuidString)"
        self.account = self.root + "/account-1"
        self.temporary = self.root + "/tmp"
        for path in [self.account!, self.temporary!] {
            try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        self.sweeper = PatchgramDemoVideoSweeper(temporaryDirectoryPath: self.temporary)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: self.root)
        super.tearDown()
    }

    private func write(_ path: String) {
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data([1])))
    }

    private func exists(_ path: String) -> Bool {
        return FileManager.default.fileExists(atPath: path)
    }

    private func prepare() {
        PatchgramDemoVideoCache.prepareDirectory(accountBasePath: self.account, sweeper: self.sweeper)
    }

    private var directory: String {
        return PatchgramDemoVideoCache.directoryPath(accountBasePath: self.account)
    }

    func testPathsAreStablePerFileAndAccount() {
        XCTAssertEqual(PatchgramDemoVideoCache.directoryPath(accountBasePath: "/a/account-1"), "/a/account-1/patchgram-demo-videos")
        XCTAssertEqual(PatchgramDemoVideoCache.videoPath(accountBasePath: "/a/account-1", fileId: 5433962820121177079), "/a/account-1/patchgram-demo-videos/5433962820121177079.mp4")
        XCTAssertEqual(PatchgramDemoVideoCache.videoPath(accountBasePath: "/a/account-1", fileId: -7), "/a/account-1/patchgram-demo-videos/-7.mp4")
    }

    func testPrepareKeepsVideosAndRemovesLeftovers() {
        self.prepare()
        let video = PatchgramDemoVideoCache.videoPath(accountBasePath: self.account, fileId: 1)
        self.write(video)
        self.write(self.directory + "/.killed.tgexport")
        self.write(self.temporary + "/phone-demo-1-A.mp4")
        self.write(self.temporary + "/other.mp4")

        // The next launch.
        self.sweeper = PatchgramDemoVideoSweeper(temporaryDirectoryPath: self.temporary)
        self.prepare()

        XCTAssertTrue(self.exists(video))
        XCTAssertFalse(self.exists(self.directory + "/.killed.tgexport"))
        XCTAssertFalse(self.exists(self.temporary + "/phone-demo-1-A.mp4"))
        XCTAssertTrue(self.exists(self.temporary + "/other.mp4"))
    }

    func testPrepareKeepsRunningExport() {
        self.prepare()
        let running = self.directory + "/.running.tgexport"
        self.write(running)
        self.prepare()
        XCTAssertTrue(self.exists(running))
    }

    func testEveryAccountIsSwept() {
        self.prepare()
        let second = self.root + "/account-2"
        let leftover = PatchgramDemoVideoCache.directoryPath(accountBasePath: second) + "/.killed.tgexport"
        try! FileManager.default.createDirectory(atPath: PatchgramDemoVideoCache.directoryPath(accountBasePath: second), withIntermediateDirectories: true)
        self.write(leftover)
        PatchgramDemoVideoCache.prepareDirectory(accountBasePath: second, sweeper: self.sweeper)
        XCTAssertFalse(self.exists(leftover))
    }

    func testRemoveAllRemovesOnlyThisAccountsVideosAndOldCopies() {
        self.prepare()
        let second = self.root + "/account-2"
        PatchgramDemoVideoCache.prepareDirectory(accountBasePath: second, sweeper: self.sweeper)
        let video = PatchgramDemoVideoCache.videoPath(accountBasePath: self.account, fileId: 1)
        let secondVideo = PatchgramDemoVideoCache.videoPath(accountBasePath: second, fileId: 1)
        self.write(video)
        self.write(secondVideo)
        self.write(self.account + "/notes")
        // Written after the once-per-process sweep: clearing removes it all the same.
        self.write(self.temporary + "/phone-demo-1-A.mp4")
        self.write(self.temporary + "/other.mp4")

        PatchgramDemoVideoCache.removeAll(accountBasePath: self.account, sweeper: self.sweeper)

        XCTAssertFalse(self.exists(self.directory))
        XCTAssertTrue(self.exists(secondVideo))
        XCTAssertTrue(self.exists(self.account + "/notes"))
        XCTAssertFalse(self.exists(self.temporary + "/phone-demo-1-A.mp4"))
        XCTAssertTrue(self.exists(self.temporary + "/other.mp4"))

        // A video opened after clearing is written again.
        self.prepare()
        XCTAssertTrue(self.exists(self.directory))
    }

    func testRemoveAllWithoutDirectory() {
        PatchgramDemoVideoCache.removeAll(accountBasePath: self.account, sweeper: self.sweeper)
        XCTAssertFalse(self.exists(self.directory))
    }
}

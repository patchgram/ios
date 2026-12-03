import XCTest
import UIKit
@testable import Display

/// `iPhoneDuoMergedReservedCorners`: the table's status blocks grown to what the system reports live.
final class ReservedCornersMergeTests: XCTestCase {
    private let coverPortrait = CGSize(width: 466.0, height: 678.0)
    private let coverPortraitInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0)
    private let innerPortrait = CGSize(width: 669.0, height: 951.0)
    private let innerPortraitInsets = UIEdgeInsets(top: 82.0, left: 0.0, bottom: 0.0, right: 0.0)

    private func corners(topLeft: CGSize? = nil, topRight: CGSize? = nil, bottomLeft: CGSize? = nil, bottomRight: CGSize? = nil) -> ContainerViewLayoutCorners {
        return ContainerViewLayoutCorners(topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)
    }

    func test_coverPortrait_focusIconLengthensTheStatusColumn_widthStaysTheStripsInset() {
        let table = self.corners(topRight: CGSize(width: 84.0, height: 170.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [CGRect(x: 350.0, y: 0.0, width: 116.0, height: 186.0)], windowSize: self.coverPortrait, safeInsets: self.coverPortraitInsets)
        XCTAssertEqual(merged, self.corners(topRight: CGSize(width: 84.0, height: 186.0)))
    }

    func test_innerPortrait_liveActivityWidensTheIsland() {
        let table = self.corners(topRight: CGSize(width: 134.0, height: 82.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [CGRect(x: 466.0, y: 0.0, width: 203.0, height: 74.0)], windowSize: self.innerPortrait, safeInsets: self.innerPortraitInsets)
        XCTAssertEqual(merged, self.corners(topRight: CGSize(width: 203.0, height: 82.0)))
    }

    func test_innerPortrait_transposedBottomRightRegion_isIgnored() {
        // Measured on the simulator: the island reported as an 82x134 block at the bottom-right.
        let table = self.corners(topRight: CGSize(width: 134.0, height: 82.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [CGRect(x: 587.0, y: 817.0, width: 82.0, height: 134.0)], windowSize: self.innerPortrait, safeInsets: self.innerPortraitInsets)
        XCTAssertEqual(merged, table)
    }

    func test_regionInACornerTheTableLeavesFree_isIgnored() {
        let table = self.corners(topRight: CGSize(width: 84.0, height: 170.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [CGRect(x: 0.0, y: 0.0, width: 84.0, height: 84.0)], windowSize: self.coverPortrait, safeInsets: self.coverPortraitInsets)
        XCTAssertEqual(merged, table)
    }

    func test_smallerLiveRegion_neverShrinksTheTable() {
        let table = self.corners(topRight: CGSize(width: 84.0, height: 170.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [CGRect(x: 382.0, y: 0.0, width: 84.0, height: 120.0)], windowSize: self.coverPortrait, safeInsets: self.coverPortraitInsets)
        XCTAssertEqual(merged, table)
    }

    func test_growthIsCapped() {
        let table = self.corners(topRight: CGSize(width: 84.0, height: 170.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [CGRect(x: 382.0, y: 0.0, width: 84.0, height: 600.0)], windowSize: self.coverPortrait, safeInsets: self.coverPortraitInsets)
        XCTAssertEqual(merged, self.corners(topRight: CGSize(width: 84.0, height: 266.0)))
    }

    func test_noLiveRegions_isTheTable() {
        let table = self.corners(bottomRight: CGSize(width: 84.0, height: 82.0))
        let merged = iPhoneDuoMergedReservedCorners(table: table, occlusions: [], windowSize: CGSize(width: 678.0, height: 466.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0))
        XCTAssertEqual(merged, table)
    }

    func test_coverAndSamePlaces() {
        let small = self.corners(topRight: CGSize(width: 84.0, height: 170.0))
        let large = self.corners(topRight: CGSize(width: 84.0, height: 186.0))
        let elsewhere = self.corners(bottomRight: CGSize(width: 84.0, height: 82.0))
        XCTAssertTrue(iPhoneDuoCorners(large, cover: small))
        XCTAssertFalse(iPhoneDuoCorners(small, cover: large))
        XCTAssertTrue(iPhoneDuoCorners(small, samePlacesAs: large))
        XCTAssertFalse(iPhoneDuoCorners(small, samePlacesAs: elsewhere))
        XCTAssertFalse(iPhoneDuoCorners(elsewhere, cover: small))
    }
}

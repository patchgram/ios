import XCTest
import UIKit
@testable import Display

/// iPhone Duo in Split View: a window that is part of the unfolded screen keeps its full width, and the status corner
/// it reaches is a corner block rather than an inset along the whole edge.
final class SplitViewReservedAreaTests: XCTestCase {
    private let splitWindow = CGSize(width: 470.0, height: 669.0)

    func test_fullScreenPostures_fillTheScreen_splitWindowDoesNot() {
        XCTAssertTrue(iPhoneDuoWindowFillsScreen(size: CGSize(width: 466.0, height: 678.0)))
        XCTAssertTrue(iPhoneDuoWindowFillsScreen(size: CGSize(width: 678.0, height: 466.0)))
        XCTAssertTrue(iPhoneDuoWindowFillsScreen(size: CGSize(width: 951.0, height: 669.0)))
        XCTAssertTrue(iPhoneDuoWindowFillsScreen(size: CGSize(width: 669.0, height: 951.0)))
        XCTAssertFalse(iPhoneDuoWindowFillsScreen(size: self.splitWindow))
    }

    func test_rightInset_becomesTopRightIsland_andTheEdgeGetsNoInset() {
        let area = iPhoneDuoPartialWindowReservedArea(systemInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 84.0), occlusions: [], windowSize: self.splitWindow)
        XCTAssertEqual(area.safeInsets, UIEdgeInsets())
        XCTAssertEqual(area.corners, ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil))
    }

    func test_islandTakesTheHeightOfTheStatusOcclusion() {
        let area = iPhoneDuoPartialWindowReservedArea(systemInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), occlusions: [CGRect(x: 386.0, y: 0.0, width: 84.0, height: 112.0)], windowSize: self.splitWindow)
        XCTAssertEqual(area.corners.topRight, CGSize(width: 84.0, height: 112.0))
    }

    func test_occlusionAwayFromTheTopRightCorner_isIgnored() {
        let area = iPhoneDuoPartialWindowReservedArea(systemInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), occlusions: [CGRect(x: 0.0, y: 0.0, width: 84.0, height: 60.0), CGRect(x: 386.0, y: 500.0, width: 84.0, height: 169.0)], windowSize: self.splitWindow)
        XCTAssertEqual(area.corners.topRight, CGSize(width: 84.0, height: 120.0))
    }

    func test_noRightInset_keepsTheSystemInsets_withoutBlocks() {
        let area = iPhoneDuoPartialWindowReservedArea(systemInsets: UIEdgeInsets(top: 24.0, left: 0.0, bottom: 20.0, right: 0.0), occlusions: [], windowSize: self.splitWindow)
        XCTAssertEqual(area.safeInsets, UIEdgeInsets(top: 24.0, left: 0.0, bottom: 0.0, right: 0.0))
        XCTAssertEqual(area.corners, .none)
    }

    func test_splitWindowLayout_spansTheEdgeBelowTheIsland_andMovesTheTopBarButtons() {
        let area = iPhoneDuoPartialWindowReservedArea(systemInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), occlusions: [], windowSize: self.splitWindow)
        let layout = ContainerViewLayout(size: self.splitWindow, metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: .iPhoneDuo, intrinsicInsets: UIEdgeInsets(), safeInsets: area.safeInsets, reservedCorners: area.corners, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: 20.0, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
        let band = layout.sideInsets(forBandFrom: 300.0, to: 400.0)
        XCTAssertEqual(band.left, 0.0)
        XCTAssertEqual(band.right, 0.0)
        XCTAssertEqual(layout.topBarStatusIsland, CGSize(width: 84.0, height: 120.0))
        XCTAssertEqual(layout.navigationBarTrailingButtonsInset, 84.0)
    }
}

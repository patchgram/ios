import Foundation
import XCTest
import Display
import SwiftSignalKit
import TelegramUIPreferences
@testable import TelegramPresentationData

/// The auto-night signal of each trigger. Only the time and brightness triggers read something that changes on its own,
/// so only they poll. The system style is an input of `updatedPresentationData`, which makes a new signal when it
/// changes: the "System" trigger answers once and ends, like the disabled and the forced one.
final class AutomaticThemeSwitchTests: XCTestCase {
    private func setting(_ trigger: AutomaticThemeSwitchTrigger, force: Bool = false) -> AutomaticThemeSwitchSetting {
        return AutomaticThemeSwitchSetting(force: force, trigger: trigger, theme: .builtin(.night))
    }

    private func start(_ setting: AutomaticThemeSwitchSetting, _ style: WindowUserInterfaceStyle) -> (values: () -> [Bool], completed: () -> Bool, disposable: Disposable) {
        var values: [Bool] = []
        var completed = false
        let disposable = automaticThemeShouldSwitch(setting, systemUserInterfaceStyle: style).start(next: { values.append($0) }, completed: { completed = true })
        return ({ values }, { completed }, disposable)
    }

    func testSystemTriggerAnswersOnceAndEnds() {
        let dark = self.start(self.setting(.system), .dark)
        XCTAssertEqual(dark.values(), [true])
        XCTAssertTrue(dark.completed(), "a signal that stays alive keeps a timer running")

        let light = self.start(self.setting(.system), .light)
        XCTAssertEqual(light.values(), [false])
        XCTAssertTrue(light.completed())
    }

    func testForceAndNoneDoNotPoll() {
        for style in [WindowUserInterfaceStyle.light, .dark] {
            let forced = self.start(self.setting(.system, force: true), style)
            XCTAssertEqual(forced.values(), [true])
            XCTAssertTrue(forced.completed())
            let none = self.start(self.setting(.explicitNone), style)
            XCTAssertEqual(none.values(), [false])
            XCTAssertTrue(none.completed())
        }
    }

    func testTimeTriggerKeepsPolling() {
        // The ranges wrap around midnight: one covers the whole day, the other is never reached.
        let always = self.start(self.setting(.timeBased(setting: .manual(fromSeconds: 0, toSeconds: 86400))), .light)
        XCTAssertEqual(always.values(), [true])
        XCTAssertFalse(always.completed())
        let never = self.start(self.setting(.timeBased(setting: .manual(fromSeconds: 86401, toSeconds: -1))), .dark)
        XCTAssertEqual(never.values(), [false])
        XCTAssertFalse(never.completed())
        always.disposable.dispose()
        never.disposable.dispose()
    }

    func testBrightnessTriggerKeepsPolling() {
        let always = self.start(self.setting(.brightness(threshold: 2.0)), .light)
        XCTAssertEqual(always.values(), [true])
        XCTAssertFalse(always.completed())
        let never = self.start(self.setting(.brightness(threshold: -1.0)), .dark)
        XCTAssertEqual(never.values(), [false])
        XCTAssertFalse(never.completed())
        always.disposable.dispose()
        never.disposable.dispose()
    }

    /// The shape of `updatedPresentationData`: the style and the foreground state are outer inputs of the signal.
    func testStyleChangeMakesANewAnswer() {
        let style = ValuePromise<WindowUserInterfaceStyle>(.light, ignoreRepeated: true)
        let foreground = ValuePromise<Bool>(true, ignoreRepeated: true)
        let setting = self.setting(.system)
        var values: [Bool] = []
        let disposable = (style.get()
        |> mapToSignal { style -> Signal<Bool, NoError> in
            return foreground.get()
            |> mapToSignal { inForeground -> Signal<Bool, NoError> in
                return inForeground ? (automaticThemeShouldSwitch(setting, systemUserInterfaceStyle: style) |> distinctUntilChanged) : .complete()
            }
        }).start(next: { values.append($0) })
        XCTAssertEqual(values, [false])
        style.set(.dark)
        XCTAssertEqual(values, [false, true])
        style.set(.light)
        XCTAssertEqual(values, [false, true, false])
        // Changed while in the background: nothing is sent until the app is back, then the current style is.
        foreground.set(false)
        style.set(.dark)
        XCTAssertEqual(values, [false, true, false])
        foreground.set(true)
        XCTAssertEqual(values, [false, true, false, true])
        disposable.dispose()
    }
}

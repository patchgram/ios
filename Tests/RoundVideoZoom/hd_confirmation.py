#!/usr/bin/env python3
"""Execute the production HD-setting action with alert/storage test doubles."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/PatchgramSettingsUI/Sources/PatchgramSettingsController.swift').read_text()
action = source.split('        updateRoundVideoHD: ', 1)[1].split('        updateRoundVideoForce05Zoom:', 1)[0].strip().removesuffix(',')
harness = '''import Foundation
struct Settings {
 var enabled = false
 func withUpdatedRoundVideoHD(_ value: Bool) -> Settings { Settings(enabled: value) }
}
var settings = Settings()
enum PatchgramRuntime { static var roundVideoHD = false }
struct Strings { let Common_Cancel = "Cancel"; let Common_OK = "OK" }
struct Presentation { let strings = Strings() }
struct CurrentPresentation { func with<T>(_ f: (Presentation) -> T) -> T { f(Presentation()) } }
struct SharedContext { let accountManager = 0; let currentPresentationData = CurrentPresentation() }
struct Context { let sharedContext = SharedContext() }
let context = Context()
struct Started { func start() {} }
func updatePatchgramSettingsInteractively(accountManager: Int, _ update: (Settings) -> Settings) -> Started { settings = update(settings); return Started() }
func patchgramLocalized(_ value: String) -> String { value }
enum ActionType { case genericAction, defaultAction }
struct TextAlertAction { let type: ActionType; let title: String; let action: () -> Void }
struct Alert { let actions: [TextAlertAction] }
func textAlertController(context: Context, title: String, text: String, actions: [TextAlertAction], dismissOnOutsideTap: Bool = true) -> Alert { Alert(actions: actions) }
var revertCount = 0
let revertRoundVideoHDSwitchImpl: (() -> Void)? = { revertCount += 1 }
var alert: Alert?
let presentControllerImpl: ((Alert) -> Void)? = { alert = $0 }
let update: (Bool) -> Void = ''' + action + '''
update(true)
assert(!settings.enabled && !PatchgramRuntime.roundVideoHD && alert != nil)
alert!.actions[0].action()
assert(!settings.enabled && !PatchgramRuntime.roundVideoHD && revertCount == 1)
update(true)
alert!.actions[1].action()
assert(settings.enabled && PatchgramRuntime.roundVideoHD)
alert = nil
update(false)
assert(!settings.enabled && !PatchgramRuntime.roundVideoHD && alert == nil)
print("HD action: cancel leaves disabled, confirm enables, disable skips alert passed")
'''
with tempfile.TemporaryDirectory(prefix='round-video-hd-') as directory:
    path = Path(directory) / 'confirmation.swift'
    path.write_text(harness)
    subprocess.run(['swift', str(path)], check=True)

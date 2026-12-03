"""Exercise the production output-routing method with a recording AVAudioSession boundary.

The system API is replaced only to observe explicit speaker overrides. This does not
simulate Bluetooth hardware negotiation; that still needs a physical headset.
Pass --baseline to verify this regression fails against HEAD.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
path = "submodules/TelegramAudio/Sources/ManagedAudioSession.swift"
source = (subprocess.check_output(["git", "show", "HEAD:" + path], cwd=root).decode()
          if "--baseline" in sys.argv else (root / path).read_text())
session_type = source[source.index("public enum ManagedAudioSessionType:"):source.index("public enum AudioRecordingInputMode:")]
routing = source[source.index("    private func setupOutputMode("):source.index("    private func activate()")]
stubs = r'''
import Foundation
func managedAudioSessionLog(_ text: @autoclosure () -> String) {}
func audioInputStateDescription() -> String { "test" }
func describeAudioPort(_ port: Port) -> String { "test" }
enum PortType { case headphones, bluetoothA2DP, bluetoothHFP, bluetoothLE, builtInMic }
final class DataSource { var dataSourceName = "Bottom" }
final class Port {
    var portType: PortType = .builtInMic
    var uid = "input"
    var dataSources: [DataSource]? = []
    var selectedDataSource: DataSource? = nil
    func setPreferredDataSource(_ source: DataSource) throws {}
}
final class AVAudioSession {
    enum PortOverride: Equatable { case none, speaker }
    static let session = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { session }
    var overrides: [PortOverride] = []
    var availableInputs: [Port]? = [Port()]
    var preferredInput: Port? = Port()
    var categoryOptions: UInt = 0
    func overrideOutputAudioPort(_ value: PortOverride) throws { overrides.append(value) }
    func setPreferredInput(_ value: Port?) throws { preferredInput = value }
    func setInputDataSource(_ value: DataSource?) throws {}
}
enum Output { case builtin, speaker, headphones, port(Port) }
enum AudioSessionOutputMode { case system, custom(Output), speakerIfNoHeadphones }
final class ManagedAudioSessionImpl {
    static var respectsSystemRecordingInput = false
    var isHeadsetPluggedInValue = false
    var appliedInput = false
    func applyRecordingInputMode(routes: [Port]) -> Bool { appliedInput = true; return true }
    func check(_ mode: AudioSessionOutputMode, _ type: ManagedAudioSessionType) throws {
        try setupOutputMode(mode, type: type)
    }
'''
# categoryOptions.rawValue is logging-only; the stand-in uses a plain integer.
routing = routing.replace(".categoryOptions.rawValue", ".categoryOptions")
tests = r'''
}
let session = AVAudioSession.sharedInstance()
for headphones in [false, true] {
    for video in [false, true] {
        for respectsSystem in [false, true] {
            ManagedAudioSessionImpl.respectsSystemRecordingInput = respectsSystem
            let manager = ManagedAudioSessionImpl()
            manager.isHeadsetPluggedInValue = headphones
            session.overrides = []
            session.preferredInput = Port()
            try manager.check(.system, .record(speaker: false, video: video, withOthers: true))
            precondition(session.overrides == [.none], "mixing recording must never force speaker, even when the route momentarily reports no headphones")
            precondition(manager.appliedInput == !respectsSystem)
            if respectsSystem { precondition(session.preferredInput == nil) }
        }
    }
}
ManagedAudioSessionImpl.respectsSystemRecordingInput = false
let manager = ManagedAudioSessionImpl()
session.overrides = []
try manager.check(.system, .record(speaker: false, video: false, withOthers: false))
precondition(session.overrides == [.speaker], "ordinary recording behavior must remain unchanged")
session.overrides = []
try manager.check(.custom(.speaker), .record(speaker: false, video: false, withOthers: true))
precondition(session.overrides == [.speaker], "an explicit speaker selection must still work")
print("PASS: mixing route preservation, transient headset state, voice/video, system microphone, explicit speaker and ordinary recording")
'''
with tempfile.TemporaryDirectory(prefix="patchgram-recording-route-") as directory:
    directory = Path(directory)
    main = directory / "main.swift"
    main.write_text(stubs.replace("final class ManagedAudioSessionImpl {", session_type + "\nfinal class ManagedAudioSessionImpl {") + routing + tests)
    executable = directory / "test"
    subprocess.run(["xcrun", "swiftc", str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)

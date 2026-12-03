import Foundation
import UIKit
import DeviceModel

// What the backend shows for a device — in the admin panel's session list, in the activation
// message, and beside a crash report. Both places used to send something that identified nothing:
// a fixed "Patchgram iPhone", or `UIDevice.current.model`, which is the word "iPhone" on every
// iPhone ever made. Two devices belonging to the same person were indistinguishable.
//
// The marketing name comes from the model code via `DeviceModel`, which knows the codes it has been
// taught; a device newer than this build falls back to the raw code (`iPhone18,2`) rather than to a
// generic word, since the code still tells the reader which device it is.
public enum PatchgramDeviceDescription {
    public static var current: String {
        let system = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        let name: String
        switch DeviceModel.current {
        case let .unknown(modelCode):
            name = modelCode.isEmpty ? UIDevice.current.model : modelCode
        default:
            name = DeviceModel.current.modelName
        }
        // The backend keeps 120 characters; nothing here approaches that, but a raw model code from
        // an unrecognised device is not something to trust with a length.
        return String("\(name), \(system)".prefix(120))
    }
}

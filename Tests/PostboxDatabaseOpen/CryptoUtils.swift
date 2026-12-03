import CryptoKit
import Foundation

public func CryptoMD5(_ bytes: UnsafeRawPointer, _ count: Int32) -> Data {
    return Data(Insecure.MD5.hash(data: Data(bytes: bytes, count: Int(count))))
}

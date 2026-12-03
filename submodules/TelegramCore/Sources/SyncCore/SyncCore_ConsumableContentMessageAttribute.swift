import Foundation
import Postbox

public class ConsumableContentMessageAttribute: MessageAttribute {
    public let consumed: Bool
    // A local playback receipt must survive server refreshes while receipts are suppressed.
    public let consumedLocally: Bool
    
    public init(consumed: Bool, consumedLocally: Bool = false) {
        self.consumed = consumed || consumedLocally
        self.consumedLocally = consumedLocally
    }
    
    required public init(decoder: PostboxDecoder) {
        self.consumedLocally = decoder.decodeInt32ForKey("lc", orElse: 0) != 0
        self.consumed = decoder.decodeInt32ForKey("c", orElse: 0) != 0 || self.consumedLocally
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.consumed ? 1 : 0, forKey: "c")
        encoder.encodeInt32(self.consumedLocally ? 1 : 0, forKey: "lc")
    }
}

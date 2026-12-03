import Foundation
public enum NoError: Error {}
public final class Signal<Value, Failure: Error> { public init() {} }
public final class ValuePromise<Value> {
    public init(_ value: Value, ignoreRepeated: Bool) {}
    public func set(_ value: Value) {}
    public func get() -> Signal<Value, NoError> { return Signal() }
}
public final class Queue {
    public static func mainQueue() -> Queue { return Queue() }
    public func async(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }
}

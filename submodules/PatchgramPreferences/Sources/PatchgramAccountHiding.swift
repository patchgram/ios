import Foundation

/// Where an account hidden in Manage List Accounts is left out. Chosen for each account; an account that is not hidden has
/// no value.
public enum PatchgramAccountHiding: Equatable, CaseIterable {
    /// Out of the Settings list only: the menu of the Settings tab still lists it, and the tab's badge counts it.
    case inSettings
    /// Out of the Settings list, the Settings tab's menu and the tab's badge.
    case everywhere
}

/// The device's hidden accounts, by `AccountRecordId.int64`.
public struct PatchgramHiddenAccounts: Equatable {
    /// Every hidden account: what the Settings list leaves out.
    public private(set) var ids: Set<Int64>
    /// The ones hidden everywhere, always a subset of `ids`.
    public private(set) var menuIds: Set<Int64>
    
    public init(ids: Set<Int64>, menuIds: Set<Int64>) {
        self.ids = ids
        self.menuIds = menuIds.intersection(ids)
    }
    
    /// Reads the stored values. Before the place was chosen per account, one mode ("full", the default, or "inSettings")
    /// applied to all of them: with no `menuIds` stored yet, every account stays hidden where that mode hid it.
    public init(storedIds: [Int64], storedMenuIds: [Int64]?, legacyMode: String?) {
        let ids = Set(storedIds)
        self.init(ids: ids, menuIds: storedMenuIds.map(Set.init) ?? (legacyMode == "inSettings" ? Set() : ids))
    }
    
    public func hiding(of id: Int64) -> PatchgramAccountHiding? {
        guard self.ids.contains(id) else {
            return nil
        }
        return self.menuIds.contains(id) ? .everywhere : .inSettings
    }
    
    /// Hides the accounts in the given place, or shows them with nil.
    public mutating func set(_ hiding: PatchgramAccountHiding?, for accountIds: Set<Int64>) {
        switch hiding {
        case .none:
            self.ids.subtract(accountIds)
            self.menuIds.subtract(accountIds)
        case .inSettings:
            self.ids.formUnion(accountIds)
            self.menuIds.subtract(accountIds)
        case .everywhere:
            self.ids.formUnion(accountIds)
            self.menuIds.formUnion(accountIds)
        }
    }
}

import Foundation

/// What the For you list shows besides its posts and the interests block. Decided by posts alone: the
/// interests block is always there, so an empty feed shows it with the empty state under it.
public enum NewsForYouListStatus: Equatable {
    /// The cached feed is not read yet: nothing at all, not even placeholders, so cached posts appear without an
    /// animation (the placeholders' fade and the rows' cascade are for a load from the network).
    case awaitingSnapshot
    /// Nothing to show yet: shimmering placeholder rows.
    case placeholders
    /// The first batch failed: an error row with Retry.
    case error
    /// The server had nothing for this user: an empty-state row with Refresh.
    case empty
    /// A placeholder row under the posts while the next batch loads.
    case loadingMore
    /// The next batch failed: a Retry row under the posts.
    case loadMoreFailed
    case none
}

public func newsForYouListStatus(hasPosts: Bool, didLoadSnapshot: Bool, isLoadingMore: Bool, isExhausted: Bool, hasError: Bool) -> NewsForYouListStatus {
    guard didLoadSnapshot else {
        return .awaitingSnapshot
    }
    if !hasPosts {
        if hasError {
            return .error
        }
        if isExhausted && !isLoadingMore {
            return .empty
        }
        return .placeholders
    }
    if isLoadingMore {
        return .loadingMore
    }
    if hasError {
        return .loadMoreFailed
    }
    return .none
}

/// Whether the list reaching its bottom edge asks for the next batch. Not while it shows the error row of a feed
/// without posts (`.error`): that row stands where the skeleton was, and CoreList reports an edge only on entering it,
/// so every time the row comes back it is entered anew (an empty list has no edges), and its one row also counts as
/// the list growing. A request the server refuses at once (an account not offered the feed) then went out again at
/// once and put the skeleton back, so the list flashed between the two forever. Only Retry asks again, as Added's row
/// does. Under posts (`.loadMoreFailed`) the list keeps its rows, so the edge stays reached and nothing repeats.
public func newsForYouLoadsMoreAtEdge(status: NewsForYouListStatus) -> Bool {
    switch status {
    case .error, .awaitingSnapshot:
        return false
    case .placeholders, .empty, .loadingMore, .loadMoreFailed, .none:
        return true
    }
}

import Foundation
import UIKit

public final class NavigationBarTransitionState {
    public weak var navigationBar: NavigationBar?
    // Internal: `NavigationTransition` is not public, and only the coordinator (in this module)
    // constructs a state. Bars outside Display read role and progress.
    let transition: NavigationTransition
    public let role: NavigationBarTransitionRole
    public let progress: CGFloat

    init(navigationBar: NavigationBar, transition: NavigationTransition, role: NavigationBarTransitionRole, progress: CGFloat) {
        self.navigationBar = navigationBar
        self.transition = transition
        self.role = role
        self.progress = progress
    }
}

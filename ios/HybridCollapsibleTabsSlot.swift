internal import NitroModules
internal import NitroUIRenderer
internal import UIKit

/// A direct child of the shell. NitroUI's layout decides its size; the shell
/// decides where it goes. `setFrame` keeps the size and lets the shell place
/// the view, because the shell re-parents slots into its bands and pager.
final class HybridCollapsibleTabsSlot: HybridCollapsibleTabsSlotSpec {
  typealias AllowedChildrenType = any View

  let view = UIView()
  let layoutNode = LayoutNode()
  var parentReference: (any HybridViewSpec)?
  var gestureRecognizers: [any HybridGestureRecognizerSpec] = []

  weak var host: CollapsibleTabsHostView?

  var kind: CollapsibleTabsSlotKind = .page

  func setFrame(frame: Frame) throws {
    let size = CGSize(width: frame.width, height: frame.height)
    if view.bounds.size != size { view.bounds.size = size }
    if let host {
      host.slotDidResize()
    } else {
      view.center = CGPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
    }
  }
}

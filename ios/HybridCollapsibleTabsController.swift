import NitroModules
import NitroUIRenderer
import UIKit

final class HybridCollapsibleTabsController: HybridCollapsibleTabsControllerSpec {
  private weak var scrollView: UIScrollView?
  private weak var tabBar: UIView?
  private var scrollObservation: NSKeyValueObservation?
  private var boundsObservation: NSKeyValueObservation?
  private var onViewportHeightChange: (any Callback<Double, Void>)?
  private var headerHeight: CGFloat = 0
  private var viewportHeight: CGFloat = 0

  func attach(
    content: any HybridViewSpec,
    tabBar: any HybridViewSpec,
    onViewportHeightChange: any Callback<Double, Void>
  ) throws {
    detach()
    guard let contentView = (content as? any NitroUIRenderer.View)?.view,
          let scroll = contentView.superview as? UIScrollView,
          let bar = (tabBar as? any NitroUIRenderer.View)?.view,
          bar.superview === contentView else {
      return
    }

    scrollView = scroll
    self.tabBar = bar
    self.onViewportHeightChange = onViewportHeightChange
    viewportHeight = scroll.bounds.height
    contentView.bringSubviewToFront(bar)
    scrollObservation = scroll.observe(\.contentOffset) { [weak self] _, _ in
      self?.updateTabBar()
    }
    boundsObservation = scroll.observe(\.bounds) { [weak self] view, _ in
      guard let self, self.viewportHeight != view.bounds.height else { return }
      self.viewportHeight = view.bounds.height
      DispatchQueue.main.async { [weak self, weak view] in
        guard let self, let view, self.scrollView === view else { return }
        self.onViewportHeightChange?.callAndForget(Double(self.viewportHeight))
      }
    }
    updateTabBar()
  }

  func detach() {
    scrollObservation = nil
    boundsObservation = nil
    tabBar?.transform = .identity
    scrollView = nil
    tabBar = nil
    onViewportHeightChange = nil
    viewportHeight = 0
  }

  func setHeaderHeight(height: Double) {
    headerHeight = height
    updateTabBar()
  }

  func getViewportHeight() -> Double {
    Double(scrollView?.bounds.height ?? 0)
  }

  func getScrollOffset() -> Double {
    Double(scrollView?.contentOffset.y ?? 0)
  }

  func scrollTo(offset: Double) {
    guard let scrollView else { return }
    let maximumOffset = max(0, scrollView.contentSize.height - scrollView.bounds.height)
    let target = min(maximumOffset, max(0, offset))
    scrollView.setContentOffset(CGPoint(x: 0, y: target), animated: false)
    updateTabBar()
  }

  private func updateTabBar() {
    guard let scrollView, let tabBar else { return }
    tabBar.transform = CGAffineTransform(translationX: 0, y: max(0, scrollView.contentOffset.y - headerHeight))
  }
}

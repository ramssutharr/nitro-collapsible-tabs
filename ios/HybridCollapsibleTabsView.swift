internal import NitroModules
internal import NitroUIRenderer
internal import UIKit

/// Maps the JavaScript contract onto `CollapsibleTabsHostView` and keeps the
/// shell's children in React's order: the header, tab bar and page slots.
final class HybridCollapsibleTabsView: HybridCollapsibleTabsViewSpec {
  typealias AllowedChildrenType = HybridCollapsibleTabsSlot

  let view = CollapsibleTabsHostView()
  let layoutNode = LayoutNode()
  var parentReference: (any HybridViewSpec)?
  var gestureRecognizers: [any HybridGestureRecognizerSpec] = []

  private var slots: [HybridCollapsibleTabsSlot] = []

  override init() throws {
    try super.init()
    view.onBandsLayout = { [weak self] header, tabBar in
      self?.call(self?.onBandsLayout) { try $0.callSync(Double(header), Double(tabBar)) }
    }
    view.onPageSelected = { [weak self] index in
      self?.call(self?.onPageSelected) { try $0.callSync(Double(index)) }
    }
    view.onPageRevealed = { [weak self] index in
      self?.call(self?.onPageRevealed) { try $0.callSync(Double(index)) }
    }
    view.onCollapsedChange = { [weak self] collapsed in
      self?.call(self?.onCollapsedChange) { try $0.callSync(collapsed) }
    }
    view.onRefresh = { [weak self] in
      self?.call(self?.onRefresh) { try $0.callSync(()) }
    }
  }

  private func call<C>(_ callback: C?, _ body: (C) throws -> Void) {
    guard let callback else { return }
    do {
      try body(callback)
    } catch {
      UIErrorHandler.report(error)
    }
  }

  // MARK: - Children

  func appendChild(child: any HybridViewSpec) throws {
    let slot = try asSlot(child)
    slots.removeAll { $0 === slot }
    slots.append(slot)
    attach(slot)
  }

  func insertBefore(child: any HybridViewSpec, beforeChild: any HybridViewSpec) throws {
    let slot = try asSlot(child)
    guard child !== beforeChild else { return }
    slots.removeAll { $0 === slot }
    let index = slots.firstIndex { $0 === beforeChild } ?? slots.count
    slots.insert(slot, at: index)
    attach(slot)
  }

  func removeChild(child: any HybridViewSpec) throws {
    let slot = try asSlot(child)
    slots.removeAll { $0 === slot }
    slot.host = nil
    slot.parentReference = nil
    slot.view.removeFromSuperview()
    applySlots()
  }

  private func asSlot(_ child: any HybridViewSpec) throws -> HybridCollapsibleTabsSlot {
    guard let slot = child as? HybridCollapsibleTabsSlot else {
      throw RuntimeError("CollapsibleTabsView only accepts CollapsibleTabsSlot children.")
    }
    return slot
  }

  private func attach(_ slot: HybridCollapsibleTabsSlot) {
    slot.parentReference = self
    slot.host = view
    applySlots()
  }

  private func applySlots() {
    view.setHeaderView(slots.first { $0.kind == .header }?.view)
    view.setTabBarView(slots.first { $0.kind == .tabbar }?.view)
    view.setPageViews(slots.filter { $0.kind == .page }.map(\.view))
  }

  // MARK: - Props

  var headerHeight: Double = 0 {
    didSet { view.setHeaderHeight(CGFloat(headerHeight)) }
  }

  var tabBarHeight: Double = 0 {
    didSet { view.setTabBarHeight(CGFloat(tabBarHeight)) }
  }

  var selectedIndex: Double = 0 {
    didSet { view.setSelectedIndex(Int(selectedIndex)) }
  }

  var collapseThreshold: Double = 0 {
    didSet { view.setCollapseThreshold(CGFloat(collapseThreshold)) }
  }

  var collapseMode: CollapseMode = .classic {
    didSet { view.setDirectionMode(collapseMode == .direction) }
  }

  var swipeEnabled = true {
    didSet { view.setSwipeEnabled(swipeEnabled) }
  }

  var pinTabBar = true {
    didSet { view.setPinTabBar(pinTabBar) }
  }

  var allowFullCollapse = true {
    didSet { view.setAllowFullCollapse(allowFullCollapse) }
  }

  var headerMinHeight: Double = 0 {
    didSet { view.setHeaderMinHeight(CGFloat(headerMinHeight)) }
  }

  var refreshEnabled = false {
    didSet { view.setRefreshEnabled(refreshEnabled) }
  }

  var refreshing = false {
    didSet { view.setRefreshing(refreshing) }
  }

  var refreshThreshold: Double = 70 {
    didSet { view.setRefreshThreshold(CGFloat(refreshThreshold)) }
  }

  var refreshIndicatorOffset: Double = 60 {
    didSet { view.setRefreshIndicatorOffset(CGFloat(refreshIndicatorOffset)) }
  }

  var refreshTintColor: Double? {
    didSet { view.setRefreshTintColor(refreshTintColor.flatMap { UInt32(exactly: $0) }.map { UIColor(rgba: $0) }) }
  }

  var refreshBackgroundColor: Double? {
    didSet {
      view.setRefreshBackgroundColor(refreshBackgroundColor.flatMap { UInt32(exactly: $0) }.map { UIColor(rgba: $0) })
    }
  }

  var refreshIndicatorSize: RefreshIndicatorSize = .default {
    didSet { view.setRefreshIndicatorLarge(refreshIndicatorSize == .large) }
  }

  var refreshIndicatorHidden = false {
    didSet { view.setRefreshIndicatorHidden(refreshIndicatorHidden) }
  }

  // MARK: - Callbacks

  var onBandsLayout: (any Callback<(Double, Double), Void>)?
  var onPageSelected: (any Callback<Double, Void>)?
  var onPageRevealed: (any Callback<Double, Void>)?
  var onCollapsedChange: (any Callback<Bool, Void>)?
  var onRefresh: (any Callback<(), Void>)?

  // Per-frame callbacks are wired into the engine only while JavaScript
  // listens, so nothing runs per frame for an unset handler.
  var onPageScroll: (any Callback<(Double, Double), Void>)? {
    didSet {
      guard let callback = onPageScroll else {
        view.onPageScroll = nil
        return
      }
      view.onPageScroll = { [weak self] position, offset in
        self?.call(callback) { try $0.callSync(Double(position), Double(offset)) }
      }
    }
  }

  var onHeaderOffsetChange: (any Callback<(Double, Double, Double), Void>)? {
    didSet {
      guard let callback = onHeaderOffsetChange else {
        view.onHeaderOffsetChange = nil
        return
      }
      view.onHeaderOffsetChange = { [weak self] offset, collapsibleHeight, pull in
        self?.call(callback) { try $0.callSync(Double(offset), Double(collapsibleHeight), Double(pull)) }
      }
    }
  }

  var onScrollOffsetChange: (any Callback<(Double, Double), Void>)? {
    didSet {
      guard let callback = onScrollOffsetChange else {
        view.onScrollOffsetChange = nil
        return
      }
      view.onScrollOffsetChange = { [weak self] index, offset in
        self?.call(callback) { try $0.callSync(Double(index), Double(offset)) }
      }
    }
  }

  // MARK: - Methods

  // Commands move lists and the pager, which call back into JavaScript
  // (onPageSelected, onPageScroll). Run them once the calling JavaScript has
  // returned, so a command issued from an effect never re-enters React
  // mid-commit. Android does the same.
  private func afterCommit(_ work: @escaping (CollapsibleTabsHostView) -> Void) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      work(self.view)
    }
  }

  func scrollToTop(index: Double, animated: Bool) throws {
    afterCommit { $0.scrollToTop(Int(index), animated: animated) }
  }

  func setIndex(index: Double, animated: Bool) throws {
    afterCommit { $0.setIndex(Int(index), animated: animated) }
  }

  func collapse(animated: Bool) throws {
    afterCommit { $0.collapse(animated) }
  }

  func expand(animated: Bool) throws {
    afterCommit { $0.expand(animated) }
  }

  func scrollTabBarTo(x: Double, animated: Bool) throws {
    afterCommit { $0.scrollTabBarTo(CGFloat(x), animated: animated) }
  }

  func getHeaderOffset() throws -> Double {
    Double(view.currentHeaderOffset)
  }

  func getScrollOffset() throws -> Double {
    Double(view.currentScrollOffset)
  }
}

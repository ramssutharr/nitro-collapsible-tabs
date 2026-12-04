internal import UIKit

/// The collapsible-tabs shell on iOS: a collapsing header band and a pinned
/// tab-bar band over a horizontal paging scroll view of tab pages. Counterpart
/// of the Android `CollapsibleTabsHostView`; both implement the contract in
/// `src/specs/CollapsibleTabsView.nitro.ts`.
///
/// Geometry (points, host-relative):
///
///   pager     : bounds. Pages pad their content by headerH + tabH at the top.
///   bandsSlot : frame (0, 0, w, headerH + tabH - offset + pull), clipping.
///               Its bounds origin is (0, offset - pull), so the header and tab
///               bar inside it scroll by exactly the band offset. Shifting the
///               bounds keeps hit-testing honest: nothing below the visible
///               bands belongs to them.
///   offset    : clamp(activePage.contentOffset.y, 0, collapsibleHeight)
///   pull      : max(0, -activePage.contentOffset.y)   (bounce / refresh)
///
/// The offset is read from a key-value observation of the active page's
/// `contentOffset`, which UIKit delivers synchronously inside the setter, so
/// the band position is written before the frame that shows the new offset.
/// The header and the list cannot be a frame apart.
final class CollapsibleTabsHostView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {

  // MARK: - Callbacks into the hybrid view

  var onBandsLayout: ((CGFloat, CGFloat) -> Void)?
  var onPageSelected: ((Int) -> Void)?
  var onPageRevealed: ((Int) -> Void)?
  var onPageScroll: ((Int, CGFloat) -> Void)?
  var onCollapsedChange: ((Bool) -> Void)?
  var onHeaderOffsetChange: ((CGFloat, CGFloat, CGFloat) -> Void)? {
    didSet { if onHeaderOffsetChange != nil { emitHeaderOffset(force: true) } }
  }
  var onScrollOffsetChange: ((Int, CGFloat) -> Void)? {
    didSet { if onScrollOffsetChange != nil { emitScrollOffset(force: true) } }
  }
  var onRefresh: (() -> Void)?

  // MARK: - Native subviews

  private let pager = UIScrollView()
  /// Clips the bands to the part still on screen and shifts them by the band
  /// offset through its bounds origin.
  private let bandsSlot = UIView()
  private let spinner = UIActivityIndicatorView(style: .medium)
  /// The disc behind the spinner. This is what the engine positions and fades.
  private let spinnerDisc = UIView()
  private var pageContainers: [UIView] = []

  // MARK: - Slots

  private weak var headerView: UIView?
  private weak var tabBarView: UIView?
  private var pageViews: [UIView] = []
  private var measuredHeaderHeight: CGFloat = 0
  private var measuredTabBarHeight: CGFloat = 0

  // MARK: - Props

  private var headerHeight: CGFloat = 0
  private var tabBarHeight: CGFloat = 0
  private var pageCount: Int { pageViews.count }
  private var selectedIndex = 0
  private var collapseThreshold: CGFloat = 0
  private var pinTabBar = true
  private var headerMinHeight: CGFloat = 0
  private var allowFullCollapse = true
  private var directionMode = false

  /// How far the bands travel before they are gone. A minimum keeps the
  /// header's bottom strip on screen, and with it the tab bar below, so an
  /// unpinned tab bar cannot collapse either. Otherwise the tab bar is part
  /// of the distance only when it is not pinned.
  private var collapsibleHeight: CGFloat {
    if headerMinHeight > 0 { return max(0, headerHeight - headerMinHeight) }
    return headerHeight + (pinTabBar ? 0 : tabBarHeight)
  }

  // MARK: - State

  private var headerOffset: CGFloat = 0
  private var pull: CGFloat = 0
  /// True while the current over-drag was started by a finger, as opposed to
  /// UIKit's rubber-band bounce after a fling to the top. The bands follow
  /// `pull` either way; only the refresh spinner is gated on this, the way
  /// UIRefreshControl only arms under a finger.
  private var pullFromDrag = false
  /// Last seen offset of the active page, the delta source for direction mode.
  private var lastActiveY: CGFloat = 0
  private var collapsed = false
  private var activeIndex = 0
  private var lastEmittedIndex = -1
  /// Pages already announced as visible. The reveal is emitted once per page.
  private var revealedPages: Set<Int> = []
  /// True between the user's horizontal drag start and the pager settling.
  private var userDragging = false
  /// `collapse()` in direction mode: a scroll only moves the header by its
  /// delta, so the engine lands exactly on the collapse point once the list
  /// reaches it.
  private var pendingCollapse = false

  /// Discovered scroll view per page, validated on use.
  private var pageScrollViews: [Int: WeakBox<UIScrollView>] = [:]
  /// Offsets a page still has to reach (lazy mount, growing content).
  private var pendingSync: [Int: CGFloat] = [:]
  /// Observations of every scroll view this shell drives, keyed by identity.
  private var observations: [ObjectIdentifier: ScrollObservation] = [:]
  /// Extra bottom inset this shell added for `allowFullCollapse`, keyed by the
  /// scroll view rather than the page, so the record follows the inset when a
  /// page's list is replaced or pages are reordered.
  private let collapseSlack = NSMapTable<UIScrollView, NSNumber>.weakToStrongObjects()
  /// True while this view mutates a page's contentInset. UIKit reports a
  /// scroll when an inset changes, which lands back in the collapse engine,
  /// whose clamp heal calls the slack pass again. Unguarded, that loops.
  private var applyingSlack = false
  private var giveUpWork: DispatchWorkItem?
  private var syncRetries = 0
  private var discoveryRetries = 0

  // Pull to refresh
  private var refreshEnabled = false
  private var refreshing = false
  private weak var refreshHost: UIScrollView?
  private var refreshHostOriginalInset: CGFloat = 0
  private var refreshThreshold: CGFloat = 70
  private var refreshBand: CGFloat = 60
  private var spinnerHidden = false

  // Band drag
  private var dragStartOffset: CGFloat = 0
  private var fling: FlingDriver?
  private enum BandPanIntent { case drive, swallow }
  private var bandPanIntent: BandPanIntent?
  /// Translation already spent when the intent committed; the drive measures
  /// from here so nothing jumps on the commit frame.
  private var driveAnchorY: CGFloat = 0
  /// Scroll views UIKit reported as recognising alongside the current band pan.
  private let coRecognisingStrips = NSHashTable<UIScrollView>.weakObjects()
  /// Band strips whose scrolling is suspended for a vertical band pan.
  private let suspendedStrips = NSHashTable<UIScrollView>.weakObjects()

  private var lastEmittedOffset: CGFloat = -1
  private var lastEmittedPull: CGFloat = -1
  private var lastEmittedScrollOffset: CGFloat = .nan

  /// Tolerance for "has this list reached that offset". Band heights are
  /// fractional points, and UIKit snaps a scroll offset to the pixel grid when
  /// it is set, so a target of 223.333 reads back a hair short.
  private static let pixelSlop: CGFloat = 0.5
  private static let syncGiveUp: TimeInterval = 0.4
  private static let maxSyncRetries = 5

  // MARK: - Init

  override init(frame: CGRect) {
    super.init(frame: frame)
    clipsToBounds = true

    pager.isPagingEnabled = true
    pager.showsHorizontalScrollIndicator = false
    pager.showsVerticalScrollIndicator = false
    pager.alwaysBounceHorizontal = false
    pager.bounces = false
    pager.scrollsToTop = false
    pager.contentInsetAdjustmentBehavior = .never
    pager.delegate = self
    pager.delaysContentTouches = false
    addSubview(pager)

    spinner.hidesWhenStopped = false
    spinnerDisc.alpha = 0
    spinnerDisc.backgroundColor = .clear
    spinnerDisc.isUserInteractionEnabled = false
    spinnerDisc.addSubview(spinner)
    addSubview(spinnerDisc)
    layoutSpinnerDisc()

    bandsSlot.clipsToBounds = true
    addSubview(bandsSlot)

    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleBandPan(_:)))
    pan.delegate = self
    pan.cancelsTouchesInView = false
    bandsSlot.addGestureRecognizer(pan)
  }

  required init?(coder: NSCoder) { nil }

  // MARK: - Slots

  func setHeaderView(_ view: UIView?) {
    guard headerView !== view else { return }
    if let old = headerView, old.superview === bandsSlot { old.removeFromSuperview() }
    headerView = view
    if let view { bandsSlot.addSubview(view) }
    slotDidResize()
  }

  func setTabBarView(_ view: UIView?) {
    guard tabBarView !== view else { return }
    if let old = tabBarView, old.superview === bandsSlot { old.removeFromSuperview() }
    tabBarView = view
    // Above the header: an unpinned or partly collapsed tab bar overlaps it.
    if let view { bandsSlot.addSubview(view) }
    slotDidResize()
  }

  /// The page slots in tab order. Containers are reused by position.
  func setPageViews(_ views: [UIView]) {
    let previous = pageViews
    pageViews = views
    while pageContainers.count < views.count {
      let container = UIView()
      container.clipsToBounds = true
      pager.addSubview(container)
      pageContainers.append(container)
    }
    while pageContainers.count > views.count {
      pageContainers.removeLast().removeFromSuperview()
    }
    for (index, view) in views.enumerated() {
      let container = pageContainers[index]
      if view.superview !== container {
        view.removeFromSuperview()
        container.addSubview(view)
      }
      placePageView(view)
      container.alpha = pendingSync[index] == nil ? 1 : 0
    }
    if previous.count != views.count || zip(previous, views).contains(where: { $0 !== $1 }) {
      // Indices now name different pages: forget everything keyed by them.
      pageScrollViews.removeAll()
      pendingSync = pendingSync.filter { $0.key < views.count }
      revealedPages = revealedPages.filter { $0 < views.count }
      if selectedIndex >= views.count { selectedIndex = max(0, views.count - 1) }
      if activeIndex >= views.count { activeIndex = max(0, views.count - 1) }
    }
    setNeedsLayout()
    if bounds.width > 0 { ensureActiveScrollViewObserved() }
  }

  /// A slot's layout size changed. Called from the slot's `setFrame`.
  func slotDidResize() {
    let header = headerView?.bounds.height ?? 0
    let tabBar = tabBarView?.bounds.height ?? 0
    layoutBandSlots()
    for view in pageViews { placePageView(view) }
    guard header != measuredHeaderHeight || tabBar != measuredTabBarHeight else { return }
    measuredHeaderHeight = header
    measuredTabBarHeight = tabBar
    onBandsLayout?(header, tabBar)
  }

  private func layoutBandSlots() {
    let width = bounds.width
    if let header = headerView {
      header.center = CGPoint(x: width / 2, y: header.bounds.height / 2)
    }
    if let tabBar = tabBarView {
      let top = headerView?.bounds.height ?? 0
      tabBar.center = CGPoint(x: width / 2, y: top + tabBar.bounds.height / 2)
    }
  }

  private func placePageView(_ view: UIView) {
    view.center = CGPoint(x: view.bounds.width / 2, y: view.bounds.height / 2)
  }

  // MARK: - Props

  func setHeaderHeight(_ height: CGFloat) {
    guard height != headerHeight else { return }
    headerHeight = height
    setNeedsLayout()
    resyncOffsetToActive()
    // The slack each page needs is measured against the header height.
    applyCollapseSlackToAll()
  }

  func setTabBarHeight(_ height: CGFloat) {
    guard height != tabBarHeight else { return }
    tabBarHeight = height
    setNeedsLayout()
    if !pinTabBar { resyncOffsetToActive() }
    applyBandTransform()
  }

  func setPinTabBar(_ value: Bool) {
    guard value != pinTabBar else { return }
    pinTabBar = value
    resyncOffsetToActive()
    applyCollapseSlackToAll()
  }

  func setHeaderMinHeight(_ value: CGFloat) {
    guard value != headerMinHeight else { return }
    headerMinHeight = value
    setNeedsLayout()
    resyncOffsetToActive()
    applyCollapseSlackToAll()
  }

  func setAllowFullCollapse(_ value: Bool) {
    guard value != allowFullCollapse else { return }
    allowFullCollapse = value
    applyCollapseSlackToAll()
  }

  func setSelectedIndex(_ index: Int) {
    selectedIndex = index
    // Props arrive inside a React commit. Moving the pager emits
    // onPageSelected and onPageScroll back into JavaScript, which must not
    // re-enter React mid-commit; move it once the commit has returned.
    DispatchQueue.main.async { [weak self] in
      guard let self, self.selectedIndex == index else { return }
      self.scrollPager(to: index, animated: self.bounds.width > 0 && self.window != nil)
    }
  }

  func setCollapseThreshold(_ threshold: CGFloat) {
    collapseThreshold = threshold
    updateCollapsed()
  }

  func setDirectionMode(_ value: Bool) {
    guard value != directionMode else { return }
    directionMode = value
    // Re-anchor the delta tracker so the first scroll after a mode change
    // doesn't jump.
    lastActiveY = activeScrollView().map { adjustedY(of: $0) } ?? 0
  }

  func setSwipeEnabled(_ enabled: Bool) {
    pager.isScrollEnabled = enabled
  }

  func setRefreshEnabled(_ value: Bool) {
    refreshEnabled = value
    if !value { endRefresh() }
  }

  func setRefreshing(_ value: Bool) {
    if value { beginRefresh(emit: false) } else { endRefresh() }
  }

  func setRefreshThreshold(_ value: CGFloat) {
    refreshThreshold = max(1, value)
    applyBandTransform()
  }

  /// Takes effect from the next refresh: changing the band mid-refresh would
  /// desync the inset already added.
  func setRefreshIndicatorOffset(_ value: CGFloat) {
    refreshBand = max(0, value)
  }

  func setRefreshTintColor(_ color: UIColor?) {
    spinner.color = color
  }

  func setRefreshBackgroundColor(_ color: UIColor?) {
    spinnerDisc.backgroundColor = color ?? .clear
  }

  func setRefreshIndicatorLarge(_ large: Bool) {
    spinner.style = large ? .large : .medium
    layoutSpinnerDisc()
    applyBandTransform()
  }

  func setRefreshIndicatorHidden(_ hidden: Bool) {
    spinnerHidden = hidden
    spinnerDisc.isHidden = hidden
  }

  /// The header re-measured. Clamping the old offset is not enough: pages
  /// re-pad to the new height while the bands sit at an offset derived from
  /// the old one. Re-derive the offset from the active list instead.
  private func resyncOffsetToActive() {
    guard let sv = activeScrollView() else {
      setHeaderOffsetNow(min(headerOffset, collapsibleHeight))
      return
    }
    let y = adjustedY(of: sv)
    lastActiveY = y
    if directionMode {
      setHeaderOffsetNow(min(headerOffset, collapsibleHeight, max(y, 0)))
    } else {
      setHeaderOffsetNow(bandOffset(for: y))
    }
  }

  // MARK: - Commands
  //
  // Every command goes through the collapse engine. The header is derived
  // from the active list's position, so moving it on its own would desync it
  // from the content; these move the list and let the engine follow.

  func scrollToTop(_ page: Int, animated: Bool) {
    let target = page < 0 ? activeIndex : page
    guard let sv = scrollView(for: target) else { return }
    if target == activeIndex { stopMomentum() }
    pendingCollapse = false
    sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: -sv.adjustedContentInset.top), animated: animated)
  }

  func setIndex(_ index: Int, animated: Bool) {
    guard index >= 0, index < pageCount else { return }
    selectedIndex = index
    scrollPager(to: index, animated: animated && bounds.width > 0 && window != nil)
  }

  func collapse(_ animated: Bool) {
    guard let sv = activeScrollView() else { return }
    stopMomentum()
    // The list must be able to hold the offset before anything scrolls it.
    applyCollapseSlack(to: sv)
    let y = adjustedY(of: sv)
    if y >= collapsibleHeight {
      // Already deep enough. Direction mode may still show the bands, since
      // the offset is not tied to the position there.
      if directionMode {
        if animated { animateHeaderOffset(to: collapsibleHeight) } else { setHeaderOffsetNow(collapsibleHeight) }
      }
      return
    }
    pendingCollapse = directionMode
    let raw = collapsibleHeight - sv.adjustedContentInset.top + refreshInsetApplied(to: sv)
    sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: min(raw, maxOffset(of: sv))), animated: animated)
  }

  func expand(_ animated: Bool) {
    pendingCollapse = false
    guard directionMode else {
      scrollToTop(-1, animated: animated)
      return
    }
    if animated { animateHeaderOffset(to: 0) } else { setHeaderOffsetNow(0) }
    if let sv = activeScrollView() { lastActiveY = adjustedY(of: sv) }
  }

  func scrollTabBarTo(_ x: CGFloat, animated: Bool) {
    guard let tabBar = tabBarView,
          let strip = Self.firstScrollView(in: tabBar, where: { $0.isHorizontalScroller }) else { return }
    let maxX = max(0, strip.contentSize.width + strip.adjustedContentInset.right - strip.bounds.width)
    let target = min(max(x, -strip.adjustedContentInset.left), maxX)
    strip.setContentOffset(CGPoint(x: target, y: strip.contentOffset.y), animated: animated)
  }

  var currentHeaderOffset: CGFloat { headerOffset }

  var currentScrollOffset: CGFloat {
    guard let sv = pageScrollViews[activeIndex]?.value else { return 0 }
    return adjustedY(of: sv)
  }

  // MARK: - Layout

  /// Every touch lands here first, so it is where a finger stops a
  /// band-driven fling and where a page's list gets its range re-asserted
  /// before a gesture can be measured against it.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let hit = super.hitTest(point, with: event)
    // A band fling runs on our display link, not UIKit's deceleration, so
    // nothing else stops it when the next finger lands on the list.
    fling?.stop()
    fling = nil
    if bandsSlot.bounds.contains(convert(point, to: bandsSlot)) {
      // A touch on a band stops the page's momentum, exactly as a touch on the
      // list itself would.
      stopMomentum()
      // Lock a horizontal strip under the finger to one axis before any
      // recogniser can begin.
      horizontalScrollView(under: convert(point, to: bandsSlot), in: bandsSlot)?
        .isDirectionalLockEnabled = true
    }
    // A page's list can be replaced without the page itself remounting. The
    // new list is not observed, so its scrolls never reach the engine. A touch
    // is the earliest moment that matters; re-resolving walks the page's tree
    // only when the cache is stale.
    let cached = pageScrollViews[activeIndex]?.value
    if cached == nil || cached?.window == nil { _ = activeScrollView() }
    if let sv = pageScrollViews[activeIndex]?.value, sv.window != nil, allowFullCollapse {
      applyCollapseSlack(to: sv)
    }
    return hit
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = bounds.width
    let h = bounds.height
    pager.frame = bounds
    pager.contentSize = CGSize(width: w * CGFloat(pageCount), height: h)
    for (i, container) in pageContainers.enumerated() {
      container.bounds = CGRect(x: 0, y: 0, width: w, height: h)
      container.center = CGPoint(x: CGFloat(i) * w + w / 2, y: h / 2)
    }
    layoutBandSlots()
    applyBandTransform()
    // A paging scroll view does not re-snap by itself after a size change.
    if w > 0, pager.contentOffset.x != CGFloat(selectedIndex) * w, !userDragging {
      pager.contentOffset = CGPoint(x: CGFloat(selectedIndex) * w, y: 0)
    }
    // Late activation for a shell that mounted straight onto a non-zero tab:
    // props arrive before the first layout, so `setSelectedIndex` ran at zero
    // width and could not activate the page it pinned.
    if w > 0, !userDragging, activeIndex != selectedIndex,
       selectedIndex >= 0, selectedIndex < pageCount,
       pager.contentOffset.x == CGFloat(selectedIndex) * w {
      activate(selectedIndex)
    }
    if w > 0 { ensureActiveScrollViewObserved() }
    // The viewport height feeds every page's slack.
    if h > 0 { applyCollapseSlackToAll() }
  }

  private func layoutSpinnerDisc() {
    let side: CGFloat = spinner.style == .large ? 56 : 40
    spinnerDisc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
    spinnerDisc.layer.cornerRadius = side / 2
    spinner.center = CGPoint(x: side / 2, y: side / 2)
  }

  /// Puts the bands where the offset says. The slot shrinks to what is still
  /// visible and shifts its bounds origin by the offset, so its header and tab
  /// bar scroll without being moved one by one.
  private func applyBandTransform() {
    let w = bounds.width
    let visible = max(0, headerHeight + tabBarHeight - headerOffset + pull)
    let slotBounds = CGRect(x: 0, y: headerOffset - pull, width: w, height: visible)
    if bandsSlot.bounds != slotBounds { bandsSlot.bounds = slotBounds }
    let center = CGPoint(x: w / 2, y: visible / 2)
    if bandsSlot.center != center { bandsSlot.center = center }
    // A momentum bounce moves the bands but must not show the spinner.
    let visiblePull = pullFromDrag ? max(pull, 0) : 0
    spinnerDisc.center = CGPoint(x: w / 2, y: refreshing ? refreshBand / 2 : visiblePull / 2)
    if !refreshing {
      spinnerDisc.alpha = refreshEnabled ? min(1, visiblePull / refreshThreshold) : 0
      spinnerDisc.transform = CGAffineTransform(rotationAngle: visiblePull / refreshThreshold * .pi)
    }
    // Keep the active list's scroll indicator below the bands.
    if let sv = pageScrollViews[activeIndex]?.value {
      let inset = max(0, headerHeight + tabBarHeight - headerOffset)
      if sv.verticalScrollIndicatorInsets.top != inset { sv.verticalScrollIndicatorInsets.top = inset }
    }
    emitHeaderOffset()
  }

  /// The active list's own offset, one event per change, read from the same
  /// callback that moves the bands.
  private func emitScrollOffset(force: Bool = false) {
    guard let emit = onScrollOffsetChange else { return }
    guard let sv = pageScrollViews[activeIndex]?.value, sv.window != nil else { return }
    let y = adjustedY(of: sv)
    guard force || y != lastEmittedScrollOffset else { return }
    lastEmittedScrollOffset = y
    emit(activeIndex, y)
  }

  /// One event per change of the band position, never per frame at rest.
  private func emitHeaderOffset(force: Bool = false) {
    guard let emit = onHeaderOffsetChange else { return }
    guard force || headerOffset != lastEmittedOffset || pull != lastEmittedPull else { return }
    lastEmittedOffset = headerOffset
    lastEmittedPull = pull
    emit(headerOffset, collapsibleHeight, pull)
  }

  /// The band offset a list offset maps to in classic mode: clamped to the
  /// travel and snapped onto its ends within a pixel. A page parked at the
  /// collapse point reads back a hair under it, and a header derived from that
  /// raw value would not count as fully collapsed, which is the test that lets
  /// a neighbouring page keep a deeper scroll.
  private func bandOffset(for y: CGFloat) -> CGFloat {
    let clamped = min(max(y, 0), collapsibleHeight)
    if clamped >= collapsibleHeight - Self.pixelSlop { return collapsibleHeight }
    if clamped <= Self.pixelSlop { return 0 }
    return clamped
  }

  // MARK: - Collapse engine

  /// Every observed page scroll view reports here; only the active page drives.
  fileprivate func pageScrollViewDidScroll(_ scrollView: UIScrollView) {
    guard scrollView === activeScrollView() else { return }
    var y = clampedY(of: scrollView)
    // A scroll the page could not hold is a layout clamp, not the user: when
    // a page's content is laid out again, the range allowFullCollapse gave it
    // can briefly disappear and the offset is clamped to what is left.
    // Following that would spring the header open the moment a tab's content
    // changes. Re-apply the slack and put the offset back instead.
    if allowFullCollapse, y < headerOffset - Self.pixelSlop,
       maxOffset(of: scrollView) < headerOffset - Self.pixelSlop {
      applyCollapseSlack(to: scrollView)
      if maxOffset(of: scrollView) >= headerOffset - Self.pixelSlop {
        let restored = headerOffset - scrollView.adjustedContentInset.top + refreshInsetApplied(to: scrollView)
        scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: restored)
        y = clampedY(of: scrollView)
      }
    }
    var target: CGFloat
    if directionMode {
      // Follow the scroll delta: any up-scroll reveals the header, any
      // down-scroll hides it; pinned open at the very top. The offset only
      // grows at the content's own rate from the top, so offset <= y holds
      // and the content never leaves a gap under the tab bar.
      let dy = y - lastActiveY
      target = y <= 0 ? 0 : min(max(headerOffset + dy, 0), collapsibleHeight)
    } else {
      target = bandOffset(for: y)
    }
    lastActiveY = y
    if pendingCollapse, y >= collapsibleHeight {
      pendingCollapse = false
      target = collapsibleHeight
    }
    // While the active page is still catching up to the header, a clamped
    // offset must not pop the header open.
    if pendingSync[activeIndex] != nil, target < headerOffset - Self.pixelSlop { return }
    pull = max(0, -adjustedY(of: scrollView))
    if pull > 0 {
      if scrollView.isTracking || bandPanIntent == .drive { pullFromDrag = true }
    } else {
      pullFromDrag = false
    }
    setHeaderOffsetNow(target)
    emitScrollOffset()
  }

  /// `adjustedY`, held inside the page's real range. A bounce at the bottom
  /// springs the offset back down, which in direction mode would read as the
  /// user scrolling up and reveal the header at every fling to the end.
  private func clampedY(of scrollView: UIScrollView) -> CGFloat {
    let y = adjustedY(of: scrollView)
    let top = scrollView.adjustedContentInset.top - refreshInsetApplied(to: scrollView)
    let maxY = max(0, maxOffset(of: scrollView) + top)
    return min(max(y, 0), maxY)
  }

  /// The list's offset from its content top. `adjustedContentInset`, not
  /// `contentInset`: UIKit clamps against the adjusted value, and safe-area
  /// handling lives in the difference.
  private func adjustedY(of scrollView: UIScrollView) -> CGFloat {
    scrollView.contentOffset.y + scrollView.adjustedContentInset.top - refreshInsetApplied(to: scrollView)
  }

  fileprivate func pageScrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    fling?.stop()
    fling = nil
  }

  fileprivate func pageScrollViewDidEndDragging(_ scrollView: UIScrollView) {
    guard scrollView === activeScrollView() else { return }
    if refreshEnabled, !refreshing, pullFromDrag, pull >= refreshThreshold {
      beginRefresh(emit: true)
    }
  }

  fileprivate func pageScrollViewContentSizeDidChange(_ scrollView: UIScrollView) {
    applyCollapseSlack(to: scrollView)
    if let page = page(of: scrollView), pendingSync[page] != nil { trySync(page) }
  }

  private func setHeaderOffsetNow(_ offset: CGFloat) {
    headerOffset = offset
    applyBandTransform()
    updateCollapsed()
  }

  private func animateHeaderOffset(to offset: CGFloat) {
    guard offset != headerOffset else { return }
    UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
      self.setHeaderOffsetNow(offset)
    }
  }

  private func updateCollapsed() {
    let next = headerOffset > collapseThreshold
    guard next != collapsed else { return }
    collapsed = next
    onCollapsedChange?(next)
  }

  // MARK: - Page scroll views

  private func page(of view: UIView) -> Int? {
    for (index, container) in pageContainers.enumerated() where view.isDescendant(of: container) {
      return index
    }
    return nil
  }

  private func scrollView(for page: Int) -> UIScrollView? {
    if let cached = pageScrollViews[page]?.value, cached.window != nil,
       page < pageContainers.count, cached.isDescendant(of: pageContainers[page]),
       !cached.isHorizontalScroller {
      return cached
    }
    pageScrollViews[page] = nil
    guard page >= 0, page < pageViews.count else { return nil }
    guard let found = Self.firstScrollView(in: pageViews[page], where: { !$0.isHorizontalScroller }) else {
      return nil
    }
    pageScrollViews[page] = WeakBox(found)
    observe(found)
    // Lock a page's list to one axis per drag: a page lives inside a
    // horizontal pager, and every horizontal swipe carries vertical drift.
    found.isDirectionalLockEnabled = true
    // The pager owns the status-bar tap only through the active list.
    found.scrollsToTop = page == activeIndex
    applyCollapseSlack(to: found)
    return found
  }

  private func observe(_ scrollView: UIScrollView) {
    let key = ObjectIdentifier(scrollView)
    if let existing = observations[key], existing.scrollView === scrollView { return }
    observations[key] = ScrollObservation(scrollView: scrollView, host: self)
    // Drop observations of views that are gone.
    observations = observations.filter { $0.value.scrollView != nil }
  }

  /// Breadth first, so a nested list inside a cell never wins.
  private static func firstScrollView(in root: UIView, where accept: (UIScrollView) -> Bool) -> UIScrollView? {
    var queue: [UIView] = [root]
    var index = 0
    while index < queue.count, index < 4000 {
      let view = queue[index]
      index += 1
      if let scroll = view as? UIScrollView, accept(scroll) { return scroll }
      queue.append(contentsOf: view.subviews)
    }
    return nil
  }

  private func activeScrollView() -> UIScrollView? { scrollView(for: activeIndex) }

  /// A page's list mounts after its slot, so resolve the active page's scroll
  /// view eagerly, retrying briefly for late mounts.
  private func ensureActiveScrollViewObserved(reset: Bool = true) {
    if reset { discoveryRetries = 0 }
    if let sv = activeScrollView() {
      // A page that mounted after it became active may still owe its sync
      // (and be hidden until it lands).
      if pendingSync[activeIndex] != nil { trySync(activeIndex) }
      lastActiveY = adjustedY(of: sv)
      return
    }
    guard discoveryRetries < 30 else { return }
    discoveryRetries += 1
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
      self?.ensureActiveScrollViewObserved(reset: false)
    }
  }

  // MARK: - Full collapse on short pages

  private func appliedSlack(_ sv: UIScrollView) -> CGFloat {
    CGFloat(collapseSlack.object(forKey: sv)?.doubleValue ?? 0)
  }

  private func setAppliedSlack(_ sv: UIScrollView, _ value: CGFloat) {
    if value == 0 {
      collapseSlack.removeObject(forKey: sv)
    } else {
      collapseSlack.setObject(NSNumber(value: Double(value)), forKey: sv)
    }
  }

  /// A page shorter than the viewport plus the header has nothing to scroll,
  /// so the header cannot be pushed away on that tab. Hand it exactly the
  /// range it is missing as bottom `contentInset`, which UIKit's clamping and
  /// deceleration honour. Bottom inset never moves content or the current
  /// offset, so applying it is invisible until the user scrolls.
  private func applyCollapseSlack(to sv: UIScrollView) {
    guard !applyingSlack else { return }
    let applied = appliedSlack(sv)
    guard allowFullCollapse else {
      if applied != 0 {
        applyingSlack = true
        sv.contentInset.bottom -= applied
        applyingSlack = false
        setAppliedSlack(sv, 0)
      }
      return
    }
    guard sv.bounds.height > 0 else { return }
    // The page's own range, without our slack. Negative when the content is
    // shorter than the viewport, and that shortfall counts.
    let natural = sv.contentSize.height + (sv.adjustedContentInset.bottom - applied) - sv.bounds.height
    // Never more than one header plus one viewport, so a disagreement between
    // what we write and what UIKit stores cannot compound.
    let needed = min(max(0, collapsibleHeight - natural), collapsibleHeight + sv.bounds.height)
    guard abs(needed - applied) > 0.5 else { return }
    applyingSlack = true
    sv.contentInset.bottom += needed - applied
    applyingSlack = false
    setAppliedSlack(sv, needed)
  }

  private func applyCollapseSlackToAll() {
    for box in pageScrollViews.values {
      guard let sv = box.value else { continue }
      applyCollapseSlack(to: sv)
    }
  }

  /// A neighbour must show its content at the height the header is at:
  /// fully collapsed means the page's own scroll, but never above the collapse
  /// point; otherwise exactly the header offset.
  private func syncPageToHeader(_ page: Int) {
    guard page >= 0, page < pageCount, page != activeIndex else { return }
    guard let sv = scrollView(for: page) else {
      // Content that has not mounted yet starts at its top, which is right
      // while the header is open; only a collapsed header owes it a sync.
      setPendingSync(page, headerOffset > Self.pixelSlop ? headerOffset : nil)
      return
    }
    // Give the page its range before anything scrolls it, or the offset
    // clamps and the collapse is lost exactly when switching to a short tab.
    applyCollapseSlack(to: sv)
    let current = adjustedY(of: sv)
    let desired: CGFloat
    if directionMode {
      // Align to the header; a page left deeper would show content behind it.
      desired = headerOffset
    } else {
      desired = headerOffset >= collapsibleHeight - Self.pixelSlop ? max(current, collapsibleHeight) : headerOffset
    }
    if abs(current - desired) > 0.01 {
      sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: desired - sv.adjustedContentInset.top)
    }
    sv.verticalScrollIndicatorInsets.top = max(0, headerHeight + tabBarHeight - headerOffset)
    setPendingSync(page, adjustedY(of: sv) < desired - Self.pixelSlop ? desired : nil)
  }

  /// A page that still owes a sync is not where the header says it is. Hide
  /// it until the sync lands (or is conceded) so its content is only ever seen
  /// in the right place.
  private func setPendingSync(_ page: Int, _ value: CGFloat?) {
    pendingSync[page] = value
    guard page >= 0, page < pageContainers.count else { return }
    pageContainers[page].alpha = value == nil ? 1 : 0
  }

  private func trySync(_ page: Int) {
    guard let desired = pendingSync[page] else { return }
    guard let sv = scrollView(for: page) else {
      if page == activeIndex { scheduleGiveUp() }
      return
    }
    applyCollapseSlack(to: sv)
    if adjustedY(of: sv) < desired - Self.pixelSlop {
      sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: desired - sv.adjustedContentInset.top)
    }
    if adjustedY(of: sv) >= desired - Self.pixelSlop {
      setPendingSync(page, nil)
      if page == activeIndex { giveUpWork?.cancel() }
    } else {
      setPendingSync(page, desired)
      if page == activeIndex { scheduleGiveUp() }
    }
  }

  private func scheduleGiveUp() {
    giveUpWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.runGiveUp() }
    giveUpWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.syncGiveUp, execute: work)
  }

  /// The active page still has not reached the header offset. Under
  /// `allowFullCollapse` it is normally still mounting, so retry for a while.
  /// If it never catches up, concede: a header collapsed over a page sitting
  /// at its top shows as a gap under the tab bar.
  private func runGiveUp() {
    guard let desired = pendingSync[activeIndex] else {
      syncRetries = 0
      return
    }
    if allowFullCollapse, let sv = scrollView(for: activeIndex), sv.bounds.height > 0 {
      applyCollapseSlack(to: sv)
      if adjustedY(of: sv) < desired - Self.pixelSlop {
        sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: desired - sv.adjustedContentInset.top)
      }
      if adjustedY(of: sv) >= desired - Self.pixelSlop {
        setPendingSync(activeIndex, nil)
        syncRetries = 0
        return
      }
    }
    if allowFullCollapse, syncRetries < Self.maxSyncRetries {
      syncRetries += 1
      scheduleGiveUp()
      return
    }
    syncRetries = 0
    setPendingSync(activeIndex, nil)
    reconcileHeaderToActive()
  }

  /// The page that became active decides the header; a page too short to
  /// hold the offset eases the header to what it can.
  private func reconcileHeaderToActive() {
    guard let sv = activeScrollView() else {
      // Anchor the delta to the header itself, so the first scroll on this
      // page is a delta of zero.
      lastActiveY = headerOffset
      if headerOffset > 0 {
        setPendingSync(activeIndex, headerOffset)
        scheduleGiveUp()
      }
      return
    }
    // Re-anchor before any early return: a stale anchor from the previous tab
    // turns the first scroll here into a large phantom delta.
    lastActiveY = adjustedY(of: sv)
    if pendingSync[activeIndex] != nil {
      trySync(activeIndex)
      if pendingSync[activeIndex] != nil {
        scheduleGiveUp()
        return
      }
    }
    let y = lastActiveY
    let target: CGFloat
    if directionMode {
      target = y < headerOffset - Self.pixelSlop ? bandOffset(for: y) : headerOffset
    } else {
      target = bandOffset(for: y)
    }
    if target != headerOffset { animateHeaderOffset(to: target) }
  }

  // MARK: - Pager

  private func scrollPager(to index: Int, animated: Bool) {
    let w = bounds.width
    guard w > 0, index >= 0, index < max(pageCount, 1) else { return }
    let x = CGFloat(index) * w
    guard pager.contentOffset.x != x else {
      if activeIndex != index { activate(index) }
      return
    }
    pager.setContentOffset(CGPoint(x: x, y: 0), animated: animated)
    if !animated { activate(index) }
  }

  private func pagerDidScroll() {
    let w = bounds.width
    guard w > 0 else { return }
    let position = Int(floor(pager.contentOffset.x / w))
    let peeking = pager.contentOffset.x - CGFloat(position) * w > 0
    syncPageToHeader(position)
    if peeking { syncPageToHeader(position + 1) }
    // Announce a page the instant any sliver of it is on screen, so a lazy
    // page mounts and aligns while it is still sliding in.
    revealPage(position)
    if peeking { revealPage(position + 1) }
    if let emit = onPageScroll {
      let fraction = pager.contentOffset.x / w - CGFloat(position)
      emit(position, min(max(fraction, 0), 1))
    }
  }

  private func revealPage(_ page: Int) {
    guard page >= 0, page < pageCount, !revealedPages.contains(page) else { return }
    revealedPages.insert(page)
    onPageRevealed?(page)
  }

  private func activate(_ index: Int) {
    pageScrollViews[activeIndex]?.value?.scrollsToTop = false
    activeIndex = index
    selectedIndex = index
    pageScrollViews[activeIndex]?.value?.scrollsToTop = true
    ensureActiveScrollViewObserved()
    // `pull` is only written from the active page's callback, so a page held
    // open by a refresh would hand its pull to the next tab. Re-read it.
    syncPullToActive()
    reconcileHeaderToActive()
    if lastEmittedIndex != index {
      lastEmittedIndex = index
      onPageSelected?(index)
    }
    emitScrollOffset(force: true)
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    if scrollView === pager { pagerDidScroll() }
  }

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    if scrollView === pager { userDragging = true }
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
    guard scrollView === pager else { return }
    userDragging = false
    settlePager()
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    guard scrollView === pager, !decelerate else { return }
    userDragging = false
    settlePager()
  }

  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
    guard scrollView === pager else { return }
    settlePager()
  }

  private func settlePager() {
    let w = bounds.width
    guard w > 0 else { return }
    let index = Int((pager.contentOffset.x / w).rounded())
    activate(min(max(index, 0), max(pageCount - 1, 0)))
  }

  // MARK: - Pull to refresh

  private func refreshInsetApplied(to scrollView: UIScrollView) -> CGFloat {
    refreshing && refreshHost === scrollView ? refreshBand : 0
  }

  private func beginRefresh(emit: Bool) {
    guard refreshEnabled, !refreshing else { return }
    refreshing = true
    spinnerDisc.alpha = 1
    spinnerDisc.transform = .identity
    spinnerDisc.center = CGPoint(x: bounds.width / 2, y: refreshBand / 2)
    spinner.startAnimating()
    if let sv = activeScrollView() {
      refreshHost = sv
      refreshHostOriginalInset = sv.contentInset.top
      sv.contentInset.top = refreshHostOriginalInset + refreshBand
      // Hold the list open by the spinner band; the bands follow via `pull`.
      if sv.contentOffset.y > -refreshBand, !sv.isDragging {
        sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: -refreshBand - refreshHostOriginalInset), animated: true)
      }
    }
    if emit { onRefresh?() }
  }

  private func endRefresh() {
    guard refreshing else { return }
    refreshing = false
    spinner.stopAnimating()
    guard let sv = refreshHost else {
      pull = 0
      applyBandTransform()
      return
    }
    refreshHost = nil
    let original = refreshHostOriginalInset
    if sv !== pageScrollViews[activeIndex]?.value { syncPullToActive() }
    UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut]) {
      sv.contentInset.top = original
      if sv.contentOffset.y < -original, !sv.isDragging {
        sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: -original)
      }
      self.spinnerDisc.alpha = 0
    }
  }

  private func syncPullToActive() {
    if let sv = pageScrollViews[activeIndex]?.value, sv.window != nil {
      pull = max(0, -adjustedY(of: sv))
    } else {
      pull = 0
    }
    pullFromDrag = false
    applyBandTransform()
  }

  // MARK: - Band drag → list scroll

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan.view === bandsSlot else {
      return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    // In the slot's own coordinates, which include the band offset, the header
    // is everything above its height.
    let onHeader = pan.location(in: bandsSlot).y < measuredHeaderHeight
    // Translation, not velocity: the decision is made once per gesture, and
    // one jitter frame of velocity flips it. Velocity is only the fallback for
    // a flick so fast no translation has accumulated.
    let t = pan.translation(in: self)
    let v = pan.velocity(in: self)
    let dx = max(abs(t.x), abs(t.y)) >= 2 ? abs(t.x) : abs(v.x)
    let dy = max(abs(t.x), abs(t.y)) >= 2 ? abs(t.y) : abs(v.y)
    // A horizontal list inside either band (a chip row in the header, the tab
    // strip) owns its sideways gesture; a vertical drag on it is still the
    // page's, so it never becomes a dead zone for scrolling.
    if let strip = horizontalScrollView(under: pan.location(in: bandsSlot), in: bandsSlot) {
      let vertical = dy > dx
      if vertical { suspendStrip(strip) }
      return vertical
    }
    // The header takes any direction: vertical drags scroll the page and
    // horizontal ones are swallowed. The tab bar takes vertical drags only.
    return onHeader ? true : dy > dx * 1.5
  }

  /// The horizontally scrollable view under this point, walking up from the
  /// hit view: a horizontal scroller anywhere in that chain owns the gesture.
  private func horizontalScrollView(under point: CGPoint, in view: UIView) -> UIScrollView? {
    guard let hit = view.hitTest(point, with: nil) else { return nil }
    var candidate: UIView? = hit
    while let current = candidate, current !== view {
      // A strip we suspended is still a strip; only one the app disabled is not.
      if let scroll = current as? UIScrollView,
         scroll.isScrollEnabled || suspendedStrips.contains(scroll),
         scroll.contentSize.width > scroll.bounds.width + 1 {
        return scroll
      }
      candidate = current.superview
    }
    return nil
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                         shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
    if other is UIPanGestureRecognizer, let sv = other.view as? UIScrollView, sv.isDescendant(of: bandsSlot) {
      if bandPanIntent == .drive {
        suspendStrip(sv)
      } else {
        coRecognisingStrips.add(sv)
      }
    }
    return true
  }

  /// Never suspends a strip that was already disabled: that one belongs to
  /// the app, and re-enabling it would hand back scrolling it turned off.
  private func suspendStrip(_ strip: UIScrollView) {
    guard strip.isScrollEnabled else { return }
    strip.isScrollEnabled = false
    suspendedStrips.add(strip)
  }

  private func restoreSuspendedStrips() {
    for strip in suspendedStrips.allObjects { strip.isScrollEnabled = true }
    suspendedStrips.removeAllObjects()
  }

  @objc private func handleBandPan(_ pan: UIPanGestureRecognizer) {
    if pan.state == .ended || pan.state == .cancelled || pan.state == .failed {
      restoreSuspendedStrips()
      coRecognisingStrips.removeAllObjects()
    }
    switch pan.state {
    case .began:
      bandPanIntent = nil
      stopMomentum()
      commitBandPanIntent(pan)
    case .changed:
      if bandPanIntent == nil { commitBandPanIntent(pan) }
      guard bandPanIntent == .drive, let sv = activeScrollView() else { return }
      let raw = dragStartOffset - (pan.translation(in: self).y - driveAnchorY)
      sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: clampForDrag(raw, in: sv))
    case .ended, .cancelled, .failed:
      let intent = bandPanIntent
      bandPanIntent = nil
      guard intent == .drive, let sv = activeScrollView() else { return }
      let velocity = -pan.velocity(in: self).y
      let top = -sv.adjustedContentInset.top
      if sv.contentOffset.y < top {
        if refreshEnabled, !refreshing, pullFromDrag, pull >= refreshThreshold {
          beginRefresh(emit: true)
        } else if !refreshing {
          sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: top), animated: true)
        }
      } else {
        startFling(sv, velocity: velocity)
      }
    default:
      break
    }
  }

  private func commitBandPanIntent(_ pan: UIPanGestureRecognizer) {
    let t = pan.translation(in: self)
    let v = pan.velocity(in: self)
    guard max(abs(t.x), abs(t.y)) >= 4 || max(abs(v.x), abs(v.y)) >= 120 else { return }
    let horizontal = max(abs(t.x), abs(t.y)) >= 4 ? abs(t.x) > abs(t.y) : abs(v.x) > abs(v.y)
    if horizontal {
      // Inert by design on the header: a mostly horizontal drag must never
      // drive the page with its vertical drift.
      bandPanIntent = .swallow
      return
    }
    guard let sv = activeScrollView() else { return }
    bandPanIntent = .drive
    for strip in coRecognisingStrips.allObjects { suspendStrip(strip) }
    dragStartOffset = sv.contentOffset.y
    driveAnchorY = t.y
  }

  /// Stops a band fling and the active list's own deceleration: a touch on a
  /// band means "hold still" just like a touch on the list.
  private func stopMomentum() {
    fling?.stop()
    fling = nil
    guard let sv = pageScrollViews[activeIndex]?.value, sv.isDecelerating else { return }
    sv.setContentOffset(sv.contentOffset, animated: false)
  }

  /// The largest raw `contentOffset.y` UIKit allows.
  private func maxOffset(of sv: UIScrollView) -> CGFloat {
    max(-sv.adjustedContentInset.top, sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
  }

  private func clampForDrag(_ y: CGFloat, in sv: UIScrollView) -> CGFloat {
    let top = -sv.adjustedContentInset.top
    if y < top { return top + (y - top) * 0.5 } // rubber band into the pull region
    return min(y, maxOffset(of: sv))
  }

  private func startFling(_ sv: UIScrollView, velocity: CGFloat) {
    guard abs(velocity) > 50 else { return }
    let driver = FlingDriver(
      velocity: velocity,
      minOffset: -sv.adjustedContentInset.top,
      maxOffset: maxOffset(of: sv)
    ) { [weak sv] y in
      guard let sv else { return false }
      sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: y)
      return true
    } offset: { [weak sv] in sv?.contentOffset.y ?? 0 }
    fling = driver
    driver.start()
  }
}

// MARK: - Helpers

private extension UIScrollView {
  /// Scrolls sideways only: a horizontal collection view, or content wider
  /// than the viewport and no taller than it.
  var isHorizontalScroller: Bool {
    if let collection = self as? UICollectionView,
       let flow = collection.collectionViewLayout as? UICollectionViewFlowLayout {
      return flow.scrollDirection == .horizontal
    }
    return contentSize.width > bounds.width + 0.5 && contentSize.height <= bounds.height + 0.5
  }
}

private final class WeakBox<T: AnyObject> {
  weak var value: T?
  init(_ value: T) { self.value = value }
}

/// Observes one page scroll view: its offset (synchronously, inside UIKit's
/// setter), its content size, and the start and end of its drags. NitroUI's
/// lists are their own delegates, so observation never takes the delegate.
private final class ScrollObservation: NSObject {
  weak var scrollView: UIScrollView?
  private weak var host: CollapsibleTabsHostView?
  private var offset: NSKeyValueObservation?
  private var size: NSKeyValueObservation?

  init(scrollView: UIScrollView, host: CollapsibleTabsHostView) {
    self.scrollView = scrollView
    self.host = host
    super.init()
    offset = scrollView.observe(\.contentOffset, options: []) { [weak self] view, _ in
      guard let host = self?.host, view.isDescendant(of: host) else { return }
      host.pageScrollViewDidScroll(view)
    }
    size = scrollView.observe(\.contentSize, options: [.old, .new]) { [weak self] view, change in
      guard change.oldValue != change.newValue, let host = self?.host, view.isDescendant(of: host) else { return }
      host.pageScrollViewContentSizeDidChange(view)
    }
    scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
  }

  deinit {
    offset?.invalidate()
    size?.invalidate()
    scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(handlePan(_:)))
  }

  @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
    guard let view = scrollView, let host, view.isDescendant(of: host) else { return }
    switch pan.state {
    case .began: host.pageScrollViewWillBeginDragging(view)
    case .ended, .cancelled: host.pageScrollViewDidEndDragging(view)
    default: break
    }
  }
}

/// Deceleration for a band-driven drag. A `UIView` animation of
/// `contentOffset` would not report each frame, so the header would stop
/// following; the fling is stepped on a display link and each step goes
/// through the `contentOffset` setter, at UIScrollView's normal rate.
private final class FlingDriver: NSObject {
  private var velocity: CGFloat
  private let minOffset: CGFloat
  private let maxOffset: CGFloat
  private let apply: (CGFloat) -> Bool
  private let offset: () -> CGFloat
  private var link: CADisplayLink?
  private var lastTime: CFTimeInterval = 0
  private let rate = UIScrollView.DecelerationRate.normal.rawValue

  init(velocity: CGFloat, minOffset: CGFloat, maxOffset: CGFloat,
       apply: @escaping (CGFloat) -> Bool, offset: @escaping () -> CGFloat) {
    self.velocity = velocity
    self.minOffset = minOffset
    self.maxOffset = maxOffset
    self.apply = apply
    self.offset = offset
    super.init()
  }

  func start() {
    lastTime = CACurrentMediaTime()
    link = CADisplayLink(target: self, selector: #selector(tick))
    link?.add(to: .main, forMode: .common)
  }

  func stop() {
    link?.invalidate()
    link = nil
  }

  @objc private func tick(_ link: CADisplayLink) {
    let now = link.timestamp
    let dt = max(0, now - lastTime)
    lastTime = now
    let next = offset() + velocity * CGFloat(dt)
    velocity *= pow(rate, CGFloat(dt * 1000))
    let clamped = min(max(next, minOffset), maxOffset)
    if !apply(clamped) || clamped != next || abs(velocity) < 20 {
      stop()
    }
  }
}

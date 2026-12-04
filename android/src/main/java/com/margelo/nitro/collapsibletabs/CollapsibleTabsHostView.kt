package com.margelo.nitro.collapsibletabs

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Color
import android.util.SparseArray
import android.util.SparseIntArray
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.view.animation.DecelerateInterpolator
import androidx.core.util.forEach
import androidx.recyclerview.widget.RecyclerView
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout
import androidx.viewpager2.widget.ViewPager2
import com.margelo.nitro.renderer.ViewState
import java.util.ArrayDeque
import java.util.WeakHashMap
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The collapsible-tabs shell on Android: a collapsing header band and a pinned
 * tab-bar band over a ViewPager2 of NitroUI pages.
 *
 * Geometry (px, host-relative):
 *
 *   pager     : (0, 0, w, h). Pages pad their content by headerH + tabH.
 *   bandsSlot : (0, 0, w, headerH + tabH - offset). Clips the bands.
 *   bands     : the header at y = -offset and the tab bar at headerH - offset.
 *   offset    : clamp(activePage.offset, 0, collapsibleHeight)
 *
 * The bands sit above the pager, so with the header gone the tab bar is at
 * y = 0 and the list scrolls under it. The single source of truth for the
 * offset is the active page's scroller, whose listener Android invokes
 * synchronously inside the scroll, so the bands move in the same frame as the
 * content.
 */
class CollapsibleTabsHostView(context: Context) : ViewGroup(context) {
  var onBandsLayout: ((headerDp: Float, tabBarDp: Float) -> Unit)? = null
  var onPageSelected: ((index: Int) -> Unit)? = null
  /** A page showed any part of itself for the first time (see [revealPage]). */
  var onPageRevealed: ((index: Int) -> Unit)? = null
  var onPageScroll: ((position: Int, offset: Float) -> Unit)? = null
  var onCollapsedChange: ((collapsed: Boolean) -> Unit)? = null
  var onRefresh: (() -> Unit)? = null
  /** Per frame while set; emitted only when the value changes. */
  var onHeaderOffsetChange: ((offsetDp: Float, collapsibleHeightDp: Float, pullDp: Float) -> Unit)? = null
    set(value) {
      field = value
      if (value != null) emitHeaderOffset(force = true)
    }
  /** Per frame while set; emitted only when the value changes. */
  var onScrollOffsetChange: ((index: Int, offsetDp: Float) -> Unit)? = null
    set(value) {
      field = value
      if (value != null) emitScrollOffset(force = true)
    }

  private val density = context.resources.displayMetrics.density

  /**
   * Pull-to-refresh belongs to the container, not to a tab: one spinner,
   * armed only when the header is fully expanded and the active page is at
   * its top. SwipeRefreshLayout takes a single child, hence [content].
   */
  private val refreshLayout = SwipeRefreshLayout(context)
  private val content = ContentView(context)
  private val pager = ViewPager2(context)
  private val bandsSlot = BandsView(context)
  private val adapter = PagerAdapter()

  private var headerView: View? = null
  private var tabBarView: View? = null
  private var pageViews: List<View> = emptyList()
  /** Bound page holders by position. */
  private val pageSlots = SparseArray<PageSlot>()

  private var headerHeightPx = 0
  private var tabBarHeightPx = 0
  private val pageCount: Int get() = pageViews.size
  private var selectedIndex = 0
  private var collapseThresholdPx = 0
  private var pinTabBar = true
  private var headerMinHeightPx = 0
  private var allowFullCollapse = true
  private var lastEmittedScrollOffset = Int.MIN_VALUE
  private var lastEmittedOffset = -1
  private var lastReportedBands: Pair<Float, Float>? = null

  /**
   * How far the bands travel before they are gone. A minimum keeps the
   * header's bottom strip on screen, and with it the tab bar below, so an
   * unpinned tab bar cannot collapse either.
   */
  private val collapsibleHeightPx: Int
    get() = if (headerMinHeightPx > 0) (headerHeightPx - headerMinHeightPx).coerceAtLeast(0)
    else headerHeightPx + (if (pinTabBar) 0 else tabBarHeightPx)

  private var headerOffset = 0
  /** 'direction' collapse mode: the offset follows the scroll delta. */
  private var directionMode = false
  /** Last seen offset of the active page (delta source for direction mode). */
  private var lastActiveScrollY = 0
  private var collapsed = false
  private var activeIndex = 0
  private var lastEmittedIndex = -1
  /** Pages already announced as visible, emitted once per page. */
  private val revealedPages = HashSet<Int>()
  private var reconcileAnimator: ValueAnimator? = null
  /** True from the user's drag start until the pager settles. */
  private var userDragging = false
  /** `collapse()` in direction mode lands exactly on the collapse point. */
  private var pendingCollapse = false

  /** Discovered scroller per page; validated on use. */
  private val pageScrollers = SparseArray<PageScroller>()
  private val scrollers = WeakHashMap<View, PageScroller>()
  /**
   * Offsets a page still has to reach. Pages mount lazily, so the neighbour
   * pre-sync often runs before the page has a scroller, and a fresh list's
   * content grows over several layouts. Each layout retries.
   */
  private val pendingSync = SparseIntArray()

  // MARK: - Props

  // Rounded, not truncated, to land on the same pixel row as NitroUI's layout.
  fun setHeaderHeight(dp: Double) {
    val px = (dp * density).roundToInt()
    if (px == headerHeightPx) return
    headerHeightPx = px
    resyncOffsetToActive()
    applyCollapseSlackToAll()
    bandsSlot.requestLayout()
    layoutBands()
  }

  fun setTabBarHeight(dp: Double) {
    val px = (dp * density).roundToInt()
    if (px == tabBarHeightPx) return
    tabBarHeightPx = px
    resyncOffsetToActive()
    applyCollapseSlackToAll()
    layoutBands()
  }

  fun setPinTabBar(value: Boolean) {
    if (value == pinTabBar) return
    pinTabBar = value
    resyncOffsetToActive()
    applyCollapseSlackToAll()
    layoutBands()
  }

  fun setHeaderMinHeight(dp: Double) {
    val px = (dp * density).roundToInt()
    if (px == headerMinHeightPx) return
    headerMinHeightPx = px
    resyncOffsetToActive()
    applyCollapseSlackToAll()
    layoutBands()
  }

  fun setAllowFullCollapse(value: Boolean) {
    if (value == allowFullCollapse) return
    allowFullCollapse = value
    applyCollapseSlackToAll()
  }

  /**
   * The bands re-measured. Clamping the old offset is not enough: pages
   * re-pad to the new height while the bands sit at an offset derived from
   * the old one. Re-derive it from the active list's actual position.
   */
  private fun resyncOffsetToActive() {
    val scroller = activeScroller()
    if (scroller == null) {
      applyHeaderOffset(headerOffset.coerceIn(0, collapsibleHeightPx), animated = false)
      return
    }
    val y = scroller.offset
    lastActiveScrollY = y
    val target = if (directionMode) minOf(headerOffset, collapsibleHeightPx, maxOf(y, 0))
    else y.coerceIn(0, collapsibleHeightPx)
    applyHeaderOffset(target, animated = false)
  }

  fun setSelectedIndex(value: Int) {
    if (value < 0) return
    if (value == selectedIndex && value == pager.currentItem) return
    selectedIndex = value
    afterCommit { moveToSelection(animated = isLaidOut && width > 0) }
  }

  private fun moveToSelection(animated: Boolean) {
    if (selectedIndex < pageCount && pager.currentItem != selectedIndex) {
      pager.setCurrentItem(selectedIndex, animated)
    }
  }

  /**
   * Runs work that can scroll a page's list after the current React commit.
   *
   * Props and commands arrive from JavaScript, props always inside a commit.
   * Moving the pager or a list makes a NitroUI `List` bind rows, and it
   * renders them in JavaScript with `flushSync`, which React refuses during
   * a commit. The refusal is thrown through the middle of RecyclerView's
   * scroll and leaves it stuck "computing a layout", so its next data update
   * crashes the app.
   */
  private fun afterCommit(block: () -> Unit) {
    post(block)
  }

  fun setCollapseThreshold(dp: Double) {
    collapseThresholdPx = (dp * density).roundToInt()
    updateCollapsed()
  }

  fun setDirectionMode(value: Boolean) {
    directionMode = value
    // Re-anchor the delta tracker so the first scroll after a change doesn't jump.
    lastActiveScrollY = activeScroller()?.offset ?: 0
  }

  fun setSwipeEnabled(value: Boolean) {
    pager.isUserInputEnabled = value
  }

  /** False without an `onRefresh`: nothing would ever clear the spinner. */
  fun setRefreshEnabled(value: Boolean) {
    refreshLayout.isEnabled = value
    if (!value && refreshLayout.isRefreshing) refreshLayout.isRefreshing = false
  }

  fun setRefreshing(value: Boolean) {
    if (refreshLayout.isRefreshing != value) refreshLayout.isRefreshing = value
  }

  private var refreshTint: Int? = null
  private var refreshBackground: Int? = null
  private var refreshHidden = false

  fun setRefreshThreshold(dp: Double) {
    refreshLayout.setDistanceToTriggerSync((dp * density).roundToInt().coerceAtLeast(1))
  }

  fun setRefreshIndicatorOffset(dp: Double) {
    refreshLayout.setProgressViewEndTarget(false, (dp * density).roundToInt().coerceAtLeast(0))
  }

  fun setRefreshTintColor(color: Int?) {
    refreshTint = color
    applyRefreshColors()
  }

  fun setRefreshBackgroundColor(color: Int?) {
    refreshBackground = color
    applyRefreshColors()
  }

  fun setRefreshIndicatorLarge(large: Boolean) {
    refreshLayout.setSize(if (large) SwipeRefreshLayout.LARGE else SwipeRefreshLayout.DEFAULT)
  }

  /** No pull value exists on Android, so "hidden" makes the spinner invisible while the gesture still fires. */
  fun setRefreshIndicatorHidden(hidden: Boolean) {
    refreshHidden = hidden
    applyRefreshColors()
  }

  private fun applyRefreshColors() {
    if (refreshHidden) {
      refreshLayout.setColorSchemeColors(Color.TRANSPARENT)
      refreshLayout.setProgressBackgroundColorSchemeColor(Color.TRANSPARENT)
      return
    }
    refreshLayout.setColorSchemeColors(refreshTint ?: Color.BLACK)
    refreshLayout.setProgressBackgroundColorSchemeColor(refreshBackground ?: Color.WHITE)
  }

  // MARK: - Commands
  //
  // Every command goes through the collapse engine: the header is derived
  // from the active list's position, so these move the list and let the
  // engine follow.

  fun scrollToTop(page: Int, animated: Boolean) = afterCommit { scrollToTopNow(page, animated) }

  private fun scrollToTopNow(page: Int, animated: Boolean) {
    val target = if (page < 0) activeIndex else page
    val scroller = scrollerOf(target) ?: return
    if (target == activeIndex) reconcileAnimator?.cancel()
    pendingCollapse = false
    if (animated) scroller.smoothScrollTo(0) else scroller.scrollTo(0)
  }

  /** Moves the pager; `onPageSelected` fires as for a swipe. */
  fun setIndex(index: Int, animated: Boolean) {
    if (index < 0 || index >= pageCount) return
    selectedIndex = index
    afterCommit { moveToSelection(animated && isLaidOut && width > 0) }
  }

  fun collapse(animated: Boolean) = afterCommit { collapseNow(animated) }

  private fun collapseNow(animated: Boolean) {
    val scroller = activeScroller() ?: return
    reconcileAnimator?.cancel()
    scroller.applySlack(collapsibleHeightPx, allowFullCollapse)
    if (scroller.offset >= collapsibleHeightPx) {
      if (directionMode) applyHeaderOffset(collapsibleHeightPx, animated)
      return
    }
    pendingCollapse = directionMode
    val target = minOf(collapsibleHeightPx, scroller.room().coerceAtLeast(0))
    if (animated) scroller.smoothScrollTo(target) else scroller.scrollTo(target)
  }

  fun expand(animated: Boolean) = afterCommit { expandNow(animated) }

  private fun expandNow(animated: Boolean) {
    pendingCollapse = false
    if (!directionMode) {
      scrollToTopNow(-1, animated)
      return
    }
    applyHeaderOffset(0, animated)
    activeScroller()?.let { lastActiveScrollY = it.offset }
  }

  /** Scrolls the first horizontal list in the tab bar to `x` (dp). */
  fun scrollTabBarTo(xDp: Double, animated: Boolean) = afterCommit { scrollTabBarToNow(xDp, animated) }

  private fun scrollTabBarToNow(xDp: Double, animated: Boolean) {
    val root = tabBarView ?: return
    val strip = findView(root) { it is RecyclerView && (it.canScrollHorizontally(1) || it.canScrollHorizontally(-1)) }
      as? RecyclerView ?: return
    val delta = (xDp * density).roundToInt() - strip.computeHorizontalScrollOffset()
    if (animated) strip.smoothScrollBy(delta, 0) else strip.scrollBy(delta, 0)
  }

  val currentHeaderOffsetDp: Double get() = headerOffset / density.toDouble()

  val currentScrollOffsetDp: Double get() = (activeScroller()?.offset ?: 0) / density.toDouble()

  // MARK: - Slots

  fun setHeaderView(view: View?) {
    if (headerView === view) return
    headerView?.let { bandsSlot.removeView(it) }
    headerView = view
    if (view != null) bandsSlot.adopt(view, 0)
    layoutBands()
  }

  fun setTabBarView(view: View?) {
    if (tabBarView === view) return
    tabBarView?.let { bandsSlot.removeView(it) }
    tabBarView = view
    if (view != null) bandsSlot.adopt(view, bandsSlot.childCount)
    layoutBands()
  }

  fun setPageViews(views: List<View>) {
    if (views.size == pageViews.size && views.indices.all { views[it] === pageViews[it] }) return
    pageViews.forEach { old -> if (old !in views) (old.parent as? ViewGroup)?.removeView(old) }
    pageViews = views.toList()
    revealedPages.retainAll { it < pageCount }
    pageScrollers.clear()
    pager.offscreenPageLimit = maxOf(1, pageCount)
    adapter.notifyDataSetChanged()
    afterCommit { moveToSelection(animated = false) }
    if (activeIndex >= pageCount) activeIndex = selectedIndex.coerceIn(0, maxOf(0, pageCount - 1))
  }

  /** Where NitroUI's layout should put a slot, in dp, inside its native parent. */
  fun slotOriginY(kind: CollapsibleTabsSlotKind): Double =
    if (kind == CollapsibleTabsSlotKind.TABBAR) headerHeightPx / density.toDouble() else 0.0

  /** A slot's layout changed: report the bands' measured heights. */
  fun slotDidResize() {
    val header = (headerView?.tag as? ViewState)?.layoutFrame?.height?.toFloat() ?: 0f
    val tabBar = (tabBarView?.tag as? ViewState)?.layoutFrame?.height?.toFloat() ?: 0f
    bandsSlot.positionChildren()
    val bands = header to tabBar
    if (bands == lastReportedBands) return
    lastReportedBands = bands
    onBandsLayout?.invoke(header, tabBar)
  }

  // MARK: - Pager

  private inner class PagerAdapter : RecyclerView.Adapter<PageHolder>() {
    override fun getItemCount(): Int = pageCount

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): PageHolder {
      val slot = PageSlot(parent.context)
      slot.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
      return PageHolder(slot)
    }

    override fun onBindViewHolder(holder: PageHolder, position: Int) {
      val slot = holder.itemView as PageSlot
      var stale = -1
      pageSlots.forEach { key, value -> if (value === slot && key != position) stale = key }
      if (stale >= 0) pageSlots.remove(stale)
      pageSlots.put(position, slot)
      slot.alpha = if (pendingSync.indexOfKey(position) >= 0) 0f else 1f
      val child = pageViews.getOrNull(position)
      if (child != null) slot.attach(child) else slot.detach()
    }

    override fun onViewRecycled(holder: PageHolder) {
      val slot = holder.itemView as PageSlot
      var pos = -1
      pageSlots.forEach { key, value -> if (value === slot) pos = key }
      if (pos >= 0) pageSlots.remove(pos)
      slot.alpha = 1f
      slot.detach()
    }
  }

  private class PageHolder(view: View) : RecyclerView.ViewHolder(view)

  private val pageChangeCallback = object : ViewPager2.OnPageChangeCallback() {
    override fun onPageScrolled(position: Int, positionOffset: Float, positionOffsetPixels: Int) {
      // Both pages that can be on screen are aligned to the header before
      // they are visible, so a swipe never reveals a neighbour at the wrong height.
      syncPageToHeader(position)
      if (positionOffset > 0f) syncPageToHeader(position + 1)
      // Mount-on-peek: a lazy page mounts while it is still sliding in.
      revealPage(position)
      if (positionOffsetPixels > 0) revealPage(position + 1)
      onPageScroll?.invoke(position, positionOffset)
    }

    override fun onPageScrollStateChanged(state: Int) {
      if (state == ViewPager2.SCROLL_STATE_DRAGGING) userDragging = true
      if (state == ViewPager2.SCROLL_STATE_IDLE) {
        userDragging = false
        pinPagerToSelection()
      }
    }

    override fun onPageSelected(position: Int) {
      // The selection belongs to JavaScript unless the user is dragging: a
      // re-layout can re-anchor the RecyclerView and "select" a page.
      if (!userDragging && position != selectedIndex) return
      // A programmatic scroll dispatches the selection before onPageScrolled
      // has aligned the incoming page. Align it while activeIndex is still
      // the outgoing page, which syncPageToHeader requires.
      syncPageToHeader(position)
      activeIndex = position
      selectedIndex = position
      reconcileHeaderToActive()
      if (lastEmittedIndex != position) {
        lastEmittedIndex = position
        onPageSelected?.invoke(position)
      }
      emitScrollOffset(force = true)
    }
  }

  /** Re-pins the pager to the selection after anything that could move it without a gesture. */
  private fun pinPagerToSelection() {
    if (userDragging || pageCount == 0 || selectedIndex >= pageCount) return
    if (pager.currentItem != selectedIndex && pager.scrollState == ViewPager2.SCROLL_STATE_IDLE) {
      pager.setCurrentItem(selectedIndex, false)
    }
    if (activeIndex != selectedIndex && pager.currentItem == selectedIndex) {
      syncPageToHeader(selectedIndex)
      activeIndex = selectedIndex
      reconcileHeaderToActive()
      emitScrollOffset(force = true)
    }
  }

  private val globalLayoutListener = ViewTreeObserver.OnGlobalLayoutListener {
    // Discovery for content that mounted after its page was bound (lazy tabs).
    for (i in 0 until pendingSync.size()) {
      val page = pendingSync.keyAt(i)
      if (pageScrollers.get(page) == null && scrollerOf(page) != null) post { trySync(page) }
    }
    if (pageScrollers.get(activeIndex) == null && pendingSync.indexOfKey(activeIndex) < 0) {
      activeScroller()?.let { scroller ->
        applyHeaderOffset(scroller.offset.coerceIn(0, collapsibleHeightPx), animated = false)
      }
    }
  }

  init {
    pager.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
    pager.orientation = ViewPager2.ORIENTATION_HORIZONTAL
    pager.adapter = adapter
    pager.offscreenPageLimit = 1
    pager.registerOnPageChangeCallback(pageChangeCallback)
    (pager.getChildAt(0) as? RecyclerView)?.itemAnimator = null

    content.addView(pager)
    content.addView(bandsSlot)
    refreshLayout.addView(content)
    refreshLayout.isEnabled = false
    refreshLayout.setDistanceToTriggerSync((70 * density).roundToInt())
    refreshLayout.setProgressViewEndTarget(false, (60 * density).roundToInt())
    refreshLayout.setOnRefreshListener { onRefresh?.invoke() }
    // A pull only starts from the very top: header expanded and the page at 0.
    refreshLayout.setOnChildScrollUpCallback { _, _ ->
      headerOffset > 0 || (activeScroller()?.offset ?: 0) > 0
    }
    addView(refreshLayout)
  }

  // MARK: - Collapse engine

  private fun onScrollerScrolled(scroller: PageScroller) {
    if (scroller !== activeScroller()) return
    val scrollY = scroller.offset
    // A scroll the page cannot currently hold is a layout clamp, not the
    // user: NitroUI re-laid the content out at its own height, dropping the
    // slack. Following it would spring the header open. Re-extend and restore.
    if (allowFullCollapse && scrollY < headerOffset && scroller.room() < headerOffset) {
      scroller.applySlack(collapsibleHeightPx, true)
      if (scroller.room() >= headerOffset) {
        scroller.scrollTo(headerOffset)
        return
      }
    }
    var target = if (directionMode) {
      // Any up-scroll reveals the header, any down-scroll hides it. Because
      // the offset only grows at the content's own rate from the top,
      // offset <= scrollY holds and nothing opens a gap under the tab bar.
      val dy = scrollY - lastActiveScrollY
      if (scrollY <= 0) 0 else (headerOffset + dy).coerceIn(0, collapsibleHeightPx)
    } else {
      scrollY.coerceIn(0, collapsibleHeightPx)
    }
    lastActiveScrollY = scrollY
    if (pendingCollapse && scrollY >= collapsibleHeightPx) {
      pendingCollapse = false
      target = collapsibleHeightPx
    }
    // While the active page is still catching up (content mounting), a
    // clamped scroll must not pop the header open.
    if (pendingSync.indexOfKey(activeIndex) >= 0 && target < headerOffset) return
    reconcileAnimator?.cancel()
    applyHeaderOffset(target, animated = false)
    emitScrollOffset()
  }

  private fun onScrollerLayout(scroller: PageScroller) {
    scroller.applySlack(collapsibleHeightPx, allowFullCollapse)
    val page = pageIndexOf(scroller.view) ?: return
    if (pendingSync.indexOfKey(page) >= 0) {
      trySync(page)
    } else if (page == activeIndex && headerOffset > 0 && scroller.offset < headerOffset &&
      scroller.room() >= headerOffset
    ) {
      // The page was in sync and this layout clamped it. Correct it inside
      // the same layout pass so the frame never draws it a header too low.
      scroller.scrollTo(headerOffset)
    }
  }

  private fun observe(page: Int, scroller: PageScroller) {
    pageScrollers.put(page, scroller)
    if (scrollers[scroller.view] == null) {
      scrollers[scroller.view] = scroller
      scroller.onScroll = { onScrollerScrolled(scroller) }
      scroller.observe { onScrollerLayout(scroller) }
    }
    scroller.applySlack(collapsibleHeightPx, allowFullCollapse)
  }

  private fun applyCollapseSlackToAll() {
    pageScrollers.forEach { _, scroller -> scroller.applySlack(collapsibleHeightPx, allowFullCollapse) }
  }

  /**
   * A page that still owes a sync shows its content a header too low. Hide
   * it while the sync is owed and reveal it the moment it lands; such a page
   * is lazily mounted and blank anyway.
   */
  private fun setPendingSync(page: Int, value: Int?) {
    if (value == null) pendingSync.delete(page) else pendingSync.put(page, value)
    pageSlots.get(page)?.alpha = if (value == null) 1f else 0f
    if (value != null) {
      // Safety valve: a page whose sync never completes (no scroller at all)
      // must not stay invisible.
      removeCallbacks(revealStuckPage)
      postDelayed(revealStuckPage, REVEAL_STUCK_MS)
    }
  }

  private val revealStuckPage = Runnable { pageSlots.forEach { _, slot -> slot.alpha = 1f } }

  private fun trySync(page: Int) {
    val desired = pendingSync.get(page, -1)
    if (desired < 0) return
    val scroller = scrollerOf(page) ?: return
    scroller.applySlack(collapsibleHeightPx, allowFullCollapse)
    if (scroller.offset < desired) scroller.scrollTo(desired)
    if (scroller.offset >= desired) {
      setPendingSync(page, null)
      if (page == activeIndex) removeCallbacks(giveUpSync)
    } else if (page == activeIndex && !allowFullCollapse) {
      // Content may still be growing; give it a beat before conceding.
      removeCallbacks(giveUpSync)
      postDelayed(giveUpSync, SYNC_GIVE_UP_MS)
    }
  }

  /** The active page cannot hold the offset: ease the header to where it can. */
  private val giveUpSync = Runnable {
    setPendingSync(activeIndex, null)
    reconcileHeaderToActive()
  }

  private fun revealPage(page: Int) {
    if (page < 0 || page >= pageCount || !revealedPages.add(page)) return
    onPageRevealed?.invoke(page)
  }

  private fun pageIndexOf(view: View): Int? {
    var current: View? = view
    while (current != null && current !== this) {
      val index = pageViews.indexOfFirst { it === current }
      if (index >= 0) return index
      current = current.parent as? View
    }
    return null
  }

  private fun scrollerOf(page: Int): PageScroller? {
    pageScrollers.get(page)?.let { cached ->
      if (cached.view.isAttachedToWindow && pageIndexOf(cached.view) == page) return cached
      pageScrollers.remove(page)
    }
    val root = pageViews.getOrNull(page) ?: return null
    val found = findView(root) { PageScroller.of(it) != null } ?: return null
    val scroller = scrollers[found] ?: PageScroller.of(found) ?: return null
    observe(page, scroller)
    return scroller
  }

  private fun activeScroller(): PageScroller? = scrollerOf(activeIndex)

  /** Breadth-first, so a nested list inside a row never wins. */
  private fun findView(root: View, predicate: (View) -> Boolean): View? {
    val queue = ArrayDeque<View>()
    queue.add(root)
    var visited = 0
    while (queue.isNotEmpty() && visited < MAX_DISCOVERY_VISITS) {
      val view = queue.poll() ?: break
      visited++
      if (predicate(view)) return view
      if (view is ViewGroup) for (i in 0 until view.childCount) queue.add(view.getChildAt(i))
    }
    return null
  }

  private fun applyHeaderOffset(offset: Int, animated: Boolean) {
    if (animated) {
      reconcileAnimator?.cancel()
      val from = headerOffset
      if (from == offset) return
      reconcileAnimator = ValueAnimator.ofInt(from, offset).apply {
        duration = 200
        interpolator = DecelerateInterpolator()
        addUpdateListener { setHeaderOffsetNow(it.animatedValue as Int) }
        start()
      }
      return
    }
    setHeaderOffsetNow(offset)
  }

  private fun setHeaderOffsetNow(offset: Int) {
    if (offset == headerOffset) return
    headerOffset = offset
    layoutBands()
    updateCollapsed()
    emitHeaderOffset()
  }

  /**
   * Shrinks the clipping slot to what is still visible and slides the bands
   * up by the offset. One small view group, no measure pass up the tree.
   */
  private fun layoutBands() {
    val w = content.width
    if (w <= 0) return
    val visible = (headerHeightPx + tabBarHeightPx - headerOffset).coerceAtLeast(0)
    if (bandsSlot.width != w || bandsSlot.height != visible) {
      bandsSlot.measure(
        MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
        MeasureSpec.makeMeasureSpec(visible, MeasureSpec.EXACTLY),
      )
      bandsSlot.layout(0, 0, w, visible)
    }
    bandsSlot.setOffset(headerOffset)
  }

  private fun emitScrollOffset(force: Boolean = false) {
    val callback = onScrollOffsetChange ?: return
    val scroller = pageScrollers.get(activeIndex) ?: return
    if (!scroller.view.isAttachedToWindow) return
    val y = scroller.offset
    if (!force && y == lastEmittedScrollOffset) return
    lastEmittedScrollOffset = y
    callback(activeIndex, y / density)
  }

  /** Android has no band pull (SwipeRefreshLayout owns the over-drag), so `pull` is 0. */
  private fun emitHeaderOffset(force: Boolean = false) {
    val callback = onHeaderOffsetChange ?: return
    if (!force && headerOffset == lastEmittedOffset) return
    lastEmittedOffset = headerOffset
    callback(headerOffset / density, collapsibleHeightPx / density, 0f)
  }

  private fun updateCollapsed() {
    val next = headerOffset > collapseThresholdPx
    if (next == collapsed) return
    collapsed = next
    onCollapsedChange?.invoke(next)
  }

  /**
   * A neighbour must show its content at the header's height: header fully
   * collapsed → its own offset, but never above the collapse point;
   * otherwise exactly the header offset.
   */
  private fun syncPageToHeader(page: Int) {
    if (page < 0 || page >= pageCount || page == activeIndex) return
    val scroller = scrollerOf(page)
    if (scroller == null) {
      setPendingSync(page, headerOffset)
      return
    }
    scroller.applySlack(collapsibleHeightPx, allowFullCollapse)
    val current = scroller.offset
    val desired = when {
      directionMode -> headerOffset
      headerOffset >= collapsibleHeightPx -> maxOf(current, collapsibleHeightPx)
      else -> headerOffset
    }
    if (current != desired) {
      scroller.stopScroll()
      scroller.scrollTo(desired)
    }
    setPendingSync(page, if (scroller.offset < desired) desired else null)
  }

  /** The page that just became active decides the header. */
  private fun reconcileHeaderToActive() {
    val scroller = activeScroller()
    if (scroller == null) {
      lastActiveScrollY = headerOffset
      if (headerOffset > 0) setPendingSync(activeIndex, headerOffset)
      return
    }
    lastActiveScrollY = scroller.offset
    if (pendingSync.indexOfKey(activeIndex) >= 0) {
      trySync(activeIndex)
      if (pendingSync.indexOfKey(activeIndex) >= 0) return
    }
    val y = scroller.offset
    val target = if (directionMode) {
      if (y < headerOffset) y.coerceIn(0, collapsibleHeightPx) else headerOffset
    } else {
      y.coerceIn(0, collapsibleHeightPx)
    }
    if (target != headerOffset) applyHeaderOffset(target, animated = isLaidOut)
  }

  // MARK: - Measure / layout

  override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
    val width = MeasureSpec.getSize(widthMeasureSpec)
    val height = MeasureSpec.getSize(heightMeasureSpec)
    setMeasuredDimension(width, height)
    refreshLayout.measure(
      MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
      MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY),
    )
  }

  override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
    refreshLayout.layout(0, 0, r - l, b - t)
  }

  override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
    // NitroUI re-applies a List's contentPadding on prop changes, dropping
    // the slack. Re-assert it as the finger lands, before any scroll clamps.
    if (allowFullCollapse && ev.actionMasked == MotionEvent.ACTION_DOWN) {
      activeScroller()?.applySlack(collapsibleHeightPx, true)
    }
    return super.dispatchTouchEvent(ev)
  }

  override fun onAttachedToWindow() {
    super.onAttachedToWindow()
    viewTreeObserver.addOnGlobalLayoutListener(globalLayoutListener)
    if (pendingSync.size() > 0) {
      removeCallbacks(revealStuckPage)
      postDelayed(revealStuckPage, REVEAL_STUCK_MS)
    }
  }

  override fun onDetachedFromWindow() {
    viewTreeObserver.removeOnGlobalLayoutListener(globalLayoutListener)
    removeCallbacks(giveUpSync)
    removeCallbacks(revealStuckPage)
    reconcileAnimator?.cancel()
    super.onDetachedFromWindow()
  }

  /**
   * Owns the shell geometry and lets a vertical drag that starts on a band
   * scroll the active page, the way a profile header can be dragged.
   */
  private inner class ContentView(context: Context) : ViewGroup(context) {
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var downX = 0f
    private var downY = 0f
    private var downOnBand = false
    private var downOnHorizontalScrollable = false
    /** The shell owns the current gesture (a band drag, or a swallowed sideways drag). */
    private var claimed = false
    /** A page touch has been judged for nested horizontal scrolling. */
    private var nestedDecided = false
    /** The page a vertical band drag scrolls; null while swallowing. */
    private var dragTarget: PageScroller? = null
    private var lastDragY = 0f
    /** Sub-pixel remainder of the drag, so slow drags are not lost to rounding. */
    private var dragRemainder = 0f
    private var velocityTracker: VelocityTracker? = null
    private val minFling = ViewConfiguration.get(context).scaledMinimumFlingVelocity
    private val maxFling = ViewConfiguration.get(context).scaledMaximumFlingVelocity
    private val tmpLoc = IntArray(2)
    private val tmpLoc2 = IntArray(2)
    private val consumed = IntArray(2)
    /** The refresh layout accepted this band drag as a nested scroll: a pull past the top refreshes. */
    private var refreshNested = false
    /** Start the nested scroll on the first move, after the page has seen its cancel. */
    private var refreshNestedPending = false

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
      val width = MeasureSpec.getSize(widthMeasureSpec)
      val height = MeasureSpec.getSize(heightMeasureSpec)
      setMeasuredDimension(width, height)
      pager.measure(
        MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
        MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY),
      )
      bandsSlot.measure(
        MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
        MeasureSpec.makeMeasureSpec(
          (headerHeightPx + tabBarHeightPx - headerOffset).coerceAtLeast(0),
          MeasureSpec.EXACTLY,
        ),
      )
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
      pager.layout(0, 0, r - l, b - t)
      bandsSlot.layout(0, 0, r - l, bandsSlot.measuredHeight)
      layoutBands()
    }

    private fun isOnBand(y: Float): Boolean = y < headerHeightPx + tabBarHeightPx - headerOffset

    private fun isOnHeader(y: Float): Boolean = y < headerHeightPx - headerOffset

    /** Hit test for a horizontally scrollable view under the point (local to [view]). */
    private fun horizontallyScrollableAt(view: View, x: Float, y: Float): Boolean {
      if (x < 0f || y < 0f || x > view.width || y > view.height) return false
      if (view.canScrollHorizontally(-1) || view.canScrollHorizontally(1)) return true
      if (view is android.widget.HorizontalScrollView) return true
      if (view !is ViewGroup) return false
      for (i in 0 until view.childCount) {
        val child = view.getChildAt(i)
        if (child.visibility != View.VISIBLE) continue
        val cx = x - child.left - child.translationX + view.scrollX
        val cy = y - child.top - child.translationY + view.scrollY
        if (horizontallyScrollableAt(child, cx, cy)) return true
      }
      return false
    }

    /** The deepest horizontally scrollable view under the point that can still scroll in [direction]. */
    private fun horizontallyScrollableViewAt(view: View, x: Float, y: Float, direction: Int): View? {
      if (x < 0f || y < 0f || x > view.width || y > view.height) return null
      if (view is ViewGroup) {
        for (i in view.childCount - 1 downTo 0) {
          val child = view.getChildAt(i)
          if (child.visibility != View.VISIBLE) continue
          val cx = x - child.left - child.translationX + view.scrollX
          val cy = y - child.top - child.translationY + view.scrollY
          horizontallyScrollableViewAt(child, cx, cy, direction)?.let { return it }
        }
      }
      return if (view.canScrollHorizontally(direction)) view else null
    }

    /**
     * A horizontal list inside a page (a carousel, a chip row) must own a
     * sideways drag it can consume; otherwise ViewPager2 intercepts it and
     * the drag switches tabs. At the list's edge the pager takes the drag.
     */
    private fun disallowPagerInterceptForNestedHorizontal(ev: MotionEvent) {
      val dx = ev.x - downX
      val dy = ev.y - downY
      if (abs(dx) <= touchSlop) return
      nestedDecided = true
      if (abs(dx) <= abs(dy) * 0.5f) return
      val slot = pageSlots.get(activeIndex) ?: return
      getLocationInWindow(tmpLoc)
      slot.getLocationInWindow(tmpLoc2)
      val direction = if (dx > 0f) -1 else 1
      val target = horizontallyScrollableViewAt(
        slot,
        downX - (tmpLoc2[0] - tmpLoc[0]),
        downY - (tmpLoc2[1] - tmpLoc[1]),
        direction,
      ) ?: return
      if (target === slot) return
      (pager.getChildAt(0) as? RecyclerView)?.requestDisallowInterceptTouchEvent(true)
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
      when (ev.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
          downX = ev.x
          downY = ev.y
          downOnBand = isOnBand(ev.y)
          // A horizontal list inside the header owns its own sideways drags.
          downOnHorizontalScrollable = isOnHeader(ev.y) &&
            horizontallyScrollableAt(bandsSlot, ev.x - bandsSlot.left, ev.y - bandsSlot.top)
          claimed = false
          dragTarget = null
          nestedDecided = false
        }
        MotionEvent.ACTION_MOVE -> {
          if (!downOnBand) {
            if (!nestedDecided) disallowPagerInterceptForNestedHorizontal(ev)
            return false
          }
          if (claimed) return true
          val dx = ev.x - downX
          val dy = ev.y - downY
          val vertical = abs(dy) > touchSlop && abs(dy) > abs(dx) * 1.5f
          val horizontal = abs(dx) > touchSlop && abs(dx) > abs(dy) * 1.5f
          val target = if (vertical) activeScroller() else null
          val swallow = horizontal && isOnHeader(downY) && !downOnHorizontalScrollable
          if (target != null || swallow) {
            // Claim the gesture (band children get ACTION_CANCEL). A vertical
            // drag scrolls the active page directly, as the page itself would,
            // and hands it a fling on release. Replaying the touch stream into
            // the page is not reliable: android.widget.ScrollView drops it.
            claimed = true
            dragTarget = target
            parent?.requestDisallowInterceptTouchEvent(true)
            if (target != null) {
              target.stopScroll()
              lastDragY = ev.y
              dragRemainder = 0f
              velocityTracker?.recycle()
              velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
              // The touch landed on the page under the band and may have
              // started a nested scroll with the refresh layout; the claim
              // cancels it. The first move reports the band drag to the
              // refresh layout the same way, so a pull past the top refreshes.
              refreshNestedPending = true
            }
            return true
          }
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> downOnBand = false
      }
      return false
    }

    /**
     * Scrolls the page by a band drag. The refresh layout first takes back
     * what it is showing of a pull (finger moving up), and receives what
     * the page cannot scroll (finger moving down at the top).
     */
    private fun dragBy(target: PageScroller, dy: Int) {
      var rest = dy
      if (refreshNestedPending) {
        refreshNestedPending = false
        val axes = View.SCROLL_AXIS_VERTICAL
        refreshNested = refreshLayout.onStartNestedScroll(this, this, axes)
        if (refreshNested) refreshLayout.onNestedScrollAccepted(this, this, axes)
      }
      if (refreshNested) {
        consumed[0] = 0
        consumed[1] = 0
        refreshLayout.onNestedPreScroll(this, 0, rest, consumed)
        rest -= consumed[1]
      }
      if (rest == 0) return
      val before = target.offset
      target.scrollBy(rest)
      val used = target.offset - before
      if (refreshNested && rest != used) refreshLayout.onNestedScroll(this, 0, used, 0, rest - used)
    }

    override fun onTouchEvent(ev: MotionEvent): Boolean {
      if (!claimed) return false
      val target = dragTarget
      when (ev.actionMasked) {
        MotionEvent.ACTION_MOVE -> if (target != null) {
          velocityTracker?.addMovement(ev)
          val delta = lastDragY - ev.y + dragRemainder
          lastDragY = ev.y
          val whole = delta.toInt()
          dragRemainder = delta - whole
          if (whole != 0) dragBy(target, whole)
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
          val tracker = velocityTracker
          if (target != null && tracker != null && ev.actionMasked == MotionEvent.ACTION_UP) {
            tracker.addMovement(ev)
            tracker.computeCurrentVelocity(1000, maxFling.toFloat())
            val velocity = -tracker.yVelocity.toInt()
            // A pull that is showing the refresh spinner ends with the spinner, not a fling.
            if (abs(velocity) >= minFling && !(velocity < 0 && target.offset <= 0)) target.fling(velocity)
          }
          refreshNestedPending = false
          if (refreshNested) {
            refreshNested = false
            refreshLayout.onStopNestedScroll(this)
          }
          tracker?.recycle()
          velocityTracker = null
          claimed = false
          downOnBand = false
          dragTarget = null
          parent?.requestDisallowInterceptTouchEvent(false)
        }
      }
      return true
    }
  }

  /**
   * Clips the bands to the part still on screen. The header sits at the top
   * and the tab bar right below the acknowledged header height; both slide
   * up by the offset. Each keeps the size NitroUI's layout gave it.
   */
  private inner class BandsView(context: Context) : ViewGroup(context) {
    private var offset = 0

    init {
      clipChildren = true
    }

    fun adopt(view: View, index: Int) {
      (view.parent as? ViewGroup)?.removeView(view)
      addView(view, index.coerceIn(0, childCount))
      view.translationY = -offset.toFloat()
      positionChildren()
    }

    fun setOffset(value: Int) {
      offset = value
      for (i in 0 until childCount) getChildAt(i).translationY = -value.toFloat()
    }

    private fun sizeOf(view: View): Pair<Int, Int> {
      val state = view.tag as? ViewState ?: return view.measuredWidth to view.measuredHeight
      return (state.layoutFrame.width * state.density).roundToInt() to
        (state.layoutFrame.height * state.density).roundToInt()
    }

    private fun topOf(view: View): Int = if (view === tabBarView) headerHeightPx else 0

    /** Places the bands now, without waiting for a layout pass. */
    fun positionChildren() {
      for (i in 0 until childCount) {
        val child = getChildAt(i)
        val (w, h) = sizeOf(child)
        val top = topOf(child)
        if (child.left == 0 && child.top == top && child.width == w && child.height == h) continue
        child.measure(
          MeasureSpec.makeMeasureSpec(w.coerceAtLeast(0), MeasureSpec.EXACTLY),
          MeasureSpec.makeMeasureSpec(h.coerceAtLeast(0), MeasureSpec.EXACTLY),
        )
        child.layout(0, top, w, top + h)
      }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
      setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
      for (i in 0 until childCount) {
        val child = getChildAt(i)
        val (w, h) = sizeOf(child)
        child.measure(
          MeasureSpec.makeMeasureSpec(w.coerceAtLeast(0), MeasureSpec.EXACTLY),
          MeasureSpec.makeMeasureSpec(h.coerceAtLeast(0), MeasureSpec.EXACTLY),
        )
      }
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
      for (i in 0 until childCount) {
        val child = getChildAt(i)
        val top = topOf(child)
        child.layout(0, top, child.measuredWidth, top + child.measuredHeight)
      }
    }
  }

  /** Holds one page slot at (0, 0), filling the pager page. */
  private class PageSlot(context: Context) : ViewGroup(context) {
    var child: View? = null
      private set

    fun attach(view: View) {
      if (child === view) return
      detach()
      (view.parent as? ViewGroup)?.removeView(view)
      child = view
      addView(view)
      requestLayout()
    }

    fun detach() {
      val c = child ?: return
      child = null
      removeView(c)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
      val w = MeasureSpec.getSize(widthMeasureSpec)
      val h = MeasureSpec.getSize(heightMeasureSpec)
      setMeasuredDimension(w, h)
      child?.measure(
        MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
        MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY),
      )
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
      child?.layout(0, 0, r - l, b - t)
    }
  }

  companion object {
    private const val MAX_DISCOVERY_VISITS = 4000
    private const val SYNC_GIVE_UP_MS = 400L
    private const val REVEAL_STUCK_MS = 1200L
  }
}

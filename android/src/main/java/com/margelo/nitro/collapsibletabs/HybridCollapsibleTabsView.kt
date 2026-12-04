package com.margelo.nitro.collapsibletabs

import android.util.Log
import com.margelo.nitro.core.Callback
import com.margelo.nitro.core.callSync
import com.margelo.nitro.renderer.AndroidHost
import com.margelo.nitro.renderer.HybridViewSpec
import com.margelo.nitro.renderer.NativeView
import com.margelo.nitro.renderer.ViewOperations
import com.margelo.nitro.renderer.ViewState

/**
 * Maps the JavaScript contract onto [CollapsibleTabsHostView] and keeps the
 * shell's children in React's order: the header, tab bar and page slots.
 */
class HybridCollapsibleTabsView private constructor(
  override val nativeState: ViewState,
  private val host: CollapsibleTabsHostView,
) : HybridCollapsibleTabsViewSpec(), NativeView, ViewOperations by nativeState {
  private val slots = ArrayList<HybridCollapsibleTabsSlot>()

  init {
    nativeState.bind(this)
    host.onBandsLayout = { header, tabBar ->
      call { onBandsLayout?.callSync(header.toDouble(), tabBar.toDouble()) }
    }
    host.onPageSelected = { index -> call { onPageSelected?.callSync(index.toDouble()) } }
    host.onPageRevealed = { index -> call { onPageRevealed?.callSync(index.toDouble()) } }
    host.onPageScroll = { position, offset ->
      call { onPageScroll?.callSync(position.toDouble(), offset.toDouble()) }
    }
    host.onCollapsedChange = { collapsed -> call { onCollapsedChange?.callSync(collapsed) } }
    host.onRefresh = { call { onRefresh?.callSync() } }
  }

  private inline fun call(body: () -> Unit) {
    try {
      body()
    } catch (error: Throwable) {
      Log.e(TAG, "A CollapsibleTabsView callback threw.", error)
    }
  }

  // MARK: - Children

  private fun asSlot(child: HybridViewSpec): HybridCollapsibleTabsSlot =
    child as? HybridCollapsibleTabsSlot
      ?: throw IllegalArgumentException("CollapsibleTabsView only accepts CollapsibleTabsSlot children.")

  override fun appendChild(child: HybridViewSpec) {
    val slot = asSlot(child)
    slots.remove(slot)
    slots.add(slot)
    attach(slot)
  }

  override fun insertBefore(child: HybridViewSpec, beforeChild: HybridViewSpec) {
    if (child === beforeChild) return
    val slot = asSlot(child)
    slots.remove(slot)
    val index = slots.indexOfFirst { it === beforeChild }.let { if (it < 0) slots.size else it }
    slots.add(index, slot)
    attach(slot)
  }

  override fun removeChild(child: HybridViewSpec) {
    val slot = asSlot(child)
    slots.remove(slot)
    slot.host = null
    ViewState.of(slot).parentReference = null
    applySlots()
    (slot.nativeState.view.parent as? android.view.ViewGroup)?.removeView(slot.nativeState.view)
  }

  private fun attach(slot: HybridCollapsibleTabsSlot) {
    ViewState.of(slot).parentReference = this
    slot.host = host
    applySlots()
  }

  private fun applySlots() {
    host.setHeaderView(slots.firstOrNull { it.kind == CollapsibleTabsSlotKind.HEADER }?.nativeState?.view)
    host.setTabBarView(slots.firstOrNull { it.kind == CollapsibleTabsSlotKind.TABBAR }?.nativeState?.view)
    host.setPageViews(slots.filter { it.kind == CollapsibleTabsSlotKind.PAGE }.map { it.nativeState.view })
  }

  // MARK: - Props

  override var headerHeight: Double = 0.0
    set(value) {
      field = value
      host.setHeaderHeight(value)
    }

  override var tabBarHeight: Double = 0.0
    set(value) {
      field = value
      host.setTabBarHeight(value)
    }

  override var selectedIndex: Double = 0.0
    set(value) {
      field = value
      host.setSelectedIndex(value.toInt())
    }

  override var collapseThreshold: Double = 0.0
    set(value) {
      field = value
      host.setCollapseThreshold(value)
    }

  override var collapseMode: CollapseMode = CollapseMode.CLASSIC
    set(value) {
      field = value
      host.setDirectionMode(value == CollapseMode.DIRECTION)
    }

  override var swipeEnabled: Boolean = true
    set(value) {
      field = value
      host.setSwipeEnabled(value)
    }

  override var pinTabBar: Boolean = true
    set(value) {
      field = value
      host.setPinTabBar(value)
    }

  override var allowFullCollapse: Boolean = true
    set(value) {
      field = value
      host.setAllowFullCollapse(value)
    }

  override var headerMinHeight: Double = 0.0
    set(value) {
      field = value
      host.setHeaderMinHeight(value)
    }

  override var refreshEnabled: Boolean = false
    set(value) {
      field = value
      host.setRefreshEnabled(value)
    }

  override var refreshing: Boolean = false
    set(value) {
      field = value
      host.setRefreshing(value)
    }

  override var refreshThreshold: Double = 70.0
    set(value) {
      field = value
      host.setRefreshThreshold(value)
    }

  override var refreshIndicatorOffset: Double = 60.0
    set(value) {
      field = value
      host.setRefreshIndicatorOffset(value)
    }

  override var refreshTintColor: Double? = null
    set(value) {
      field = value
      host.setRefreshTintColor(value?.let(ViewState::colorToArgb))
    }

  override var refreshBackgroundColor: Double? = null
    set(value) {
      field = value
      host.setRefreshBackgroundColor(value?.let(ViewState::colorToArgb))
    }

  override var refreshIndicatorSize: RefreshIndicatorSize = RefreshIndicatorSize.DEFAULT
    set(value) {
      field = value
      host.setRefreshIndicatorLarge(value == RefreshIndicatorSize.LARGE)
    }

  override var refreshIndicatorHidden: Boolean = false
    set(value) {
      field = value
      host.setRefreshIndicatorHidden(value)
    }

  // MARK: - Callbacks

  override var onBandsLayout: Callback<(headerHeight: Double, tabBarHeight: Double) -> Unit>? = null
  override var onPageSelected: Callback<(index: Double) -> Unit>? = null
  override var onPageRevealed: Callback<(index: Double) -> Unit>? = null
  override var onPageScroll: Callback<(position: Double, offset: Double) -> Unit>? = null
  override var onCollapsedChange: Callback<(collapsed: Boolean) -> Unit>? = null
  override var onRefresh: Callback<() -> Unit>? = null

  // Per-frame callbacks are wired into the engine only while JavaScript listens.
  override var onHeaderOffsetChange: Callback<(offset: Double, collapsibleHeight: Double, pull: Double) -> Unit>? = null
    set(value) {
      field = value
      host.onHeaderOffsetChange = value?.let { callback ->
        { offset, collapsibleHeight, pull ->
          call { callback.callSync(offset.toDouble(), collapsibleHeight.toDouble(), pull.toDouble()) }
        }
      }
    }

  override var onScrollOffsetChange: Callback<(index: Double, offset: Double) -> Unit>? = null
    set(value) {
      field = value
      host.onScrollOffsetChange = value?.let { callback ->
        { index, offset -> call { callback.callSync(index.toDouble(), offset.toDouble()) } }
      }
    }

  // MARK: - Methods

  override fun scrollToTop(index: Double, animated: Boolean) = host.scrollToTop(index.toInt(), animated)

  override fun setIndex(index: Double, animated: Boolean) = host.setIndex(index.toInt(), animated)

  override fun collapse(animated: Boolean) = host.collapse(animated)

  override fun expand(animated: Boolean) = host.expand(animated)

  override fun scrollTabBarTo(x: Double, animated: Boolean) = host.scrollTabBarTo(x, animated)

  override fun getHeaderOffset(): Double = host.currentHeaderOffsetDp

  override fun getScrollOffset(): Double = host.currentScrollOffsetDp

  companion object : HybridCollapsibleTabsViewSpec.Companion {
    private const val TAG = "CollapsibleTabsView"

    override fun constructor(): HybridCollapsibleTabsView {
      val host = CollapsibleTabsHostView(AndroidHost.context)
      return HybridCollapsibleTabsView(ViewState(host), host)
    }
  }
}

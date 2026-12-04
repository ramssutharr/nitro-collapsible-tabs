package com.margelo.nitro.collapsibletabs

import android.view.View
import android.view.ViewGroup
import android.widget.ScrollView
import com.margelo.nitro.core.Callback
import com.margelo.nitro.core.callOnUI
import com.margelo.nitro.renderer.HybridViewSpec
import com.margelo.nitro.renderer.ViewState
import kotlin.math.roundToInt

class HybridCollapsibleTabsController : HybridCollapsibleTabsControllerSpec() {
  private var scrollView: ScrollView? = null
  private var tabBar: View? = null
  private var viewportHeightChanged: Callback<(Double) -> Unit>? = null
  private var headerHeight = 0.0
  private val notifyViewportHeight = Runnable {
    viewportHeightChanged?.callOnUI(getViewportHeight())
  }
  private val layoutListener = View.OnLayoutChangeListener { view, _, top, _, bottom, _, oldTop, _, oldBottom ->
    if (bottom - top != oldBottom - oldTop) {
      view.removeCallbacks(notifyViewportHeight)
      view.post(notifyViewportHeight)
    }
  }

  override fun attach(content: HybridViewSpec, tabBar: HybridViewSpec, onViewportHeightChange: Callback<(Double) -> Unit>) {
    detach()
    val contentView = ViewState.of(content).view as? ViewGroup ?: return
    val scroll = contentView.parent as? ScrollView ?: return
    val bar = ViewState.of(tabBar).view
    if (bar.parent !== contentView) return

    scrollView = scroll
    this.tabBar = bar
    viewportHeightChanged = onViewportHeightChange
    // Raise the bar without changing the renderer's native child order.
    bar.translationZ = 1f
    scroll.setOnScrollChangeListener { _, _, _, _, _ -> updateTabBar() }
    scroll.addOnLayoutChangeListener(layoutListener)
    updateTabBar()
  }

  override fun detach() {
    scrollView?.removeCallbacks(notifyViewportHeight)
    scrollView?.removeOnLayoutChangeListener(layoutListener)
    scrollView?.setOnScrollChangeListener(null)
    tabBar?.translationY = 0f
    tabBar?.translationZ = 0f
    scrollView = null
    tabBar = null
    viewportHeightChanged = null
  }

  override fun setHeaderHeight(height: Double) {
    headerHeight = height
    updateTabBar()
  }

  override fun getViewportHeight(): Double {
    val scroll = scrollView ?: return 0.0
    return scroll.height.toDouble() / scroll.resources.displayMetrics.density
  }

  override fun getScrollOffset(): Double {
    val scroll = scrollView ?: return 0.0
    return scroll.scrollY.toDouble() / scroll.resources.displayMetrics.density
  }

  override fun scrollTo(offset: Double) {
    val scroll = scrollView ?: return
    scroll.fling(0)
    scroll.scrollTo(0, (offset * scroll.resources.displayMetrics.density).roundToInt())
    updateTabBar()
  }

  private fun updateTabBar() {
    val scroll = scrollView ?: return
    val bar = tabBar ?: return
    val headerPixels = (headerHeight * scroll.resources.displayMetrics.density).roundToInt()
    bar.translationY = (scroll.scrollY - headerPixels).coerceAtLeast(0).toFloat()
  }

  companion object : HybridCollapsibleTabsControllerSpec.Companion {
    override fun constructor() = HybridCollapsibleTabsController()
  }
}

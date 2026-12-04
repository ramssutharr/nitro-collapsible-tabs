package com.margelo.nitro.collapsibletabs

import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.widget.ScrollView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.margelo.nitro.renderer.ViewState
import kotlin.math.roundToInt

/**
 * One tab's vertical scroller, seen through the operations the collapse
 * engine needs. NitroUI pages scroll either a `ScrollView`
 * (`android.widget.ScrollView`) or a `List` (a `RecyclerView`), which expose
 * their offset and range very differently.
 *
 * Every value is in pixels. `offset` is measured from the content top: 0 is
 * the header fully open.
 */
internal sealed class PageScroller(val view: View) {
  /** Called synchronously for every offset change, user or programmatic. */
  var onScroll: (() -> Unit)? = null

  abstract val offset: Int

  abstract fun scrollTo(y: Int)

  abstract fun smoothScrollTo(y: Int)

  abstract fun stopScroll()

  /** Moves the content by `dy` pixels, clamped to the range. */
  abstract fun scrollBy(dy: Int)

  /** Continues a released drag with momentum (px/s, positive scrolls down the content). */
  abstract fun fling(velocityY: Int)

  /** How far the page can scroll right now, slack included. */
  abstract fun room(): Int

  /**
   * Gives a page too short to collapse the header exactly the range it lacks,
   * or takes back what this engine added once it is no longer needed.
   */
  abstract fun applySlack(collapsiblePx: Int, enabled: Boolean)

  /** Installs listeners. `onLayout` runs after every layout of the scroller or its content. */
  abstract fun observe(onLayout: () -> Unit)

  companion object {
    /** Effectively unlimited: the content's end is not laid out, so it is at least a screen away. */
    const val LARGE = Int.MAX_VALUE / 4

    fun of(view: View): PageScroller? =
      when {
        view is ScrollView -> ScrollViewScroller(view)
        view is RecyclerView &&
          (view.layoutManager as? LinearLayoutManager)?.orientation == RecyclerView.VERTICAL ->
          RecyclerScroller(view)
        else -> null
      }
  }
}

/**
 * NitroUI's `ScrollView`. The content view's height is NitroUI's layout; the
 * slack extends that view itself, because `ScrollView` refuses to start a drag
 * on a page whose child bottom does not pass the viewport, and padding would
 * not move the child's bottom.
 */
internal class ScrollViewScroller(private val scrollView: ScrollView) : PageScroller(scrollView) {
  private var applied = 0
  private var applying = false

  private val content: View? get() = scrollView.getChildAt(0)

  override val offset: Int get() = scrollView.scrollY

  override fun scrollTo(y: Int) = scrollView.scrollTo(0, y)

  override fun smoothScrollTo(y: Int) = scrollView.smoothScrollTo(0, y)

  override fun stopScroll() {
    // ScrollView has no public abort, and smoothScrollBy(0, 0) would START an
    // animation pinned to the current offset. A finger landing is the one
    // thing that aborts a fling, so replay a down and cancel to its touch
    // handler (not dispatchTouchEvent, so nothing inside sees a tap).
    val now = SystemClock.uptimeMillis()
    for (action in intArrayOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_CANCEL)) {
      val event = MotionEvent.obtain(now, now, action, 0f, 0f, 0)
      scrollView.onTouchEvent(event)
      event.recycle()
    }
  }

  override fun scrollBy(dy: Int) = scrollView.scrollBy(0, dy)

  override fun fling(velocityY: Int) = scrollView.fling(velocityY)

  override fun room(): Int = (content?.height ?: 0) - scrollView.height

  /** The height NitroUI gave the content, without the extension. */
  private fun naturalHeight(content: View): Int {
    val state = content.tag as? ViewState ?: return content.height - applied
    return (state.layoutFrame.height * state.density).roundToInt()
  }

  override fun applySlack(collapsiblePx: Int, enabled: Boolean) {
    val content = content ?: return
    if (scrollView.height <= 0) return
    if (!enabled && applied == 0) return
    val natural = naturalHeight(content)
    val needed = if (enabled) (collapsiblePx - (natural - scrollView.height)).coerceAtLeast(0) else 0
    if (needed == applied && content.height == natural + needed) return
    applying = true
    content.layout(content.left, content.top, content.right, content.top + natural + needed)
    applying = false
    applied = needed
  }

  override fun observe(onLayout: () -> Unit) {
    scrollView.setOnScrollChangeListener { _, _, _, _, _ -> onScroll?.invoke() }
    scrollView.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> onLayout() }
    content?.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
      // NitroUI re-lays the content out at its own height, dropping the
      // extension; the engine re-asserts it inside the same pass.
      if (!applying) onLayout()
    }
  }
}

/**
 * NitroUI's `List`. A RecyclerView has no absolute offset, so it is tracked:
 * exact whenever the first row is laid out (`paddingTop - top`), accumulated
 * from scroll deltas otherwise. The slack is extra bottom padding, which the
 * layout manager clamps against on every scroll.
 */
internal class RecyclerScroller(private val recycler: RecyclerView) : PageScroller(recycler) {
  private var tracked = 0
  private var applied = 0
  /** The top padding the offset was last measured against. */
  private var knownPaddingTop = -1
  /**
   * The top padding changed (the header height arrived). LinearLayoutManager
   * keeps the first row where it was, which would read as a scroll by the
   * padding change; the logical offset is restored before the next draw.
   */
  private var paddingFixPending = false
  /** The bottom padding this engine last set, to notice NitroUI resetting it. */
  private var expectedPaddingBottom = -1

  private val layoutManager: LinearLayoutManager? get() = recycler.layoutManager as? LinearLayoutManager

  override val offset: Int
    get() {
      resync()
      return tracked
    }

  private fun resync() {
    val manager = layoutManager ?: return
    if (manager.itemCount == 0) {
      tracked = 0
      return
    }
    val first = manager.findViewByPosition(0) ?: return
    val raw = recycler.paddingTop - manager.getDecoratedTop(first)
    if (recycler.paddingTop != knownPaddingTop) {
      // Before discovery nothing has scrolled the list (the engine only
      // scrolls lists it observes), so its true offset is still `tracked` (0).
      if (raw != tracked) paddingFixPending = true
      knownPaddingTop = recycler.paddingTop
      return
    }
    if (!paddingFixPending) tracked = raw
  }

  private fun restoreOffsetAfterPaddingChange() {
    if (!paddingFixPending) return
    paddingFixPending = false
    val manager = layoutManager ?: return
    val first = manager.findViewByPosition(0) ?: return
    val raw = recycler.paddingTop - manager.getDecoratedTop(first)
    val target = tracked
    tracked = raw
    if (raw != target) recycler.scrollBy(0, target - raw)
  }

  override fun scrollTo(y: Int) {
    val delta = y - offset
    if (delta != 0) recycler.scrollBy(0, delta)
    if (y == 0 && offset != 0) layoutManager?.scrollToPositionWithOffset(0, 0)
  }

  override fun smoothScrollTo(y: Int) {
    val delta = y - offset
    if (delta != 0) recycler.smoothScrollBy(0, delta)
  }

  override fun stopScroll() = recycler.stopScroll()

  override fun scrollBy(dy: Int) = recycler.scrollBy(0, dy)

  override fun fling(velocityY: Int) {
    recycler.fling(0, velocityY)
  }

  private fun ownPaddingBottom(): Int {
    if (recycler.paddingBottom != expectedPaddingBottom) {
      // NitroUI applied contentPadding again: our slack is gone.
      applied = 0
      expectedPaddingBottom = -1
    }
    return recycler.paddingBottom - applied
  }

  private fun roomWithBottomPadding(bottomPadding: Int): Int {
    val manager = layoutManager ?: return 0
    val count = manager.itemCount
    if (count == 0) return bottomPadding + recycler.paddingTop - recycler.height
    val last = manager.findViewByPosition(count - 1) ?: return LARGE
    val remaining = manager.getDecoratedBottom(last) + bottomPadding - recycler.height
    return offset + remaining
  }

  override fun room(): Int = roomWithBottomPadding(recycler.paddingBottom)

  override fun applySlack(collapsiblePx: Int, enabled: Boolean) {
    if (recycler.height <= 0) return
    val own = ownPaddingBottom()
    if (!enabled && applied == 0) return
    val natural = roomWithBottomPadding(own)
    val needed = if (enabled && natural < LARGE) (collapsiblePx - natural).coerceAtLeast(0) else 0
    if (needed == applied) return
    applied = needed
    expectedPaddingBottom = own + needed
    recycler.setPadding(recycler.paddingLeft, recycler.paddingTop, recycler.paddingRight, own + needed)
  }

  override fun observe(onLayout: () -> Unit) {
    recycler.addOnScrollListener(
      object : RecyclerView.OnScrollListener() {
        override fun onScrolled(recyclerView: RecyclerView, dx: Int, dy: Int) {
          tracked += dy
          resync()
          onScroll?.invoke()
        }
      },
    )
    recycler.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
      resync()
      onLayout()
    }
    recycler.viewTreeObserver.addOnPreDrawListener {
      restoreOffsetAfterPaddingChange()
      true
    }
  }
}

package com.margelo.nitro.collapsibletabs

import com.margelo.nitro.renderer.AndroidHost
import com.margelo.nitro.renderer.Frame
import com.margelo.nitro.renderer.NativeView
import com.margelo.nitro.renderer.NitroViewGroup
import com.margelo.nitro.renderer.ViewOperations
import com.margelo.nitro.renderer.ViewState

/**
 * A direct child of the shell. NitroUI's layout decides its size; the shell
 * decides where it goes, because it re-parents slots into its bands and pager.
 */
class HybridCollapsibleTabsSlot private constructor(
  override val nativeState: ViewState,
) : HybridCollapsibleTabsSlotSpec(), NativeView, ViewOperations by nativeState {
  internal var host: CollapsibleTabsHostView? = null

  override var kind: CollapsibleTabsSlotKind = CollapsibleTabsSlotKind.PAGE

  init {
    nativeState.bind(this)
  }

  override fun setFrame(frame: Frame) {
    val host = host
    if (host == null) {
      nativeState.setFrame(frame)
      return
    }
    nativeState.setFrame(Frame(0.0, host.slotOriginY(kind), frame.width, frame.height))
    host.slotDidResize()
  }

  companion object : HybridCollapsibleTabsSlotSpec.Companion {
    override fun constructor(): HybridCollapsibleTabsSlot =
      HybridCollapsibleTabsSlot(ViewState(NitroViewGroup(AndroidHost.context)))
  }
}

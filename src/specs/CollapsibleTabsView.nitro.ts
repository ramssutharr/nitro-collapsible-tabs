import { Android, iOS } from 'nitro-core';
import type { View } from 'nitro-ui-renderer/hybrids';

export * from '#nitro/CollapsibleTabsView';

/**
 * - `classic`: the header offset mirrors the active list's scroll position, so
 *   the header comes back as the content nears the top.
 * - `direction`: the offset follows the scroll delta. Any upward scroll reveals
 *   the header and any downward scroll hides it.
 */
export type CollapseMode = 'classic' | 'direction';

export type RefreshIndicatorSize = 'default' | 'large';

/**
 * The native shell: a collapsing header band and a pinned tab-bar band over a
 * horizontal pager of tab pages. Its children are `CollapsibleTabsSlot`s: one
 * header, one tab bar and one per page, in tab order.
 *
 * The header follows the active page's vertical scroll view. The shell finds
 * that scroll view (a NitroUI `ScrollView` or `List`), observes it, and moves
 * the bands inside the same native callback that moved the content, so the
 * header and the list cannot be a frame apart.
 *
 * Callbacks marked "per frame" run synchronously on the UI thread inside that
 * callback. Update native views through refs there; avoid React state.
 */
@iOS({ language: 'swift', implementation: { className: 'HybridCollapsibleTabsView' } })
@Android({ language: 'kotlin', implementation: { className: 'HybridCollapsibleTabsView' } })
export declare class CollapsibleTabsView extends View {
  public constructor();

  /** Measured header height in points, as acknowledged by JavaScript. Pages pad by header plus tab bar. */
  headerHeight: number;
  /** Measured tab bar height in points, as acknowledged by JavaScript. */
  tabBarHeight: number;
  /** The selected page. Changing it animates the pager when the shell is on screen. */
  selectedIndex: number;
  /** Header offset in points past which `onCollapsedChange(true)` fires. */
  collapseThreshold: number;
  collapseMode: CollapseMode;
  swipeEnabled: boolean;
  /** When false, the tab bar collapses with the header instead of pinning. */
  pinTabBar: boolean;
  /** Gives pages that are too short the scroll range they need to collapse the header. */
  allowFullCollapse: boolean;
  /** The bottom strip of the header, in points, that stays on screen above the tab bar. */
  headerMinHeight: number;

  /** Arms the shell-level pull-to-refresh gesture. */
  refreshEnabled: boolean;
  refreshing: boolean;
  /** Pull distance in points that triggers a refresh on release. */
  refreshThreshold: number;
  /** How far below the top, in points, the spinner rests while refreshing. */
  refreshIndicatorOffset: number;
  /** Spinner color as 0xRRGGBBAA. */
  refreshTintColor?: number;
  /** Color of the disc behind the spinner as 0xRRGGBBAA. */
  refreshBackgroundColor?: number;
  refreshIndicatorSize: RefreshIndicatorSize;
  /** Hides the native spinner while the gesture and `onRefresh` keep working. */
  refreshIndicatorHidden: boolean;

  /** The measured header and tab bar heights changed. */
  onBandsLayout?: (headerHeight: number, tabBarHeight: number) => void;
  /** The pager settled on a page after a swipe, or a programmatic `setIndex`. */
  onPageSelected?: (index: number) => void;
  /** A page showed any part of itself for the first time. Fired once per page. */
  onPageRevealed?: (index: number) => void;
  /** Per frame while the pager moves: the left page on screen and the 0–1 progress to the next. */
  onPageScroll?: (position: number, offset: number) => void;
  /** The header crossed `collapseThreshold`. */
  onCollapsedChange?: (collapsed: boolean) => void;
  /** Per frame while the bands move: offset and travel in points, and the over-drag past the top. */
  onHeaderOffsetChange?: (offset: number, collapsibleHeight: number, pull: number) => void;
  /** Per frame while the active list moves: its offset in points from the content top. */
  onScrollOffsetChange?: (index: number, offset: number) => void;
  onRefresh?: () => void;

  /** Scrolls a page's list to its top. Pass -1 for the active page. */
  scrollToTop(index: number, animated: boolean): void;
  /** Moves the pager. `onPageSelected` fires the way it does for a swipe. */
  setIndex(index: number, animated: boolean): void;
  /** Scrolls the active list until the bands are fully collapsed. */
  collapse(animated: boolean): void;
  /** Brings the bands back. */
  expand(animated: boolean): void;
  /** Scrolls the first horizontal scroll view inside the tab bar to `x` points. */
  scrollTabBarTo(x: number, animated: boolean): void;
  /** How far the bands have travelled, in points. */
  getHeaderOffset(): number;
  /** The active list's offset in points from its content top. */
  getScrollOffset(): number;
}

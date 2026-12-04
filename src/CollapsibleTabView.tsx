import { forwardRef, useMemo, type ReactElement, type ReactNode, type Ref } from 'react';
import type { ColorValue, SharedViewProps } from 'nitro-ui-renderer';

import { CollapsibleTabsShell, type CollapsibleTabsRef } from './CollapsibleTabsShell';
import { useCollapsibleTabs, type PagePosition } from './context';
import { TabBar, type TabBarProps } from './TabBar';
import type { HeaderOffsetHandler, PageScrollHandler, Route, ScrollOffsetHandler } from './types';

export type TabBarRenderProps<T extends Route = Route> = {
  routes: T[];
  index: number;
  onIndexChange: (index: number) => void;
  /** The pager's live position, for a custom indicator that tracks the finger. */
  position: PagePosition;
};

export type CollapsibleTabViewProps<T extends Route = Route> = {
  navigationState: { index: number; routes: T[] };
  renderScene: (props: { route: T }) => ReactNode;
  onIndexChange: (index: number) => void;
  /** The collapsing header above the tabs. */
  renderHeader?: () => ReactNode;
  /** The pinned tab strip. Defaults to this package's `TabBar`. */
  renderTabBar?: (props: TabBarRenderProps<T>) => ReactNode;
  /** Styling for the default `TabBar` (ignored when `renderTabBar` is set). */
  tabBarProps?: Omit<TabBarProps<T>, 'routes' | 'index' | 'onIndexChange' | 'position'>;
  /** Container-level pull-to-refresh: called on pull; keep `refreshing` true until done. */
  onRefresh?: () => void;
  refreshing?: boolean;
  /** Pull distance (points) that triggers a refresh on release. Default 70. */
  refreshThreshold?: number;
  /** How far below the top (points) the spinner rests while refreshing. Default 60. */
  refreshIndicatorOffset?: number;
  /** Spinner colour. */
  refreshTintColor?: ColorValue;
  /** Colour of the disc behind the spinner (Android's native look, drawn on iOS too). */
  refreshBackgroundColor?: ColorValue;
  /** Spinner size. Default `'default'`. */
  refreshIndicatorSize?: 'default' | 'large';
  /**
   * Hide the native spinner and draw your own: `onHeaderOffsetChange`
   * reports `pull` (iOS), and the header band itself translates by the pull,
   * so anything you position above the header's top edge rides into view as
   * the user pulls. The gesture and `onRefresh` still fire.
   */
  refreshIndicatorHidden?: boolean;
  swipeEnabled?: boolean;
  /** Mount tab content on first visit, or when it first peeks into view (default true). */
  lazy?: boolean;
  /**
   * Header scroll distance past which `onCollapsedChange(true)` fires, for
   * screens that swap chrome (a title in a sticky bar) once the header is gone.
   */
  collapseThreshold?: number;
  onCollapsedChange?: (collapsed: boolean) => void;
  /**
   * `'classic'` (default): the header offset mirrors the active list's scroll
   * position, so it comes back as the content nears the top.
   * `'direction'`: the offset follows the scroll delta. Any upward scroll
   * reveals the header and any downward scroll hides it (home-feed feel).
   */
  collapseMode?: 'classic' | 'direction';
  /**
   * Whether the tab strip stays pinned at the top once the header is gone
   * (default true). Pass `false` and the whole band, tabs included, scrolls
   * away together.
   */
  pinTabBar?: boolean;
  /**
   * Let tabs whose content is too short scroll the header away anyway
   * (default true). Native hands such a page exactly the scroll range it
   * lacks, so the header collapses on every tab alike. Tabs with enough
   * content are untouched.
   */
  allowFullCollapse?: boolean;
  /**
   * The pager's live swipe position, per frame. Runs synchronously on the UI
   * thread in the same frame the pager moves.
   */
  onPageScroll?: PageScrollHandler;
  /**
   * Bottom strip of the header (points) that stays on screen above the tab
   * bar instead of scrolling away, such as a search bar or a filter row.
   * The tab bar then stays visible too, so `pinTabBar={false}` is ignored
   * while this is > 0. Default 0.
   */
  headerMinHeight?: number;
  /**
   * The bands' live offset, per frame while they move, for a header that
   * reacts to its own collapse (avatar shrink, title fade, cover parallax).
   * `offset / collapsibleHeight` is the 0–1 progress; `pull` is the
   * over-drag past the top (iOS). Emitted only while a handler is set.
   */
  onHeaderOffsetChange?: HeaderOffsetHandler;
  /**
   * The active list's live scroll offset (points from its content top: 0 =
   * header open, `collapsibleHeight` = collapsed, negative on an over-drag),
   * per frame while it moves, plus once whenever the active page changes.
   * Emitted only while a handler is set.
   */
  onScrollOffsetChange?: ScrollOffsetHandler;
  /** Layout for the root. It fills its parent by default. */
  layout?: SharedViewProps['layout'];
  style?: SharedViewProps['style'];
};

function CollapsibleTabViewInner<T extends Route>(
  {
    navigationState,
    renderScene,
    onIndexChange,
    renderHeader,
    renderTabBar,
    tabBarProps,
    ...shellProps
  }: CollapsibleTabViewProps<T>,
  ref: Ref<CollapsibleTabsRef>,
) {
  const { index, routes } = navigationState;

  const pages = useMemo(() => routes.map((route) => renderScene({ route })), [renderScene, routes]);
  const pageKeys = useMemo(() => routes.map((route) => route.key), [routes]);

  const tabBar = renderTabBar ? (
    <TabBarSlot render={renderTabBar} routes={routes} index={index} onIndexChange={onIndexChange} />
  ) : (
    <TabBar<T> {...tabBarProps} routes={routes} index={index} onIndexChange={onIndexChange} />
  );

  return (
    <CollapsibleTabsShell
      ref={ref}
      {...shellProps}
      header={renderHeader?.() ?? null}
      tabBar={tabBar}
      pages={pages}
      pageKeys={pageKeys}
      index={index}
      onIndexChange={onIndexChange}
    />
  );
}

/** Renders a custom tab bar inside the shell, where the live position is in context. */
function TabBarSlot<T extends Route>({
  render,
  routes,
  index,
  onIndexChange,
}: {
  render: (props: TabBarRenderProps<T>) => ReactNode;
  routes: T[];
  index: number;
  onIndexChange: (index: number) => void;
}) {
  const { position } = useCollapsibleTabs();
  return <>{render({ routes, index, onIndexChange, position })}</>;
}

/**
 * Collapsible tabs on the native shell, with a `react-native-tab-view`-like
 * API (`navigationState` / `renderScene` / `onIndexChange`). Accepts a `ref`
 * of type `CollapsibleTabsRef` for `scrollToTop`, `setIndex`, `collapse` and
 * `expand`.
 *
 * Tab bodies must use `TabList`, `TabScrollView` or a list wrapped with
 * `createTabList`, so their content is padded under the header and tab bar.
 */
export const CollapsibleTabView = forwardRef(CollapsibleTabViewInner) as <T extends Route = Route>(
  props: CollapsibleTabViewProps<T> & { ref?: Ref<CollapsibleTabsRef> },
) => ReactElement;

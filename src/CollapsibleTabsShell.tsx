import {
  forwardRef,
  useImperativeHandle,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactNode,
} from 'react';
import {
  processColor,
  registerView,
  viewPropsSetters,
  type ColorValue,
  type SharedViewProps,
} from 'nitro-ui-renderer';

import { CollapsibleTabsContext, createPagePosition, type CollapsibleTabsContextValue } from './context';
import {
  CollapsibleTabsView as NativeCollapsibleTabsView,
  type CollapseMode,
  type RefreshIndicatorSize,
} from './specs/CollapsibleTabsView.nitro';
import {
  CollapsibleTabsSlot as NativeCollapsibleTabsSlot,
  type CollapsibleTabsSlotKind,
} from './specs/CollapsibleTabsSlot.nitro';
import type { HeaderOffsetHandler, PageScrollHandler, ScrollOffsetHandler } from './types';

type HostProps = SharedViewProps & {
  headerHeight: number;
  tabBarHeight: number;
  selectedIndex: number;
  collapseThreshold: number;
  collapseMode: CollapseMode;
  swipeEnabled: boolean;
  pinTabBar: boolean;
  allowFullCollapse: boolean;
  headerMinHeight: number;
  refreshEnabled: boolean;
  refreshing: boolean;
  refreshThreshold: number;
  refreshIndicatorOffset: number;
  refreshTintColor?: ColorValue;
  refreshBackgroundColor?: ColorValue;
  refreshIndicatorSize: RefreshIndicatorSize;
  refreshIndicatorHidden: boolean;
  onBandsLayout?: (headerHeight: number, tabBarHeight: number) => void;
  onPageSelected?: (index: number) => void;
  onPageRevealed?: (index: number) => void;
  onPageScroll?: (position: number, offset: number) => void;
  onCollapsedChange?: (collapsed: boolean) => void;
  onHeaderOffsetChange?: (offset: number, collapsibleHeight: number, pull: number) => void;
  onScrollOffsetChange?: (index: number, offset: number) => void;
  onRefresh?: () => void;
};

type SlotProps = SharedViewProps & { kind: CollapsibleTabsSlotKind };

declare module 'nitro-ui-renderer' {
  interface ViewDefinitionMap {
    CollapsibleTabsView: { view: NativeCollapsibleTabsView; props: HostProps };
    CollapsibleTabsSlot: { view: NativeCollapsibleTabsSlot; props: SlotProps };
  }
}

const Host = registerView('CollapsibleTabsView', () => new NativeCollapsibleTabsView(), {
  ...viewPropsSetters,
  headerHeight: (view, value) => { view.headerHeight = value ?? 0; },
  tabBarHeight: (view, value) => { view.tabBarHeight = value ?? 0; },
  selectedIndex: (view, value) => { view.selectedIndex = value ?? 0; },
  collapseThreshold: (view, value) => { view.collapseThreshold = value ?? 0; },
  collapseMode: (view, value) => { view.collapseMode = value ?? 'classic'; },
  swipeEnabled: (view, value) => { view.swipeEnabled = value ?? true; },
  pinTabBar: (view, value) => { view.pinTabBar = value ?? true; },
  allowFullCollapse: (view, value) => { view.allowFullCollapse = value ?? true; },
  headerMinHeight: (view, value) => { view.headerMinHeight = value ?? 0; },
  refreshEnabled: (view, value) => { view.refreshEnabled = value ?? false; },
  refreshing: (view, value) => { view.refreshing = value ?? false; },
  refreshThreshold: (view, value) => { view.refreshThreshold = value ?? 70; },
  refreshIndicatorOffset: (view, value) => { view.refreshIndicatorOffset = value ?? 60; },
  refreshTintColor: (view, value) => {
    view.refreshTintColor = value === undefined ? undefined : processColor(value);
  },
  refreshBackgroundColor: (view, value) => {
    view.refreshBackgroundColor = value === undefined ? undefined : processColor(value);
  },
  refreshIndicatorSize: (view, value) => { view.refreshIndicatorSize = value ?? 'default'; },
  refreshIndicatorHidden: (view, value) => { view.refreshIndicatorHidden = value ?? false; },
  onBandsLayout: (view, value) => { view.onBandsLayout = value; },
  onPageSelected: (view, value) => { view.onPageSelected = value; },
  onPageRevealed: (view, value) => { view.onPageRevealed = value; },
  onPageScroll: (view, value) => { view.onPageScroll = value; },
  onCollapsedChange: (view, value) => { view.onCollapsedChange = value; },
  onHeaderOffsetChange: (view, value) => { view.onHeaderOffsetChange = value; },
  onScrollOffsetChange: (view, value) => { view.onScrollOffsetChange = value; },
  onRefresh: (view, value) => { view.onRefresh = value; },
});

const Slot = registerView('CollapsibleTabsSlot', () => new NativeCollapsibleTabsSlot(), {
  ...viewPropsSetters,
  kind: (view, value) => { view.kind = value ?? 'page'; },
});

/**
 * Imperative handle exposed through `ref` on `CollapsibleTabView` and
 * `CollapsibleTabsShell`. Every method goes through the collapse engine: the
 * header follows the active list, so these move the list and let the header
 * follow instead of moving the header alone.
 */
export type CollapsibleTabsRef = {
  /** Scrolls a page's list to its top (default: the active page). The header comes back with it. */
  scrollToTop: (options?: { index?: number; animated?: boolean }) => void;
  /**
   * Moves the pager. Fires `onIndexChange` like a swipe would, so a controlled
   * `index` stays the source of truth. Use it for the `animated: false` jump a
   * prop change cannot express.
   */
  setIndex: (index: number, options?: { animated?: boolean }) => void;
  /** Scrolls the active list until the bands are fully collapsed. */
  collapse: (options?: { animated?: boolean }) => void;
  /**
   * Brings the bands back. Classic mode scrolls the active list to its top;
   * direction mode animates the header alone.
   */
  expand: (options?: { animated?: boolean }) => void;
  /** How far the bands have travelled, in points, read synchronously. */
  getHeaderOffset: () => number;
  /** The active list's offset from its content top, in points, read synchronously. */
  getScrollOffset: () => number;
};

export type CollapsibleTabsShellProps = {
  /** The collapsing header. */
  header: ReactNode;
  /** The pinned tab strip. */
  tabBar: ReactNode;
  /** One React tree per tab, in tab order. */
  pages: ReactNode[];
  /** Stable identities for `pages`, such as route keys. Defaults to their indices. */
  pageKeys?: readonly string[];
  index: number;
  onIndexChange: (index: number) => void;
  /** Fires once per crossing of `collapseThreshold`. */
  onCollapsedChange?: (collapsed: boolean) => void;
  collapseThreshold?: number;
  /** See `CollapsibleTabView`. Default `'classic'`. */
  collapseMode?: CollapseMode;
  swipeEnabled?: boolean;
  /** See `CollapsibleTabView`. Default true. */
  pinTabBar?: boolean;
  /** See `CollapsibleTabView`. Default true. */
  allowFullCollapse?: boolean;
  refreshing?: boolean;
  onRefresh?: () => void;
  refreshThreshold?: number;
  refreshIndicatorOffset?: number;
  refreshTintColor?: ColorValue;
  refreshBackgroundColor?: ColorValue;
  refreshIndicatorSize?: RefreshIndicatorSize;
  refreshIndicatorHidden?: boolean;
  onPageScroll?: PageScrollHandler;
  /** See `CollapsibleTabView`. Default 0. */
  headerMinHeight?: number;
  onHeaderOffsetChange?: HeaderOffsetHandler;
  onScrollOffsetChange?: ScrollOffsetHandler;
  /**
   * Mount a page's content once its tab has been visited or peeks into view.
   * The slot itself always mounts, so the pager has a stable child per tab.
   * Default true.
   */
  lazy?: boolean;
  /** Layout for the shell. It fills its parent by default (`flex: 1`). */
  layout?: SharedViewProps['layout'];
  style?: SharedViewProps['style'];
};

const headerLayout = { position: 'absolute', top: 0, left: 0, right: 0 } as const;
const pageLayout = { position: 'absolute', top: 0, left: 0, right: 0, bottom: 0 } as const;

type Bands = { header: number; tabBar: number };

function createBandsStore() {
  let bands: Bands = { header: 0, tabBar: 0 };
  const listeners = new Set<() => void>();
  return {
    get: () => bands,
    subscribe(listener: () => void) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    set(header: number, tabBar: number) {
      if (header === bands.header && tabBar === bands.tabBar) return;
      bands = { header, tabBar };
      for (const listener of listeners) listener();
    },
  };
}

/**
 * Low-level React host for the native shell. Takes the header, tab bar and
 * pages as ordinary React children; the platform places them and owns every
 * scroll-driven pixel. Prefer `CollapsibleTabView` unless you need this shape.
 */
export const CollapsibleTabsShell = forwardRef<CollapsibleTabsRef, CollapsibleTabsShellProps>(
  function CollapsibleTabsShell(props, ref) {
    const {
      header,
      tabBar,
      pages,
      pageKeys,
      index,
      collapseThreshold = 0,
      collapseMode = 'classic',
      swipeEnabled = true,
      pinTabBar = true,
      allowFullCollapse = true,
      refreshing = false,
      onRefresh,
      refreshThreshold = 70,
      refreshIndicatorOffset = 60,
      refreshTintColor,
      refreshBackgroundColor,
      refreshIndicatorSize = 'default',
      refreshIndicatorHidden = false,
      headerMinHeight = 0,
      lazy = true,
      layout,
      style,
    } = props;

    // Handlers read the latest props through a ref, so the native callbacks
    // stay the same objects across renders and are only re-wired when a
    // handler appears or disappears.
    const latest = useRef(props);
    useLayoutEffect(() => {
      latest.current = props;
    });

    const hostRef = useRef<NativeCollapsibleTabsView>(null);

    // Native measures the header and tab bar (NitroUI has no layout events)
    // and reports them during layout. The store update is deferred to a
    // microtask and read with useSyncExternalStore, which React flushes
    // synchronously, so pages re-pad before the frame is drawn.
    const [bandsStore] = useState(createBandsStore);
    const bands = useSyncExternalStore(bandsStore.subscribe, bandsStore.get);

    const [position] = useState(() => createPagePosition(index));

    const [visited, setVisited] = useState<ReadonlySet<number>>(() => new Set([index]));
    // Derived during render, not in an effect, so a lazy page never paints a
    // frame late: visited = previous ∪ {index}, pruned to the page count.
    const nextVisited = new Set<number>();
    visited.forEach((i) => {
      if (i < pages.length) nextVisited.add(i);
    });
    if (index < pages.length) nextVisited.add(index);
    let visitedChanged = nextVisited.size !== visited.size;
    if (!visitedChanged) {
      nextVisited.forEach((i) => {
        if (!visited.has(i)) visitedChanged = true;
      });
    }
    if (visitedChanged) setVisited(nextVisited);

    const [handlers] = useState(() => ({
      onBandsLayout(headerHeight: number, tabBarHeight: number) {
        queueMicrotask(() => bandsStore.set(headerHeight, tabBarHeight));
      },
      // Native announces a page the moment any sliver of it is on screen, so
      // a lazy page mounts while it is still sliding in.
      onPageRevealed(revealed: number) {
        setVisited((previous) => {
          if (previous.has(revealed)) return previous;
          const next = new Set(previous);
          next.add(revealed);
          return next;
        });
      },
      // The pager settling on the page JavaScript already selected is an
      // echo: forwarding it would make a tab press look like tapping the
      // active tab again, which apps use for scroll-to-top.
      onPageSelected(selected: number) {
        if (selected !== latest.current.index) latest.current.onIndexChange(selected);
      },
      onPageScroll(pagePosition: number, offset: number) {
        position.set(pagePosition + offset);
        latest.current.onPageScroll?.({ position: pagePosition, offset });
      },
      onCollapsedChange(collapsed: boolean) {
        latest.current.onCollapsedChange?.(collapsed);
      },
      onHeaderOffsetChange(offset: number, collapsibleHeight: number, pull: number) {
        latest.current.onHeaderOffsetChange?.({ offset, collapsibleHeight, pull });
      },
      onScrollOffsetChange(page: number, offset: number) {
        latest.current.onScrollOffsetChange?.({ index: page, offset });
      },
      onRefresh() {
        latest.current.onRefresh?.();
      },
    }));

    // Keep the position in step with a settled index, for listeners that
    // subscribe between swipes.
    useLayoutEffect(() => {
      if (Math.abs(position.value - index) >= 1) position.set(index);
    }, [index, position]);

    useImperativeHandle(
      ref,
      () => ({
        scrollToTop: (options) => hostRef.current?.scrollToTop(options?.index ?? -1, options?.animated ?? true),
        setIndex: (nextIndex, options) => hostRef.current?.setIndex(nextIndex, options?.animated ?? true),
        collapse: (options) => hostRef.current?.collapse(options?.animated ?? true),
        expand: (options) => hostRef.current?.expand(options?.animated ?? true),
        getHeaderOffset: () => hostRef.current?.getHeaderOffset() ?? 0,
        getScrollOffset: () => hostRef.current?.getScrollOffset() ?? 0,
      }),
      [],
    );

    const contextValue = useMemo<CollapsibleTabsContextValue>(
      () => ({
        isNativeShell: true,
        contentInsetTop: bands.header + bands.tabBar,
        activeIndex: index,
        position,
        scrollTabBarTo: (x, animated = true) => hostRef.current?.scrollTabBarTo(x, animated),
      }),
      [bands, index, position],
    );

    const hostLayout = useMemo(() => ({ flex: 1, ...layout }), [layout]);

    return (
      <CollapsibleTabsContext.Provider value={contextValue}>
        <Host
          ref={hostRef}
          layout={hostLayout}
          style={style}
          headerHeight={bands.header}
          tabBarHeight={bands.tabBar}
          selectedIndex={index}
          collapseThreshold={collapseThreshold}
          collapseMode={collapseMode}
          swipeEnabled={swipeEnabled}
          pinTabBar={pinTabBar}
          allowFullCollapse={allowFullCollapse}
          headerMinHeight={headerMinHeight}
          refreshEnabled={onRefresh != null}
          refreshing={refreshing}
          refreshThreshold={refreshThreshold}
          refreshIndicatorOffset={refreshIndicatorOffset}
          refreshTintColor={refreshTintColor}
          refreshBackgroundColor={refreshBackgroundColor}
          refreshIndicatorSize={refreshIndicatorSize}
          refreshIndicatorHidden={refreshIndicatorHidden}
          onBandsLayout={handlers.onBandsLayout}
          onPageRevealed={handlers.onPageRevealed}
          onPageSelected={handlers.onPageSelected}
          onPageScroll={handlers.onPageScroll}
          onCollapsedChange={handlers.onCollapsedChange}
          onHeaderOffsetChange={props.onHeaderOffsetChange ? handlers.onHeaderOffsetChange : undefined}
          onScrollOffsetChange={props.onScrollOffsetChange ? handlers.onScrollOffsetChange : undefined}
          onRefresh={handlers.onRefresh}
        >
          <Slot kind="header" layout={headerLayout}>
            {header}
          </Slot>
          <Slot kind="tabBar" layout={headerLayout}>
            {tabBar}
          </Slot>
          {pages.map((page, i) => (
            <Slot key={pageKeys?.[i] ?? i} kind="page" layout={pageLayout}>
              {!lazy || visited.has(i) ? page : null}
            </Slot>
          ))}
        </Host>
      </CollapsibleTabsContext.Provider>
    );
  },
);

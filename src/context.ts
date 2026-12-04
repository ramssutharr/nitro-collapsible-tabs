import { createContext, useContext } from 'react';

/**
 * The pager's continuous position (`1.4` is 40% of the way from tab 1 to tab
 * 2). Listeners run synchronously on the UI thread every frame the pager
 * moves, so update native views through refs there instead of React state.
 */
export type PagePosition = {
  readonly value: number;
  subscribe(listener: (position: number) => void): () => void;
};

export type CollapsibleTabsContextValue = {
  /** True when rendered inside the native shell. */
  isNativeShell: boolean;
  /**
   * Space tab pages must leave at the top of their scroll content: the header
   * and tab bar overlay the pager instead of stacking above it. `TabList` and
   * `TabScrollView` apply it for you.
   */
  contentInsetTop: number;
  /** Index of the page the pager is settled on. */
  activeIndex: number;
  /** The pager's live position. */
  position: PagePosition;
  /** Scrolls the first horizontal scroll view inside the tab bar to `x` points. */
  scrollTabBarTo: (x: number, animated?: boolean) => void;
};

const restingPosition: PagePosition = {
  value: 0,
  subscribe: () => () => {},
};

export const CollapsibleTabsContext = createContext<CollapsibleTabsContextValue>({
  isNativeShell: false,
  contentInsetTop: 0,
  activeIndex: 0,
  position: restingPosition,
  scrollTabBarTo: () => {},
});

export const useCollapsibleTabs = () => useContext(CollapsibleTabsContext);

export function createPagePosition(initial: number): PagePosition & { set(value: number): void } {
  const listeners = new Set<(position: number) => void>();
  let value = initial;
  return {
    get value() {
      return value;
    },
    set(next: number) {
      if (next === value) return;
      value = next;
      for (const listener of listeners) listener(next);
    },
    subscribe(listener) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
  };
}

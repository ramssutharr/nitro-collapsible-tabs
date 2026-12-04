import { useMemo, type ComponentType, type ReactElement, type Ref } from 'react';
import {
  List,
  ScrollView,
  ScrollViewContent,
  type EdgeInsets,
  type SharedViewProps,
  type ListProps,
  type ScrollViewProps,
  type ScrollViewContentProps,
} from 'nitro-ui-renderer';

import { useCollapsibleTabs } from './context';

type LayoutStyleProps = NonNullable<SharedViewProps['layout']>;

type PaddedProps = { contentPadding?: Partial<EdgeInsets> };

/**
 * Wraps a list component so it works as a tab body: its `contentPadding.top`
 * grows by the header and tab-bar height the shell reports, because the bands
 * overlay the pager instead of stacking above it.
 *
 * The component must accept `contentPadding` the way NitroUI's `List` does.
 *
 *   const TabFeed = createTabList(MyVirtualizedFeed);
 */
export function createTabList<P extends PaddedProps>(Component: ComponentType<P>) {
  function TabListWrapper(props: P & { ref?: Ref<unknown> }) {
    const { contentInsetTop } = useCollapsibleTabs();
    const { contentPadding } = props;
    const padding = useMemo(
      () => ({ ...contentPadding, top: (contentPadding?.top ?? 0) + contentInsetTop }),
      [contentPadding, contentInsetTop],
    );
    const Any = Component as ComponentType<P>;
    return <Any {...props} contentPadding={padding} />;
  }
  TabListWrapper.displayName = `TabList(${Component.displayName ?? Component.name ?? 'List'})`;
  return TabListWrapper;
}

/** NitroUI's recycling `List`, padded under the header and tab bar. */
export const TabList = createTabList(List as ComponentType<ListProps<any>>) as <Types>(
  props: ListProps<Types>,
) => ReactElement;

export type TabScrollViewProps = ScrollViewProps & {
  /** Layout for the scroll content. Its top padding grows by the bands' height. */
  contentLayout?: LayoutStyleProps;
  contentStyle?: ScrollViewContentProps['style'];
};

const ownTopPadding = (layout?: LayoutStyleProps) => {
  const value = layout?.paddingTop ?? layout?.paddingVertical ?? layout?.padding;
  return typeof value === 'number' ? value : 0;
};

/**
 * A `ScrollView` with its `ScrollViewContent` built in, padded under the
 * header and tab bar. Put the page's content straight inside.
 */
export function TabScrollView({ contentLayout, contentStyle, children, ...props }: TabScrollViewProps) {
  const { contentInsetTop } = useCollapsibleTabs();
  const layout = useMemo(
    () => ({ ...contentLayout, paddingTop: ownTopPadding(contentLayout) + contentInsetTop }),
    [contentLayout, contentInsetTop],
  );
  return (
    <ScrollView contentInsetAdjustmentBehavior="never" {...props}>
      <ScrollViewContent layout={layout} style={contentStyle}>
        {children}
      </ScrollViewContent>
    </ScrollView>
  );
}

import { useLayoutEffect, useMemo, useRef, useState } from 'react';
import {
  List,
  TapGestureRecognizer,
  Text,
  View,
  createListDataSource,
  processColor,
  type ColorValue,
  type FontAsset,
  type FontWeight,
  type SharedViewProps,
  type ListItem,
  type StyleProps,
  type ViewRef,
} from 'nitro-ui-renderer';
import type { Label } from 'nitro-ui-renderer/hybrids';

import { useCollapsibleTabs, type PagePosition } from './context';
import type { Route } from './types';

type LayoutProps = NonNullable<SharedViewProps['layout']>;

export type TabBarLabelStyle = {
  fontSize?: number;
  fontWeight?: FontWeight;
  font?: FontAsset;
};

export type TabBarProps<T extends Route = Route> = {
  routes: T[];
  index: number;
  onIndexChange: (index: number) => void;
  /** Called on every press, before `onIndexChange`, including a press on the active tab. */
  onTabPress?: (route: T, index: number) => void;
  activeColor?: ColorValue;
  inactiveColor?: ColorValue;
  indicatorColor?: ColorValue;
  backgroundColor?: ColorValue;
  /** Hairline under the strip. Pass `null` to remove it. */
  borderColor?: ColorValue | null;
  /** Height of the strip. Default 44. */
  height?: number;
  /** Thickness of the underline. Default 3. */
  indicatorHeight?: number;
  /** Extra layout for the strip's root. */
  layout?: LayoutProps;
  /** Extra style for the strip's root. */
  style?: StyleProps;
  /** Extra layout for each tab. Default horizontal padding is 12. */
  tabLayout?: LayoutProps;
  labelStyle?: TabBarLabelStyle;
  /**
   * Scroll the strip when the tabs overflow (default true). With `false` the
   * tabs share the width equally.
   */
  scrollEnabled?: boolean;
  /**
   * The pager's continuous position, so the underline and label colour track
   * the finger. Inside a `CollapsibleTabView` the shell's position is used
   * automatically; pass one only to drive the strip from somewhere else.
   * Without either, the strip snaps to `index`.
   */
  position?: PagePosition;
};

type TabData = { title: string; index: number };
type TabTypes = { tab: TabData };

type ItemTheme = {
  active: number;
  inactive: number;
  indicatorColor: ColorValue;
  height: number;
  indicatorHeight: number;
  tabLayout?: LayoutProps;
  labelStyle?: TabBarLabelStyle;
  fill: boolean;
  position: PagePosition;
  onPress: (index: number) => void;
};

const staticPosition = (value: number): PagePosition => ({ value, subscribe: () => () => {} });

/**
 * Default pinned tab strip: labels with an underline that grows and fades in
 * step with the swipe. Pass `renderTabBar` to `CollapsibleTabView` for
 * anything custom.
 */
export function TabBar<T extends Route = Route>({
  routes,
  index,
  onIndexChange,
  onTabPress,
  activeColor = '#111111',
  inactiveColor = '#8A8A8E',
  indicatorColor = '#111111',
  backgroundColor = '#FFFFFF',
  borderColor = 'rgba(128,128,128,0.35)',
  height = 44,
  indicatorHeight = 3,
  layout,
  style,
  tabLayout,
  labelStyle,
  scrollEnabled = true,
  position,
}: TabBarProps<T>) {
  const shell = useCollapsibleTabs();
  const settled = useMemo(() => staticPosition(index), [index]);
  const driver = position ?? (shell.isNativeShell ? shell.position : settled);

  const latest = useRef({ routes, onTabPress, onIndexChange });
  useLayoutEffect(() => {
    latest.current = { routes, onTabPress, onIndexChange };
  });
  const [onPress] = useState(() => (i: number) => {
    const { routes: currentRoutes, onTabPress: press, onIndexChange: change } = latest.current;
    const route = currentRoutes[i];
    if (route === undefined) return;
    press?.(route, i);
    change(i);
  });

  const active = processColor(activeColor);
  const inactive = processColor(inactiveColor);
  const theme = useMemo<ItemTheme>(
    () => ({
      active,
      inactive,
      indicatorColor,
      height,
      indicatorHeight,
      tabLayout,
      labelStyle,
      fill: !scrollEnabled,
      position: driver,
      onPress,
    }),
    [active, inactive, indicatorColor, height, indicatorHeight, tabLayout, labelStyle, scrollEnabled, driver, onPress],
  );

  const rootLayout = useMemo<LayoutProps>(
    () => ({ height: height + (borderColor ? 1 : 0), ...layout }),
    [height, borderColor, layout],
  );
  const rootStyle = useMemo<StyleProps>(() => ({ background: backgroundColor, ...style }), [backgroundColor, style]);

  return (
    <View layout={rootLayout} style={rootStyle}>
      {scrollEnabled ? (
        <ScrollingTabs routes={routes} index={index} theme={theme} />
      ) : (
        <View layout={{ flexDirection: 'row', height }}>
          {routes.map((route, i) => (
            <TabBarItem key={route.key} title={route.title} index={i} theme={theme} />
          ))}
        </View>
      )}
      {borderColor ? <View layout={{ height: 1 }} style={{ background: borderColor }} /> : null}
    </View>
  );
}

/**
 * Overflowing tabs live in a horizontal `List`, NitroUI's only horizontal
 * scroller on both platforms. The shell recognises it as a sideways strip, so
 * swiping it scrolls the tabs instead of collapsing the header.
 */
function ScrollingTabs<T extends Route>({ routes, index, theme }: { routes: T[]; index: number; theme: ItemTheme }) {
  const [dataSource] = useState(() => createListDataSource<TabTypes>());
  useLayoutEffect(() => {
    dataSource.replaceData(
      routes.map<ListItem<TabTypes>>((route, i) => ({
        key: route.key,
        type: 'tab',
        data: { title: route.title, index: i },
      })),
    );
  }, [dataSource, routes]);

  const renderers = useMemo(
    () => ({
      tab: ({ item }: { item: ListItem<TabTypes, 'tab'> }) => (
        <TabBarItem title={item.data.title} index={item.data.index} theme={theme} />
      ),
    }),
    [theme],
  );

  const activeKey = routes[index]?.key;
  const anchorItem = useMemo(
    () => (activeKey === undefined ? undefined : { type: 'tab' as const, key: activeKey, alignment: 0.5 }),
    [activeKey],
  );

  return (
    <List
      dataSource={dataSource}
      renderers={renderers}
      horizontal
      anchorItem={anchorItem}
      estimatedItemSize={96}
      contentPadding={{ left: 4, right: 4 }}
      showsHorizontalScrollIndicator={false}
      layout={{ flex: 0, height: theme.height }}
    />
  );
}

/** 1 when the pager sits on `index`, fading to 0 one page away on either side. */
const progressFor = (position: number, index: number) => Math.max(0, 1 - Math.abs(position - index));

function mixChannel(from: number, to: number, shift: number, t: number) {
  const a = (from >>> shift) & 0xff;
  const b = (to >>> shift) & 0xff;
  return Math.round(a + (b - a) * t) << shift;
}

/** Interpolates two 0xRRGGBBAA colours. */
function mixColor(from: number, to: number, t: number) {
  return (
    (mixChannel(from, to, 24, t) | mixChannel(from, to, 16, t) | mixChannel(from, to, 8, t) | mixChannel(from, to, 0, t)) >>>
    0
  );
}

function TabBarItem({ title, index, theme }: { title: string; index: number; theme: ItemTheme }) {
  const labelRef = useRef<Label>(null);
  const indicatorRef = useRef<ViewRef>(null);

  const [tap] = useState(() => new TapGestureRecognizer());
  useLayoutEffect(() => {
    tap.onTap = () => theme.onPress(index);
    return () => {
      tap.onTap = undefined;
    };
  }, [tap, theme, index]);

  // Per-frame updates go straight to the native views: the listener runs in
  // the same frame the pager moves, without a React render.
  useLayoutEffect(() => {
    const apply = (position: number) => {
      const t = progressFor(position, index);
      const label = labelRef.current;
      const indicator = indicatorRef.current;
      if (label) {
        label.color = mixColor(theme.inactive, theme.active, t);
        // A Label applies text attributes in afterUpdate, which the renderer
        // only calls after a React commit (iOS ignores the colour otherwise).
        label.afterUpdate();
      }
      if (indicator) {
        indicator.opacity = t;
        // The underline shrinks toward the centre as it fades, as in the
        // React Native strip (label width - 30 at rest on a neighbour).
        const frame = indicator.getFrame();
        const rest = frame.width > 0 ? Math.max(0, frame.width - 30) / frame.width : 0;
        indicator.setScale(rest + (1 - rest) * t, 1, 1);
      }
    };
    apply(theme.position.value);
    return theme.position.subscribe(apply);
  }, [theme, index]);

  const initial = progressFor(theme.position.value, index);

  return (
    <View
      gestureRecognizers={[tap]}
      layout={{
        height: theme.height,
        paddingHorizontal: 12,
        alignItems: 'center',
        justifyContent: 'center',
        ...(theme.fill ? { flex: 1 } : null),
        ...theme.tabLayout,
      }}
    >
      <View layout={{ height: theme.height, justifyContent: 'center' }}>
        <Text
          ref={labelRef}
          numberOfLines={1}
          fontSize={theme.labelStyle?.fontSize ?? 15}
          fontWeight={theme.labelStyle?.fontWeight ?? 'medium'}
          font={theme.labelStyle?.font}
          color={mixColor(theme.inactive, theme.active, initial)}
        >
          {title}
        </Text>
        <View
          ref={indicatorRef}
          layout={{ position: 'absolute', left: 0, right: 0, bottom: 0, height: theme.indicatorHeight }}
          style={{
            background: theme.indicatorColor,
            cornerRadius: theme.indicatorHeight,
            maskedCorners: ['topLeft', 'topRight'],
            opacity: initial,
          }}
        />
      </View>
    </View>
  );
}

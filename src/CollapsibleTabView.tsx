import {
  useInsertionEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react';
import { ScrollView, ScrollViewContent, TapGestureRecognizer, Text, View, type StyleProps, type ViewDefinitionMap } from 'nitro-ui-renderer';

import { CollapsibleTabsController } from './CollapsibleTabsController.nitro';

export type Route = { key: string; title: string };

export type TabBarRenderProps<T extends Route = Route> = {
  routes: readonly T[];
  index: number;
  onIndexChange: (index: number) => void;
};

export type CollapsibleTabViewProps<T extends Route = Route> = {
  navigationState: { index: number; routes: readonly T[] };
  onIndexChange: (index: number) => void;
  renderHeader: () => ReactNode;
  /** Height of the scroll-away header in points. */
  headerHeight: number;
  renderScene: (props: { route: T }) => ReactNode;
  renderTabBar?: (props: TabBarRenderProps<T>) => ReactNode;
  tabBarHeight?: number;
  tabBarBackground?: StyleProps['background'];
};

const DEFAULT_TAB_BAR_HEIGHT = 48;
const WHITE = 0xffffffff;

export function CollapsibleTabView<T extends Route>(props: CollapsibleTabViewProps<T>) {
  const { routes, index } = props.navigationState;
  const activeRoute = routes[index] ?? routes[0];
  if (!activeRoute) return null;

  return <ProfileTabs {...props} activeRoute={activeRoute} index={routes[index] ? index : 0} />;
}

function ProfileTabs<T extends Route>({
  navigationState: { routes },
  activeRoute,
  index,
  onIndexChange,
  renderHeader,
  headerHeight: specifiedHeaderHeight,
  renderScene,
  renderTabBar,
  tabBarHeight: specifiedTabBarHeight = DEFAULT_TAB_BAR_HEIGHT,
  tabBarBackground = WHITE,
}: CollapsibleTabViewProps<T> & { activeRoute: T; index: number }) {
  const headerHeight = Number.isFinite(specifiedHeaderHeight) ? Math.max(0, specifiedHeaderHeight) : 0;
  const tabBarHeight = Number.isFinite(specifiedTabBarHeight)
    ? Math.max(0, specifiedTabBarHeight)
    : DEFAULT_TAB_BAR_HEIGHT;
  const [controller] = useState(() => new CollapsibleTabsController());
  const [viewportHeight, setViewportHeight] = useState(0);
  const contentRef = useRef<ViewDefinitionMap['ScrollViewContent']['view']>(null);
  const tabBarRef = useRef<ViewDefinitionMap['View']['view']>(null);
  const positions = useRef(new Map<string, number>());
  const previousPosition = useRef<number | null>(null);
  const routeKey = activeRoute.key;

  useLayoutEffect(() => {
    const content = contentRef.current;
    const tabBar = tabBarRef.current;
    if (!content || !tabBar) return;

    controller.attach(content, tabBar, setViewportHeight);
    setViewportHeight(controller.getViewportHeight());
    return () => controller.detach();
  }, [controller]);

  useInsertionEffect(() => () => {
    // Capture the old offset before NitroUI lays out the next scene and clamps it.
    const offset = Math.max(0, controller.getScrollOffset());
    positions.current.set(routeKey, offset);
    previousPosition.current = offset;
  }, [controller, routeKey]);

  useLayoutEffect(() => {
    controller.setHeaderHeight(headerHeight);
    const offset = previousPosition.current;
    if (offset === null) return;

    previousPosition.current = null;
    const restored = positions.current.get(routeKey) ?? headerHeight;
    controller.scrollTo(offset < headerHeight ? offset : Math.max(headerHeight, restored));
  }, [controller, headerHeight, routeKey]);

  useLayoutEffect(() => {
    // A removed route can later be reinserted with a fresh scene.
    if (positions.current.size === 0) return;
    const routeKeys = new Set(routes.map(route => route.key));
    for (const key of positions.current.keys()) {
      if (!routeKeys.has(key)) positions.current.delete(key);
    }
  }, [routes]);

  const tabBarProps = { routes, index, onIndexChange };
  return (
    <ScrollView contentInsetAdjustmentBehavior="never" showsHorizontalScrollIndicator={false}>
      <ScrollViewContent ref={contentRef} layout={{ minHeight: viewportHeight + headerHeight }}>
        <View layout={{ height: headerHeight, flexShrink: 0, overflow: 'hidden' }}>
          {renderHeader()}
        </View>
        <View
          ref={tabBarRef}
          layout={{ height: tabBarHeight, flexShrink: 0 }}
          style={{ background: tabBarBackground }}
        >
          {renderTabBar ? renderTabBar(tabBarProps) : <TabBar {...tabBarProps} />}
        </View>
        <View><View key={routeKey}>{renderScene({ route: activeRoute })}</View></View>
      </ScrollViewContent>
    </ScrollView>
  );
}

function TabBar<T extends Route>({ routes, index, onIndexChange }: TabBarRenderProps<T>) {
  return (
    <View layout={{ flex: 1, flexDirection: 'row' }}>
      {routes.map((route, routeIndex) => (
        <TabButton
          key={route.key}
          index={routeIndex}
          title={route.title}
          selected={index === routeIndex}
          onIndexChange={onIndexChange}
        />
      ))}
    </View>
  );
}

function TabButton({ index, title, selected, onIndexChange }: {
  index: number;
  title: string;
  selected: boolean;
  onIndexChange: (index: number) => void;
}) {
  const tap = useMemo(() => new TapGestureRecognizer(), []);
  useLayoutEffect(() => {
    tap.onTap = () => {
      if (!selected) onIndexChange(index);
    };
    return () => { tap.onTap = undefined; };
  }, [tap, index, onIndexChange, selected]);

  return (
    <View
      layout={{ flex: 1, alignItems: 'center', justifyContent: 'center', borderWidth: selected ? 1 : 0 }}
      style={{ borderColor: 0x365bccff }}
      gestureRecognizers={[tap]}
    >
      <Text color={selected ? 0x2548b8ff : 0x454955ff} fontWeight={selected ? 'semibold' : 'regular'}>
        {title}
      </Text>
    </View>
  );
}

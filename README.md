# NitroUI Collapsible Tabs

A collapsible profile header, a pinned tab bar and swipeable tabs for Margelo's NitroUI. Each tab scrolls its own native list. The header follows the active list in the same frame, on the UI thread, with no JavaScript in the scroll path.

It is the NitroUI counterpart of `react-native-collapsible-tabs-native` and has the same feature set:

- a native pager (`UIScrollView` paging on iOS, `ViewPager2` on Android) with swipe between tabs
- one independent list per tab: NitroUI's recycling `List` or a `ScrollView`
- pages that mount lazily, including when they first peek into view during a swipe
- neighbouring pages kept level with the header, so a swipe never reveals a page at the wrong height
- short tabs that can still collapse the header (`allowFullCollapse`)
- drags that start on the header or tab bar scroll the page, with a fling, while horizontal strips in the header keep their own sideways swipe
- container pull-to-refresh, from the list or the header
- `classic` or `direction` collapse, a pinned or scrolling tab bar, and a header strip that stays visible (`headerMinHeight`)
- per-frame callbacks for header effects, and an imperative ref API
- a default tab bar whose underline and label colour track the swipe

## Install

For an app on NitroUI 0.3.0 with React 19.3.0:

```sh
bun add nitro-collapsible-tabs
bun run nitro-ui prepare
```

Rebuild your iOS or Android app after adding the package. NitroUI generates and links the module during `prepare`.

## Use

```tsx
import { useState } from 'react';
import { Text, View, createListDataSource } from 'nitro-ui-renderer';
import { CollapsibleTabView, TabList, TabScrollView, type Route } from 'nitro-collapsible-tabs';

const routes: Route[] = [
  { key: 'posts', title: 'Posts' },
  { key: 'about', title: 'About' },
];

export function Profile() {
  const [index, setIndex] = useState(0);
  return (
    <CollapsibleTabView
      navigationState={{ index, routes }}
      onIndexChange={setIndex}
      renderHeader={() => (
        <View layout={{ padding: 20 }}>
          <Text fontSize={26} fontWeight="bold">Maya Shah</Text>
          <Text>Photographer and trail guide</Text>
        </View>
      )}
      renderScene={({ route }) => (route.key === 'posts' ? <Posts /> : <About />)}
    />
  );
}

type Row = { row: { title: string } };

function Posts() {
  const [dataSource] = useState(() => {
    const source = createListDataSource<Row>();
    source.replaceData(
      Array.from({ length: 50 }, (_, i) => ({ key: String(i), type: 'row' as const, data: { title: `Post ${i + 1}` } })),
    );
    return source;
  });
  return (
    <TabList
      dataSource={dataSource}
      renderers={{ row: ({ item }) => <Text layout={{ padding: 20 }}>{item.data.title}</Text> }}
    />
  );
}

function About() {
  return (
    <TabScrollView contentLayout={{ padding: 20 }}>
      <Text>Short pages still collapse the header.</Text>
    </TabScrollView>
  );
}
```

Give `CollapsibleTabView` a bounded height (it fills its parent). The header measures itself, so it needs no fixed height.

The header and tab bar overlay the pager rather than sitting above it. Each page's list therefore has to start below them:

- `TabList` is NitroUI's `List` with the header and tab-bar height added to `contentPadding.top`.
- `TabScrollView` is a `ScrollView` with its `ScrollViewContent` built in and padded the same way. Put the page's content straight inside it.
- `createTabList(Component)` wraps any list component that accepts `contentPadding` the way `List` does.

Use the first vertical list in a page as the page's scroller. A horizontal list inside a page keeps its own sideways swipe.

## Props

| Prop | Default | |
| --- | --- | --- |
| `navigationState` | | `{ index, routes }`. `index` is controlled. |
| `onIndexChange` | | Called when a swipe, a tab press or `setIndex` selects a tab. |
| `renderScene` | | `({ route }) => ReactNode`. |
| `renderHeader` | | The collapsing header. |
| `renderTabBar` | `TabBar` | `({ routes, index, onIndexChange, position }) => ReactNode`. `position` is the pager's live position, for a custom indicator. |
| `tabBarProps` | | Props for the default `TabBar` (see below). |
| `lazy` | `true` | Mount a tab on first visit, or when it first peeks into view. |
| `swipeEnabled` | `true` | Swipe between tabs. |
| `collapseMode` | `'classic'` | `'classic'`: the header mirrors the active list's position. `'direction'`: any upward scroll reveals the header and any downward scroll hides it. |
| `pinTabBar` | `true` | `false` lets the tab bar scroll away with the header. |
| `headerMinHeight` | `0` | Bottom strip of the header, in points, that stays visible above the tab bar, such as a search bar. |
| `allowFullCollapse` | `true` | Give tabs too short to collapse the header exactly the scroll range they lack. |
| `collapseThreshold` | `0` | Header offset, in points, past which `onCollapsedChange(true)` fires. |
| `onCollapsedChange` | | `(collapsed) => void`, for swapping a title into a sticky bar. |
| `onRefresh` | | Enables pull-to-refresh. Keep `refreshing` true until the work is done. |
| `refreshing` | `false` | Shows the spinner. |
| `refreshThreshold` | `70` | Pull distance, in points, that triggers a refresh. |
| `refreshIndicatorOffset` | `60` | Where the spinner rests while refreshing, in points from the top. |
| `refreshTintColor` | | Spinner colour. |
| `refreshBackgroundColor` | | Colour of the disc behind the spinner. |
| `refreshIndicatorSize` | `'default'` | `'default'` or `'large'`. |
| `refreshIndicatorHidden` | `false` | Hide the native spinner and draw your own. The gesture and `onRefresh` still fire. |
| `onPageScroll` | | `({ position, offset })`, per frame while the pager moves. |
| `onHeaderOffsetChange` | | `({ offset, collapsibleHeight, pull })`, per frame while the header moves. `offset / collapsibleHeight` is the collapse progress. `pull` is the over-drag past the top on iOS, and always 0 on Android. |
| `onScrollOffsetChange` | | `({ index, offset })`, per frame while the active list moves, and once when the active tab changes. |
| `layout`, `style` | | Layout and style for the root. |

The per-frame callbacks run synchronously in the frame the native view moves. They are only wired up while a handler is set. Drive header effects from them through view refs (`setScale`, `setTranslation`, `opacity`) rather than React state.

## Ref

```tsx
const tabs = useRef<CollapsibleTabsRef>(null);
<CollapsibleTabView ref={tabs} ... />;

tabs.current?.scrollToTop();                      // active tab; the header comes back with it
tabs.current?.scrollToTop({ index: 2, animated: false });
tabs.current?.setIndex(3, { animated: false });   // fires onIndexChange like a swipe
tabs.current?.collapse();
tabs.current?.expand();
tabs.current?.getHeaderOffset();                  // points, read synchronously
tabs.current?.getScrollOffset();
```

The commands move the active list, and the header follows it. They take effect right after the current React commit, so they are safe to call from effects.

A common pattern is to scroll to the top when the user taps the active tab:

```tsx
tabBarProps={{ onTabPress: (_, i) => { if (i === index) tabs.current?.scrollToTop(); } }}
```

## Tab bar

`TabBar` is the default strip. You can also use it inside `renderTabBar`.

| Prop | Default | |
| --- | --- | --- |
| `activeColor`, `inactiveColor` | | Label colours, blended as the pager moves. |
| `indicatorColor` | | Underline colour. |
| `backgroundColor` | | Strip background. |
| `borderColor` | | Hairline under the strip. `null` removes it. |
| `height` | `44` | Strip height. |
| `indicatorHeight` | `3` | Underline thickness. |
| `scrollEnabled` | `true` | Scroll the strip when the tabs overflow, keeping the active tab centred. With `false` the tabs share the width. |
| `labelStyle` | | `{ fontSize, fontWeight, font }`. |
| `tabLayout`, `layout`, `style` | | Extra layout for each tab, and layout and style for the root. |
| `onTabPress` | | `(route, index)`, called on every press, including on the active tab. |

## Lower-level shell

`CollapsibleTabsShell` takes `header`, `tabBar` and `pages` as React nodes, plus the same behaviour props and ref as `CollapsibleTabView`. Use it when the route-based API does not fit. Inside the shell, `useCollapsibleTabs()` returns `contentInsetTop` (the bands' height) and `position` (the pager's live position).

## Example

See the [example app](example/README.md). It runs every feature on iOS and Android and includes the UI tests used to verify them.

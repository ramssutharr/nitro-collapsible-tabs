import { useCallback, useLayoutEffect, useMemo, useRef, useState } from 'react';
import {
  List,
  TapGestureRecognizer,
  Text,
  View,
  createListDataSource,
  useSafeAreaInsets,
  type ListItem,
  type ViewRef,
} from 'nitro-ui-renderer';
import {
  CollapsibleTabView,
  TabList,
  TabScrollView,
  type CollapsibleTabsRef,
  type Route,
} from 'nitro-collapsible-tabs';

const routes: Route[] = [
  { key: 'posts', title: 'Posts' },
  { key: 'photos', title: 'Photos' },
  { key: 'likes', title: 'Likes' },
  { key: 'reels', title: 'Reels' },
  { key: 'tagged', title: 'Tagged' },
  { key: 'about', title: 'About' },
];

const HEADER_COVER = 150;
const ACCENT = '#4F46E5';

export function App() {
  const insets = useSafeAreaInsets();
  const tabs = useRef<CollapsibleTabsRef>(null);
  const [index, setIndex] = useState(0);
  const [collapsed, setCollapsed] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [direction, setDirection] = useState(false);
  const [pinTabBar, setPinTabBar] = useState(true);
  const [searchBar, setSearchBar] = useState(false);

  // Per-frame header effects go straight to native views through refs.
  const avatar = useRef<ViewRef>(null);
  const cover = useRef<ViewRef>(null);
  const pill = useRef<ViewRef>(null);

  const onHeaderOffsetChange = useCallback(
    ({ offset, collapsibleHeight, pull }: { offset: number; collapsibleHeight: number; pull: number }) => {
      const progress = Math.min(1, offset / Math.max(1, collapsibleHeight));
      const scale = 1 - 0.4 * progress;
      avatar.current?.setScale(scale, scale, 1);
      avatar.current?.setTranslation(0, 18 * progress, 0);
      // Cover stretches while pulling, and drifts at half speed as it collapses.
      const stretch = 1 + pull / HEADER_COVER;
      cover.current?.setScale(stretch, stretch, 1);
      cover.current?.setTranslation(0, offset * 0.5 - pull / 2, 0);
    },
    [],
  );

  const onScrollOffsetChange = useCallback(({ offset }: { index: number; offset: number }) => {
    pill.current && (pill.current.opacity = offset > 900 ? 1 : 0);
  }, []);

  const onRefresh = useCallback(() => {
    setRefreshing(true);
    setTimeout(() => setRefreshing(false), 1500);
  }, []);

  const renderScene = useCallback(({ route }: { route: Route }) => {
    switch (route.key) {
      case 'posts':
        return <Feed count={80} label="Post" />;
      case 'photos':
        return <PhotoGrid />;
      case 'likes':
        return <ShortPage text="Only two likes so far. The header still collapses here." rows={2} />;
      case 'reels':
        return <Feed count={30} label="Reel" />;
      case 'tagged':
        return <ShortPage text="Nothing tagged yet." rows={0} />;
      default:
        return <About />;
    }
  }, []);

  const renderHeader = useCallback(
    () => (
      <View style={{ background: '#FFFFFF' }}>
        <View layout={{ height: HEADER_COVER, overflow: 'hidden' }}>
          <View
            ref={cover}
            layout={{ position: 'absolute', top: 0, left: 0, right: 0, bottom: 0 }}
            style={{
              background: {
                type: 'linear-gradient',
                colors: ['#6366F1', '#EC4899'],
                start: { x: 0, y: 0 },
                end: { x: 1, y: 1 },
              },
            }}
          />
        </View>
        <View layout={{ paddingHorizontal: 20, paddingBottom: 16 }}>
          <View
            ref={avatar}
            layout={{ width: 84, height: 84, marginTop: -42 }}
            style={{ background: '#111827', cornerRadius: 42, borderColor: '#FFFFFF' }}
          />
          <Text fontSize={24} fontWeight="bold" layout={{ marginTop: 10 }}>
            Maya Shah
          </Text>
          <Text color="#6B7280" layout={{ marginTop: 4 }}>
            Photographer and trail guide. Pull down to refresh.
          </Text>
          <Chips />
          <View layout={{ flexDirection: 'row', flexWrap: 'wrap', marginTop: 12, gap: 8 }}>
            <Button title="Collapse" onPress={() => tabs.current?.collapse()} />
            <Button title="Expand" onPress={() => tabs.current?.expand()} />
            <Button
              title={direction ? 'Mode: direction' : 'Mode: classic'}
              onPress={() => setDirection((value) => !value)}
            />
            <Button title={pinTabBar ? 'Tab bar: pinned' : 'Tab bar: scrolls'} onPress={() => setPinTabBar((v) => !v)} />
            <Button title={searchBar ? 'Search bar: on' : 'Search bar: off'} onPress={() => setSearchBar((v) => !v)} />
            <Button title="Jump to About" onPress={() => tabs.current?.setIndex(5, { animated: false })} />
          </View>
        </View>
        {searchBar ? (
          <View layout={{ height: 52, paddingHorizontal: 16, justifyContent: 'center' }} style={{ background: '#FFFFFF' }}>
            <View layout={{ height: 36, paddingHorizontal: 12, justifyContent: 'center' }} style={{ background: '#F3F4F6', cornerRadius: 10 }}>
              <Text color="#9CA3AF">Search Maya's posts</Text>
            </View>
          </View>
        ) : null}
      </View>
    ),
    [direction, pinTabBar, searchBar],
  );

  return (
    <View layout={{ flex: 1, paddingTop: insets.top }} style={{ background: '#FFFFFF' }}>
      <View layout={{ height: 44, justifyContent: 'center', alignItems: 'center' }}>
        <Text fontWeight="semibold" fontSize={17}>
          {collapsed ? 'Maya Shah' : 'Profile'}
        </Text>
      </View>
      <CollapsibleTabView
        ref={tabs}
        navigationState={{ index, routes }}
        onIndexChange={setIndex}
        renderScene={renderScene}
        renderHeader={renderHeader}
        tabBarProps={{
          activeColor: ACCENT,
          indicatorColor: ACCENT,
          onTabPress: (_, i) => {
            if (i === index) tabs.current?.scrollToTop();
          },
        }}
        collapseThreshold={120}
        onCollapsedChange={setCollapsed}
        collapseMode={direction ? 'direction' : 'classic'}
        pinTabBar={pinTabBar}
        headerMinHeight={searchBar ? 52 : 0}
        refreshing={refreshing}
        onRefresh={onRefresh}
        refreshTintColor={ACCENT}
        onHeaderOffsetChange={onHeaderOffsetChange}
        onScrollOffsetChange={onScrollOffsetChange}
      />
      <View
        ref={pill}
        layout={{ position: 'absolute', bottom: insets.bottom + 24, left: 0, right: 0, alignItems: 'center' }}
        style={{ opacity: 0 }}
      >
        <Button title="↑ Back to top" filled onPress={() => tabs.current?.scrollToTop()} />
      </View>
    </View>
  );
}

function Button({ title, onPress, filled }: { title: string; onPress: () => void; filled?: boolean }) {
  const [tap] = useState(() => new TapGestureRecognizer());
  useLayoutEffect(() => {
    tap.onTap = onPress;
  }, [tap, onPress]);
  return (
    <View
      gestureRecognizers={[tap]}
      layout={{ height: 32, paddingHorizontal: 12, justifyContent: 'center' }}
      style={{ background: filled ? ACCENT : '#EEF2FF', cornerRadius: 16 }}
    >
      <Text fontSize={13} fontWeight="semibold" color={filled ? '#FFFFFF' : ACCENT}>
        {title}
      </Text>
    </View>
  );
}

type ChipTypes = { chip: { label: string } };

/** A horizontal strip inside the header: it keeps its own sideways swipe. */
function Chips() {
  const [dataSource] = useState(() => {
    const source = createListDataSource<ChipTypes>();
    source.replaceData(
      ['Trails', 'Alps', 'Film', 'Night sky', 'Coast', 'Desert', 'Glaciers', 'Forests', 'Cities'].map<
        ListItem<ChipTypes>
      >((label) => ({ key: label, type: 'chip', data: { label } })),
    );
    return source;
  });
  const renderers = useMemo(
    () => ({
      chip: ({ item }: { item: ListItem<ChipTypes, 'chip'> }) => (
        <View layout={{ height: 34, paddingHorizontal: 4, justifyContent: 'center' }}>
          <View layout={{ height: 30, paddingHorizontal: 12, justifyContent: 'center' }} style={{ background: '#F3F4F6', cornerRadius: 15 }}>
            <Text fontSize={13}>{item.data.label}</Text>
          </View>
        </View>
      ),
    }),
    [],
  );
  return (
    <List
      dataSource={dataSource}
      renderers={renderers}
      horizontal
      showsHorizontalScrollIndicator={false}
      layout={{ flex: 0, height: 34, marginTop: 12 }}
    />
  );
}

type FeedTypes = { row: { title: string; body: string } };

function Feed({ count, label }: { count: number; label: string }) {
  const [dataSource] = useState(() => {
    const source = createListDataSource<FeedTypes>();
    source.replaceData(
      Array.from({ length: count }, (_, i) => ({
        key: String(i),
        type: 'row' as const,
        data: { title: `${label} ${i + 1}`, body: 'A short caption that wraps onto a second line on narrow phones.' },
      })),
    );
    return source;
  });
  const renderers = useMemo(
    () => ({
      row: ({ item }: { item: ListItem<FeedTypes, 'row'> }) => (
        <View layout={{ paddingHorizontal: 20, paddingVertical: 14 }}>
          <Text fontWeight="semibold">{item.data.title}</Text>
          <Text color="#6B7280" layout={{ marginTop: 4 }}>
            {item.data.body}
          </Text>
        </View>
      ),
    }),
    [],
  );
  return <TabList dataSource={dataSource} renderers={renderers} estimatedItemSize={72} />;
}

function PhotoGrid() {
  const colors = ['#FDE68A', '#A7F3D0', '#BFDBFE', '#FBCFE8', '#DDD6FE', '#FECACA'];
  return (
    <TabScrollView contentLayout={{ flexDirection: 'row', flexWrap: 'wrap', padding: 2 }}>
      {Array.from({ length: 60 }, (_, i) => (
        <View key={i} layout={{ width: '33.333%', height: 130, padding: 2 }}>
          <View layout={{ flex: 1 }} style={{ background: colors[i % colors.length] }} />
        </View>
      ))}
    </TabScrollView>
  );
}

function ShortPage({ text, rows }: { text: string; rows: number }) {
  return (
    <TabScrollView contentLayout={{ padding: 20 }}>
      <Text color="#6B7280">{text}</Text>
      {Array.from({ length: rows }, (_, i) => (
        <Text key={i} layout={{ paddingVertical: 16 }}>{`Item ${i + 1}`}</Text>
      ))}
    </TabScrollView>
  );
}

function About() {
  return (
    <TabScrollView contentLayout={{ padding: 20, gap: 12 }}>
      {[
        'Header and lists move in the same native frame.',
        'Swipe between tabs; neighbours stay in sync with the header.',
        'Drag on the header or tab bar to scroll the page, with a fling.',
        'Tap the active tab to scroll back to the top.',
        'Short tabs can still collapse the header.',
      ].map((line) => (
        <Text key={line}>{`• ${line}`}</Text>
      ))}
    </TabScrollView>
  );
}

# NitroUI Collapsible Tabs

A collapsible profile header with a pinned tab bar for Margelo's NitroUI. The native scroll view moves the header and scene together. UIKit and Android update the pinned tab bar directly during scrolling.

## Install

For an app on NitroUI 0.3.0 with React 19.3.0:

```sh
bun add nitro-collapsible-tabs
bun run nitro-ui prepare
```

Rebuild your iOS or Android app after adding the package. NitroUI generates and links the module on preparation.

## Use

```tsx
import { useState } from 'react';
import { Text, View, useSafeAreaInsets } from 'nitro-ui-renderer';
import { CollapsibleTabView } from 'nitro-collapsible-tabs';

const routes = [
  { key: 'posts', title: 'Posts' },
  { key: 'likes', title: 'Likes' },
];

export function App() {
  const [index, setIndex] = useState(0);
  const insets = useSafeAreaInsets();

  return (
    <View layout={{ flex: 1, paddingTop: insets.top, paddingBottom: insets.bottom }}>
      <CollapsibleTabView
        navigationState={{ index, routes }}
        onIndexChange={setIndex}
        headerHeight={144}
        renderHeader={() => (
          <View layout={{ flex: 1, padding: 20, justifyContent: 'center' }}>
            <Text fontSize={26} fontWeight="bold">Maya Shah</Text>
            <Text>Photographer and trail guide</Text>
          </View>
        )}
        renderScene={({ route }) => (
          <View layout={{ padding: 20 }}>
            {Array.from({ length: route.key === 'posts' ? 24 : 2 }, (_, i) => (
              <Text key={i} layout={{ paddingVertical: 16 }}>{`${route.title} ${i + 1}`}</Text>
            ))}
          </View>
        )}
      />
    </View>
  );
}
```

Give the parent a bounded height and apply safe-area insets there. `headerHeight` sets how far the header scrolls away. `tabBarHeight` defaults to 48 points. Use `renderTabBar` to replace the default tap-to-select tabs and `tabBarBackground` to set the pinned bar's background.

The scroll view gives short scenes enough room to collapse the header. Switching tabs keeps the current header position. With the header fully collapsed, each visited tab can restore its deeper scroll position by route key. The active scene mounts on selection, so store any scene state you want to retain above `CollapsibleTabView`.

This first release is designed for tap navigation and ordinary NitroUI views in each scene. Its outer scroll view owns vertical scrolling. Horizontal paging, independently scrolling or recycled lists, and pull-to-refresh are outside this version's API.

## Example and benchmarks

See the [runnable example](example/README.md) for iOS and Android release builds and the profile scroll benchmark.

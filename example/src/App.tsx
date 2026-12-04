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

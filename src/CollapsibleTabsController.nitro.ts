import { Android, iOS, type HybridObject } from 'nitro-core';
import type { View } from 'nitro-ui-renderer/hybrids';

export * from '#nitro/CollapsibleTabsController';

@iOS({ language: 'swift', implementation: { className: 'HybridCollapsibleTabsController' } })
@Android({ language: 'kotlin', implementation: { className: 'HybridCollapsibleTabsController' } })
export declare class CollapsibleTabsController extends HybridObject {
  public constructor();
  attach(content: View, tabBar: View, onViewportHeightChange: (height: number) => void): void;
  detach(): void;
  setHeaderHeight(height: number): void;
  getViewportHeight(): number;
  getScrollOffset(): number;
  scrollTo(offset: number): void;
}

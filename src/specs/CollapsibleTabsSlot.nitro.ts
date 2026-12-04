import { Android, iOS } from 'nitro-core';
import type { View } from 'nitro-ui-renderer/hybrids';

export * from '#nitro/CollapsibleTabsSlot';

export type CollapsibleTabsSlotKind = 'header' | 'tabBar' | 'page';

/**
 * A direct child of `CollapsibleTabsView`. The shell places each slot itself:
 * the header and tab bar in the bands, and pages in the pager in child order.
 * A slot keeps the size NitroUI's layout gives it and reports it to the shell.
 */
@iOS({ language: 'swift', implementation: { className: 'HybridCollapsibleTabsSlot' } })
@Android({ language: 'kotlin', implementation: { className: 'HybridCollapsibleTabsSlot' } })
export declare class CollapsibleTabsSlot extends View {
  public constructor();

  kind: CollapsibleTabsSlotKind;
}

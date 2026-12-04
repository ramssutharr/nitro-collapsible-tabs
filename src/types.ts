export type Route = {
  key: string;
  title: string;
};

/** Per frame while the pager moves: the left page on screen and the 0–1 progress to the next. */
export type PageScrollHandler = (event: { position: number; offset: number }) => void;

/**
 * Per frame while the bands move. `offset / collapsibleHeight` is the 0–1
 * collapse progress; `pull` is the over-drag past the top (iOS).
 */
export type HeaderOffsetHandler = (event: { offset: number; collapsibleHeight: number; pull: number }) => void;

/**
 * Per frame while the active list moves: its offset in points from its
 * content top (0 = header open, `collapsibleHeight` = collapsed, negative
 * during an over-drag), plus once whenever the active page changes.
 */
export type ScrollOffsetHandler = (event: { index: number; offset: number }) => void;

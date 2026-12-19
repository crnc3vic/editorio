# Split View (Editor | Live Preview) — Customer Experience Spec

Status: implemented · 2026-08-23

## The customer's voice

> I write markdown for a living. In every editor I use — Typora aside — I keep source on the
> left and the rendered result on the right. When I type a `#`, I want to see the heading pop
> in on the right *as I type it*, not after I stop typing, not after a spinner. If there is any
> visible lag between my keystroke and the preview updating, the feature feels broken and I go
> back to toggling.
>
> It has to be one keystroke to enter and leave. It has to remember that I like it. And it must
> not choke when I open my 200 MB log-notes file — if the document is huge, I'd rather the
> preview update a heartbeat later than my *typing* stutter. Typing latency is sacred; preview
> freshness is negotiable.

## How it should feel

1. **Typing is never penalized.** Keystroke-to-glyph in the editor stays exactly as fast as
   plain source mode. The preview is a passenger, never a driver. If the machine is busy, the
   preview falls behind gracefully (tens of ms) — the editor never does.
2. **Preview updates feel live.** For normal documents (< a few MB), the rendered pane reflects
   the edit within ~one perceptible beat (< 100 ms after the keystroke). No flash, no full-page
   repaint, no scroll jump in the preview.
3. **Entering split view is instant.** From source or preview mode, activating split feels like
   the toggle does today: < 16 ms to a stable two-pane layout. No relayout flicker.
4. **Scroll sync that doesn't fight you.** Either pane scrolls the other to the matching content
   (approximate, by visible region — not jittery per-pixel coupling). **Revised 2026-08-24
   (D-SV-A):** v1 said "one-directional; the editor is the master, and sync pauses when the user
   scrolls the preview". Adversarial testing measured what that costs — the preview pane moved the
   source 0/7 times, so the panes desynced on the reader's first gesture over the right-hand pane,
   and the next touch of the editor then snapped the preview backwards 16–21 screen heights.
   Bidirectional now, with a bounded convergence rule (`SplitScrollFollower`): monotonic input
   produces monotonic output, one sync never moves the followed pane more than a viewport past what
   the driver asked for, and a pair that is out of step re-converges over the next gesture instead
   of teleporting. Endpoints coincide in both directions.
5. **Huge documents degrade, never break.** The editor pane is never penalized: typing and
   scrolling stay instant at any size. Preview updates are debounced/coalesced (150 ms idle).
   **v1 decision:** split availability equals preview availability — documents above the
   existing 10 MB markdown-preview ceiling cannot enter split, exactly as they cannot enter
   preview mode today. Split never behaves differently from single-pane preview on the same
   document; anything else would be inconsistent and would touch the four-times-regressed
   tier logic for marginal benefit.

## How it should look

- **50/50 vertical split** by default, draggable divider, divider position remembered per app
  (not per document — keep it simple). Thin native divider (NSSplitView look), no chrome.
- Left: the existing source editor, unchanged — gutter, highlighting, minimap all as today.
- Right: the existing preview rendering, unchanged typography.
- The mode is a **third state** alongside Source and Preview: menu item View → Side by Side +
  shortcut **⌘\\** (the shipped binding — never rebind a shortcut users already learned), and
  split state + divider position persist across launches. ⌘U in split view exits to a single
  pane (existing behavior).
- No new toolbars, no per-pane controls, no settings page. One shortcut, one divider. Simple.

## Non-negotiable acceptance numbers

| Metric | Budget |
|---|---|
| Enter/leave split view | < 16 ms (same as ⌘U today) |
| Typing latency in split view | No regression vs. source mode (measured) |
| Keystroke → preview updated (typical doc) | ≤ 100 ms perceived (debounce ~150 ms idle max) |
| Scroll fps in either pane | 60 fps |
| Memory per window in split view | < 100 MB budget still holds for normal docs |
| Large fixture (near but under 10 MB) | Editor instant; preview coalesced; zero typing stutter |
| Above 10 MB preview ceiling | Split unavailable (same as preview mode) — editor unaffected |
| File open in split-as-default | Still < 100 ms to visible window |

## Explicit non-goals (v1)

- Bidirectional scroll sync, per-block caret sync, or click-in-preview-to-jump.
- Horizontal (top/bottom) split orientation.
- Independent zoom per pane.
- Live preview of unsaved *other* documents (split is within one document window).

These keep v1 simple; each can be layered on later without rework.

# Minimap

Status: implemented · 2026-12-23

The minimap looks and behaves like the minimap of Sublime Text. The rules below were measured from the
outside, on Sublime Text build 4200 with Menlo at 13 points: pictures of the window, and the place of the
text after each press, drag and turn of the wheel. No code and no picture of that app is in this repository.

## One idea

The minimap is the text view itself, drawn small. A row of text is two points high in the strip, so the
scale is `2 / line height`, across and down. The width of the strip, the height of the box and the place of
each letter follow from that scale. Nothing depends on what the text engine has laid out, so nothing
changes its size while the text scrolls.

## Size

| What | Rule |
|---|---|
| Row | 2 points high; a wrapped line has as many rows as in the editor |
| Letter | its width in the editor times the scale; the text starts at the left edge |
| Strip | `min(150, floor(pane × 2 / (line height + 2)))`; the pane is the text and the strip, without line numbers |
| Box | as high and as wide as the visible text times the scale; the same on a short text |
| Short text | starts at the top; the strip is empty below it |

## Place

`fraction` is the scroll position from 0 to 1.

- The text moves up by `fraction × (text height − strip height)`, in strip points, rounded down to a whole point
  on every screen.
- The box covers the rows that the editor shows, where the strip has them: from `top × scale − shift`,
  each edge at the nearest pixel of the screen. So it goes from the top of the strip to its bottom, or to the end of a short text.

## Drawing

- Order: the background, the selection and the search hits, the box, the text.
- The background is that of the editor. There is no border.
- The font's own box (ascent and descent, each rounded up) fills the row, whatever the line spacing is.
- A pixel of a letter shows the mean ink of a square block of the real letter: `1.02 × ink ^ 0.575`. The letter
  is drawn at one pixel per point, dark on light, with its baseline at the ascent, rounded up. A block is `box ÷ rows`
  points: 8.5 for a box of 17 on an ordinary screen (2 rows), 4.25 on a Retina screen (4 rows). The blocks fill
  the row, so the lowest one has the underscore at every size of the text.
- A letter has as many columns as blocks fit its width, with the soft edge less one point: 1 or 2 on an ordinary
  screen, up to 3 on a Retina screen. One column takes the mean of the whole width.
- The ink does not depend on the theme.
- A letter between two pixels gives its ink to both, by its place.
- The colours are those of the text; an emoji gets the colour of its text too. Spaces, tabs, the caret, its line and the line numbers do not show.
- The selection fills its rows in the selection colour. A row that is selected with its line end is filled to the edge.
- The box is grey (`50 %`) at a quarter, over every theme.

## Mouse

| Action | What happens |
|---|---|
| The pointer is over the strip | the box fades in (0.05 s) |
| The pointer leaves | the box fades out (0.25 s) |
| Press outside the box | that row comes to the middle of the editor, at once; the rest of the drag does nothing |
| Press in the box | nothing moves |
| Drag of the box | the box stays under the pointer: a pixel moves the text by `(text − window) / (strip − box)` |
| Wheel | scrolls the text, as over the editor |

## The preview

The preview follows the same rules on its own text. Its unit is the row of plain text; a heading or a
picture takes as much of the strip as it takes of the page.

## How it stays right on every file

- `MinimapRowIndex` knows how many rows the whole text has before the editor has laid it out. It breaks lines
  with the font and the width of the editor. A 60 MB file is counted off the main thread.
- `SourceMinimap` and `PreviewMinimap` read the line at the top of the pane and turn it into a row.
- `MinimapCanvas` draws only the rows that the strip shows, for each change.
- The large-file editor sets its own width. AppKit took a point from it at each new height while the text
  scrolled; the text then wrapped anew, and the minimap got a new size in the middle of a scroll.
- TextKit can lay out a text from many screens away for one pass. `StableScrollGeometry` puts the reader's
  text back before the page is drawn, and the minimap does not read the place in between.

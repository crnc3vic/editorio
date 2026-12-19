# MetalTextEngine — Progress & Architecture

## Status: PROOF-OF-CONCEPT COMPLETE

**Date:** 2026-05-19  
**Build:** Compiles successfully (Swift 5.9, macOS 14+)  
**Tests:** 61/61 passing (0 failures)  
**Performance:** 10,000-line layout in ~96ms, viewport query in ~16μs

---

## What This Is

A GPU-accelerated text rendering engine that bypasses Apple's NSTextView/NSLayoutManager entirely. Inspired by [Zed's GPUI architecture](https://zed.dev/blog/videogame), it uses:

- **CoreText** for text shaping (glyph selection, positioning, font fallback)
- **CoreGraphics** for glyph rasterization (alpha-only bitmaps, native AA quality)
- **Metal** for compositing (instanced draw calls, glyph atlas texture)

The engine renders text the way a game engine renders sprites: rasterize glyphs once onto a texture atlas, then stamp them onto screen with a single instanced GPU draw call per frame.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                        MetalTextView                             │
│                   (NSView + CAMetalLayer)                        │
│                  CVDisplayLink render loop                       │
└───────────────────────────┬─────────────────────────────────────┘
                            │ visible lines
┌───────────────────────────┼─────────────────────────────────────┐
│                      TextRenderer                                │
│           Orchestrates per-frame rendering                       │
│    Builds GlyphInstance[] → single instanced draw call          │
└────┬──────────────────────┼───────────────────────────┬─────────┘
     │                      │                           │
┌────▼────┐         ┌───────▼───────┐          ┌───────▼───────┐
│LineLayout│         │  TextShaper   │          │  GlyphAtlas   │
│O(visible)│         │CoreText cache │          │Metal texture  │
│viewport  │         │CTLine→glyphs │          │shelf-packing  │
│culling   │         └───────┬───────┘          └───────┬───────┘
└──────────┘                 │                          │
                     ┌───────▼───────┐          ┌───────▼───────┐
                     │   CoreText    │          │GlyphRasterizer│
                     │  (shaping)    │          │CoreGraphics   │
                     └───────────────┘          │alpha bitmaps  │
                                                └───────────────┘
```

---

## Components Built

### 1. GlyphRasterizer (`GlyphRasterizer.swift`)
- Uses CoreText + CoreGraphics to rasterize individual glyphs
- Produces alpha-only bitmaps (allows GPU-side coloring)
- Supports 4×4 = 16 sub-pixel variants for crisp positioning
- Handles font metrics (bearing offsets for precise placement)

### 2. GlyphAtlas (`GlyphAtlas.swift`)
- Single Metal texture (r8Unorm, 2048×2048 default)
- Shelf-based bin-packing algorithm
- O(1) lookup via dictionary cache (GlyphKey → GlyphRegion)
- Automatic upload to GPU texture on insert
- Full/space detection, clear/reset capability

### 3. TextShaper (`TextShaper.swift`)
- CoreText CTLine-based shaping (handles ligatures, kerning, complex scripts)
- Automatic font fallback (CJK, emoji get correct fallback fonts)
- LRU cache (4096 entries) — amortizes shaping cost across frames
- Extracts: glyphs, positions, advances, typographic metrics (ascent/descent/leading)

### 4. LineLayout (`LineLayout.swift`)
- Splits document into lines, computes Y positions
- **Viewport-aware**: binary search for first visible line → returns only O(visible) lines
- Consistent with code editors: line splitting by `\n`
- Configurable line spacing, font
- Performance: 16μs to query 50 visible lines from a 10,000-line document

### 5. Metal Shaders (`Shaders/TextShaders.metal`)
- **Glyph shader**: vertex + fragment for instanced glyph rendering
  - Transforms unit quad per glyph instance
  - Samples alpha from atlas, multiplies by color
  - Alpha blending for antialiased edges
- **Rectangle shader**: SDF-based rounded rectangles
  - For selections, cursor, highlights
  - Antialiased edges via smoothstep

### 6. TextRenderer (`TextRenderer.swift`)
- Orchestrates the full pipeline per frame
- Builds `GlyphInstance[]` buffer from visible lines
- Handles atlas miss: rasterizes + inserts on demand
- Supports colored spans for syntax highlighting
- Single instanced draw call for all visible glyphs

### 7. MetalTextView (`MetalTextView.swift`)
- NSView hosting a CAMetalLayer
- CVDisplayLink for vsync'd rendering (60/120fps)
- Dirty-flag rendering (only re-renders when content/scroll changes)
- Public API: `setText(_:)`, `scrollOffset`, `coloredSpans`

---

## Test Results

```
Test Suite 'All tests' passed at 2026-05-19 21:15:10.201.
Executed 61 tests, with 0 failures (0 unexpected) in 1.734 seconds

  GlyphAtlasTests:      10 tests — atlas creation, packing, UV coords, eviction
  GlyphRasterizerTests:  11 tests — rasterization, sub-pixel bins, unicode, metrics
  LineLayoutTests:       16 tests — layout, viewport culling, performance
  TextRendererTests:      9 tests — initialization, memory layout, integration
  TextShaperTests:       15 tests — shaping, caching, metrics, font fallback
```

### Performance Benchmarks (from tests)
- **Layout 10,000 lines**: ~96ms (one-time operation)
- **Viewport query (50 lines from 10k)**: ~16μs (per frame — well under 8.33ms budget)
- **Glyph rasterization**: <1ms per glyph (amortized, cached in atlas)

---

## What's Missing (Production Editor Requirements)

| Feature | Difficulty | Notes |
|---------|-----------|-------|
| Text selection (highlight rects) | Easy | Rect shader exists, need hit-testing |
| Cursor rendering + blinking | Easy | Rect shader, timer |
| Click → character position | Medium | Inverse of glyph positioning |
| Drag selection | Medium | Mouse event → char range |
| Word/line wrapping | Medium | CTTypesetter or manual |
| IME support (CJK input) | **Very Hard** | Requires NSTextInputClient protocol |
| Accessibility (VoiceOver) | **Very Hard** | Manual NSAccessibility impl |
| Undo/redo integration | Medium | Connect to existing PieceTree |
| Scroll momentum / smooth scroll | Done-ish | Integrate with existing ScrollKernel |
| Multi-cursor editing | Hard | Multiple selection rects + insertion points |

---

## How To Build

```bash
cd MetalTextEngine
swift build      # Compiles library
swift test       # Runs 61 unit tests
```

**Note:** Metal shaders are copied as resources but require Xcode's Metal compiler for actual GPU rendering. When integrated into the Xcode project, add this package as a local dependency and the Metal shader compilation will be handled automatically.

---

## Integration Path (When Ready)

1. Add `MetalTextEngine` as a local SPM dependency in Editorio.xcodeproj
2. In `SourceViewController`, overlay a `MetalTextView` on top of (or instead of) the NSTextView
3. Feed lines from `PieceTreeTextStorage` into `LineLayout`
4. Feed syntax tokens from `SyntaxTokenizer` into `coloredSpans`
5. Use existing `ScrollKernel` to drive `scrollOffset`
6. Keep a hidden NSTextView for IME/accessibility (hybrid approach)

---

## Key Design Decisions

1. **Alpha-only glyph atlas** — Same glyph serves any color. Syntax highlighting doesn't multiply atlas size.
2. **CoreText for shaping** — Native macOS text appearance, automatic font fallback, no HarfBuzz dependency.
3. **Shelf bin-packing** — Simple, fast, good enough for monospace code text.
4. **Viewport-first rendering** — O(visible) per frame, regardless of document size.
5. **Single instanced draw call** — GPU renders all visible glyphs in one batch.
6. **CVDisplayLink** — Frames sync to display refresh, no over-rendering.

---

## File Listing

```
MetalTextEngine/
├── Package.swift
├── README.md                             ← This file
├── Sources/MetalTextEngine/
│   ├── GlyphRasterizer.swift             (CPU glyph rendering)
│   ├── GlyphAtlas.swift                  (Metal texture atlas)
│   ├── TextShaper.swift                  (CoreText shaping + cache)
│   ├── LineLayout.swift                  (Line-level layout engine)
│   ├── TextRenderer.swift                (Render orchestration)
│   ├── MetalTextView.swift               (NSView integration)
│   └── Shaders/
│       └── TextShaders.metal             (GPU vertex + fragment shaders)
└── Tests/MetalTextEngineTests/
    ├── GlyphRasterizerTests.swift        (11 tests)
    ├── GlyphAtlasTests.swift             (10 tests)
    ├── TextShaperTests.swift             (15 tests)
    ├── LineLayoutTests.swift             (16 tests)
    └── TextRendererTests.swift           (9 tests)
```

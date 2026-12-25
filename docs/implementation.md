# Implementation status

## Build foundation

The native products are developed as Swift packages and generated Xcode application targets in `apps/native-macos`, targeting macOS 14. Open `apps/native-macos/Package.swift` for package development, or generate `ImageKid.xcodeproj` from `project.yml` for signed application builds. Root helpers are available as `npm run native:build`, `npm run native:test`, and `npm run native:run`.

The package form keeps shared engines directly testable. The generated project supplies application targets, bundle metadata, sandbox entitlements, archive configuration, and release schemes. ImageKid Upscale, ImageKid Cutout, and ImageKid Slicer have signed Mac App Store archives and editable App Store Connect versions; the flagship products retain their separate release boundaries.

## Implemented

- SwiftUI application lifecycle and native command menus.
- SwiftUI empty drop state with app-controlled light/dark appearance, native drop target, Open action, and asset slots for character and plant artwork.
- macOS Settings scene with System integration preferences, Appearance, canvas background (Light/Dark/Transparent checkerboard/Custom colour plus an opacity wash — the shared `ImageKidKit.CanvasBackground` model and controls, identical to Fekthor's), background-removal engine/model install state, upscale engine/runtime install state, and secure OpenAI API key storage.
- Open panel, drag and drop, URL paste, and image paste.
- Images opened from Finder ("Open With", double-click) or dropped on the Dock icon open in the workspace: the bundle declares `public.image` as an Editor document type at Alternate rank, so Preview stays the system default while ImageKid becomes a first-class handler.
- Image loading with `NSImage`.
- Video loading and playback with AVFoundation and AVKit.
- Image fit, mouse pan, two-finger trackpad pan, pinch zoom, and view reset.
- Correct top-to-bottom press-and-drag image colour sampling with a large live swatch.
- Persistent colour panel with multi-selection, removal, colour adjustment, expanded HEX/RGB/RGBA/HSL/SwiftUI values, copy formats, and file export.
- Crop overlay with corner and edge handles, rule-of-thirds guides, ratio choices, editable pixel dimensions, reset, cancel, Escape cancellation, and apply.
- Applied crop immediately reframes the working canvas and remains the basis for viewing, picking, annotations, and further crops.
- Resize tool with draggable output frame, exact size fields, percentage presets, aspect lock, and explicit apply/cancel.
- Editable rectangles, ellipses, lines, arrows, and freehand annotations.
- Reliable freehand input from mouse-down through mouse-up, including short and fast strokes.
- Drawing settings for mode, stroke colour, fill, thickness, and opacity.
- Text annotations that remain editable, movable, resizable, deletable via Delete/Backspace, and configurable with font, weight, line height, alignment, and colour.
- Contextual text settings for content, font family, size, weight, alignment, and colour.
- On-device background removal: Apple Vision's foreground mask refined onto the photo's own edges by `ImageKidInference`'s `EdgeAwareMaskRefiner` (the same engine Cutout and the `cutout` CLI use), or the optional BiRefNet Core ML model. The base image restores; on a layer the cutout becomes an editable mask; several selected files can be processed in one go.
- A one-time Best Quality offer: the first background removal or enlargement run without the optional on-device model asks whether to use it. Accepting switches that feature's engine over, starts the download and opens Settings on its progress; declining is remembered per feature and never asked again. Either answer still performs the action immediately with the installed engine, and a selected-but-missing Best Quality model falls back to the built-in engine instead of failing.
- Draggable vertical contextual panels with a dark translucent surface and large corner radius.
- Image export sheet with PNG, JPEG, HEIC, TIFF, BMP, and GIF, quality, a background colour for formats without alpha, and Finder reveal; several selected files export to a folder in one go.
- Exports, copies, and flattens render at exactly the document's pixel size on any display, from source media and edit state. The canvas draws strokes, dashes, corner radii, arrow heads, and text at the size they export — text through one AppKit renderer shared with the exporter.
- Optional Best Quality upscaling (Real-ESRGAN) and Enhance (Real-ESRGAN or AuraSR) as Core ML models downloaded on request from Settings or a Best Quality offer, verified against pinned SHA-256 checksums before they install (D-018), and run on device.
- Prompted image editing (Magic) for the whole rendered image or the selected region, which is pasted back in place, through a provider-neutral app service. OpenAI is the first provider and uses the user-supplied API key from Keychain. The result replaces the current workspace image and is marked unsaved.
- Several documents per window in the Files panel; New document (up to 16384² px, transparent, white, or black background); `.imagekid` Save, Save As, Save All, and Open.
- Image layers with frame, rotation, flip, opacity, blend mode (the 16 annotation modes), and a non-destructive mask (soft brush, magic wand, invert, enable/disable); groups toggle visibility; the base image can be unlocked into a normal layer. Layers and annotations share one stack, reordered in the Layers panel or with Edit ▸ Bring to Front/Forward, Send Backward/to Back, and Duplicate.
- Arranging: smart guides snap a moving or resizing item's edges and centre to the canvas and to other items within 8 pt on screen (Control places freely; grid snapping wins when on); image-layer corners resize proportionally (Shift frees them), shape corners freely (Shift keeps proportions); arrow keys nudge 1 px, Shift+arrow 10 px.
- A named History panel with undo and redo: every inspector change is a step, a continuous change (slider, colour well, typing, nudging) is one step, a click that changes nothing is none, and undoing back to the saved state reads as saved again.
- Inline text editing on the canvas (double-click), palette extraction, Canvas Size, and Rotate/Flip.
- Managed Quick Action workflows for future Finder Services or Quick Actions. Settings includes a dedicated Actions tab where default and custom actions are shown, default actions can be enabled/disabled but not deleted, and custom actions can be created, renamed, deleted, reset, and composed from ordered steps such as Remove Background, Upscale 2x/4x, and fitting onto a transparent canvas size. `--quick-action <action-id> <images…>` opens a minimal progress window and writes sibling output files without overwriting the source. The default-on `showInFinderContextMenus` setting is in place for the later OS registration layer.
- Initial macOS companion targets exist for `ImageKid Upscale` and `ImageKid Cutout`. They share a focused batch queue, support drag/drop and Open panel input, process images one at a time on device through `ImageKidInference`, and write generated files to a sibling output folder or chosen destination. The upscaler supports Standard Core Image and Best Quality Core ML when a compatible local Real-ESRGAN package has been imported. Cutout supports automatic engine selection, Apple Vision, flat-backdrop removal, and Best Quality Core ML when a compatible local BiRefNet package has been imported, along with per-item preview/edit/retry/reveal actions and a remembered watched-folder workflow. The companion apps never download models or request network access. Imported packages are copied to the shared App Group model library when signed with `group.com.hakobs.imagekid`, with a development fallback to Application Support. A separate `cutout` SwiftPM command-line tool supports scripted batches and watched folders.
- An `ImageKid Slicer` macOS target implements the first release of the slicing companion: one source image, slice rectangles drawn and edited on the canvas, cutting guides that Auto Slice cuts along, an optional grid, built-in and user-saved templates, edge snapping to guides/grid/other slices/centre lines, per-slice locking, and an opt-in slices list for renaming. Save asks for a folder and writes one source-resolution file per slice, temporary-file-first, never overwriting an existing file and never touching the source. It is sandboxed with no network entitlement and no App Group, and shares only `ImageKidCore`'s geometry helpers. Its unit tests run under `swift test`; an XCUITest suite drives the app on the `ImageKidSlicer` scheme. A signed Mac App Store build is attached in App Store Connect; final production icon artwork, screenshots, and the human release pass remain. See [ImageKid Slicer](slicer.md).
- Geometry, crop-coordinate, freehand-input, and colour-coordinate mapping unit tests.
- macOS CI build and test workflow.

## Fekthor (vector editor)

Fekthor is the monorepo's second flagship: a workspace-first native macOS
vector editor (`com.hakobs.fekthor`, `apps/native-macos/Sources/FekthorTrace`)
with its engine in `packages/FekthorKit` (SwiftPM, deterministic, 393 unit
tests, its own `fekthor` CLI target and fixture-based eval harness). A
folder-backed workspace presents icons in a searchable gallery; documents
carry named styles, design tokens, and swatches, including file-local ones;
and export runs through named non-destructive profiles with container and
partial support. Editing covers pen, shape, transform, and corner tools,
gradients, and node editing (anchors, Bezier handles, undo). Raster tracing is
a built-in feature rather than a separate app: Auto/Shapes/Strokes/Gradient
modes with mode-aware quality scoring, Split/Overlay/Wipe comparison,
Auto-tune settings search, opt-in variable-width stroke envelopes, and
optional on-device Real-ESRGAN enhancement (explicit-action model download,
same source as the companions). Rasters pasted or dropped onto an editor
canvas stay rasters: they become `<image>` nodes with their pixels embedded
as base64 PNG (documents stay one self-contained SVG), select, move, scale
and rotate like any node, and right-click ▸ Vectorize traces one in place —
Save swaps the traced geometry in at the image's exact frame as a single
undo step. The floating panel system lives in
`packages/ImageKidKit` (54 unit tests) and is shared across the family.
Fekthor depends on FekthorKit, ImageKidKit, and ImageKidInference; like all
apps here it never imports from another app. Thor remains the app's
mascot/branding.

## Inka (drawing & illustration)

Inka is the family's third flagship: a macOS + iPad drawing/illustration app
built around a serious brush engine (`com.hakobs.inka`; `apps/native-macos/
Sources/Inka` and `apps/native-ios/Sources/InkaiOS`). The brush engine is a
**shared family package**, not locked in Inka: `BrushKit` holds the app-neutral,
CoreGraphics-testable core — `Brush` presets (+`.inkbrush` codec), captured
`StrokeInput` with smoothing, deterministic stamp-based `BrushEngine` dab
generation, `BrushStroke`, a reference renderer and a `brush` CLI (19 unit
tests) — and `BrushRender` is the shared Metal compositor that stamps those dabs
into a texture (3 unit tests, runtime-compiled shader). `InkaKit` (7 unit tests,
`inka` CLI) is Inka-specific: the vector+raster hybrid `InkaDocument` (a layer is
editable brush strokes, flat raster, or an imported image), the `.inka` workfile
codec, and non-destructive flatten (stroke layers re-rasterize on demand, so
changing a brush or colour re-renders cleanly). Both app shells (P1 walking
skeleton) boot to the shared `HomeScreen`, open a Metal canvas, paint a
pressure-varying stroke (NSEvent tablet pressure on Mac; Apple Pencil force/tilt
on iPad), and export a PNG. The engine (P2 done) carries real depth: response
curves on pressure/velocity, tilt→size/angle, hue jitter, procedural paper
**grain** applied per-pixel identically in the CPU reference renderer and the
Metal shader, square tips, and a 1€ live-smoothing filter — five built-in
brushes (Ink Pen, Pencil, Charcoal, Airbrush, Marker) show the range, and Inka's
macOS **brush editor** exposes every parameter with a live preview and
`.inkbrush` save/load. Inka depends on BrushKit, BrushRender, InkaKit,
ImageKidKit and ImageKidCore; like every app here it never imports another app.
Inka is a feature-complete drawing app on **both macOS and iPad** — hybrid
vector-stroke layers (rebuilt from the document each change), a layers panel,
undo/redo, `.inka` save/open, a free canvas transform (pan/zoom/**rotate**/**flip**
/fit), an **eraser**, colour tools (palette, recents, eyedropper), a **move tool
with move/scale/rotate**, **image import** as a layer, and **flattened + per-layer
export** — all on the shared ImageKidKit floating panel dock; the iPad adds
Procreate-style touch gestures. Launch polish still pending: wet/smudge brushes,
per-layer blend modes/masks, PSD, and the website/brand/store. See `docs/inka/` —
[README](inka/README.md), [BRUSH-ENGINE](inka/BRUSH-ENGINE.md),
[ARCHITECTURE](inka/ARCHITECTURE.md), [PLAN](inka/PLAN.md).

## Incomplete or provisional

- The live colour picker currently presents a colour swatch rather than a pixel-grid magnifier.
- Blur and pixelation annotations, numbered markers, and rotation of shapes and text remain.
- Autosave, crash recovery, and a warning when quitting with unsaved documents remain (IMAGEKID-031); closing a single document already asks.
- Layers can't extend past the canvas edge, and there are no adjustment layers or layer effects yet.
- Wide-gamut (Display P3) documents preview blend modes in the display's colour space — exact on a P3 display, approximate on an sRGB one; sRGB documents match the export on any display (IMAGEKID-032).
- Whole-image operations (Rotate, Canvas Size, Enhance, Best Quality resize, Magic) produce a new flattened document state and start a fresh history.
- Video currently provides viewing and playback only. Video colour picking, crop, resize, annotations, and export remain a separate major technical slice.
- Prompted edits apply to the whole image or a rectangular selection. Region masks, outpainting canvas expansion, provider selection UI, and alternative providers remain.
- Metadata preservation and advanced colour-profile controls remain. Current exports intentionally render a fresh file without source metadata.
- Sculptor runs end to end locally — import, rate, generate, inspect, export GLB — across `tools/sculptor-engine` (worker), `packages/ImageKidSculptorKit` (protocol, worker bridge, session, model download) and `apps/native-macos/Sources/ImageKidSculptor` (app). It installs its own model, falling back from the R2 mirror to upstream Hugging Face, and finds its own worker by walking up to a checkout, so a development build needs no configuration. TripoSR replaced SPAR3D as the V1 engine because SPAR3D's weights are gated; `engines/spar3d.py` exists but has never been executed. Verified on 19 assets spanning every Tiko Media category: animals and people reconstruct best, flags cannot work at all. The Sculptor target is sandboxed with its Python runtime bundled by `scripts/bundle_runtime.sh` (918 MB) and has its app icon; signing (`scripts/sign-sculptor.sh`), notarisation, and release remain. Replacing the protocol's stage weights with measured timings also remains. See `docs/sculptor.md` "Phase 0 findings".
- The Swift package does not yet define production signing, sandboxing, or distribution settings.
- Finder context menu registration remains unimplemented until the native target has signed app bundle metadata and either Finder Services or a Finder Sync/Action extension.

## Deferred

Video processing remains deferred. Best Quality upscaling, enhancement, and background removal are opt-in Core ML model downloads that run on device. Prompted image edits are opt-in provider calls rather than local processing.

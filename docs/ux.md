# User experience

## Design direction

ImageKid should feel like Quick Look or Preview with temporarily revealed tools. The media is dominant; controls are contextual and disappear when not needed.

Visual priority:

1. image or video;
2. current interaction;
3. temporary controls;
4. window chrome.

ImageKid is a layered editor (D-017), so it has panels — Files, Layers, History, and Swatches — but they dock at the edges, stack, and minimise to the rail; none is permanent chrome. Avoid large card layouts, decorative gradients, web-style dashboards, and full video timelines.

## Window model

- One window holds the open documents, listed in the Files panel; the selected one fills the canvas.
- The title shows the filename.
- Dropped or pasted files open as new documents; dragging a row from the Files panel onto the canvas places that image as a layer.
- The window remembers useful size and placement.
- Images and paused video frames share the same zoomable canvas.
- Video adds a compact playback strip, not a multitrack editor.

## Empty state

The empty window contains a quiet drop target, “Drop an image or video,” an Open action, and optional text for paste or Command-O. The entire content area accepts drops.

## Viewer

On open, media is centred and fitted. Pointer movement reveals actions. Pinch zooms, two-finger scrolling or dragging empty canvas pans, Command-0 shows actual size, and Shift-Command-0 fits. Double-clicking text edits it in place.

Transparent images use a user-selectable checkerboard, light, or dark viewing background.

## Video viewer

The playback strip contains play/pause, current time, duration, a compact scrubber, frame stepping while paused, volume, and mute.

Activating colour picker, crop, or annotation pauses playback. The scrubber remains a single clip strip and must not imply multitrack editing.

## Floating action bar

Order:

1. View
2. Select
3. Pick Colour
4. Crop
5. Resize
6. Draw
7. Text
8. Remove / Restore Background
9. Magic
10. More

The bar floats above the lower centre of the canvas using native material with an opaque accessibility fallback. It appears on pointer movement or keyboard focus, stays visible while a tool is active, and fades during idle viewing.

The bar changes context instead of growing. Crop mode replaces it with crop controls. Annotation mode replaces it with annotation tools. Resize opens a compact sheet.

## Menus

File contains New, Open, Close Image, Save, Save As, and Save All. Edit contains Undo, Redo, Cut, Copy, Paste, Select All, Delete, Duplicate, and the arrange commands (Bring to Front, Bring Forward, Send Backward, Send to Back), which act on the selected layer or annotation. Image contains Image Size, Canvas Size, Invert Mask, Rotate 90°, Flip, Rotate, Enhance Image, and AI Edit (Magic). View shows and hides the Files, Layers, History, and Swatches panels and the grid, and holds zoom, Actual Size, and Fit to Window. Tools selects View, Select, Pick Colour, Crop, Draw, and Text.

## Colour picker

1. Choose Pick Colour or press P.
2. Video pauses on the current frame.
3. The pointer becomes a nearest-neighbour loupe with a centre marker, swatch, and current value.
4. Click stores the colour.
5. Stored colours appear in a compact strip attached to the floating bar.
6. Clicking a swatch copies the preferred representation.
7. A context menu offers formats, rename, duplicate, and remove.
8. Extract Palette offers 5, 8, or 12 colours.
9. Escape exits while retaining the session palette.

## Crop

- Enter with C, menu, or floating action.
- Excluded media is dimmed.
- Handles resize and move the crop region.
- Controls show Free, Original, 1:1, 4:3, 3:2, 16:9, dimensions, Reset, Cancel, and Apply.
- Return applies; Escape cancels.
- For video, the crop applies to the complete clip.

## Resize sheet

The sheet contains width, height, pixels or percentage, Exact/Fit/Fill, aspect lock, Prevent Upscaling, high-quality interpolation, and resulting dimensions.

The current scaffold exposes exact dimensions and 50%, 100%, and 200% presets. The complete control set belongs to the crop and resize milestone.

## Annotation mode

The contextual bar contains Select, Arrow, Rectangle, Ellipse, Draw, Text, Marker, Blur, Line, Pixelate, and Done. Selection shows restrained handles and a contextual property popover rather than a permanent inspector.

For video, every annotation defaults to the complete clip. A compact timing control supports Entire Clip, From Current Time, Until Current Time, and Custom Start and End. There are no keyframes, tracks, or animated positions.

## Export

Image controls adapt to PNG, JPEG, HEIC, or TIFF and show dimensions, alpha behaviour, quality, metadata, and colour profile.

Video controls show container, codec, quality, dimensions, frame-rate behaviour, audio handling, and estimated size. Long jobs show current stage, progress, processed frames when known, elapsed time, and Cancel.

## Visual style

- Native typography and controls.
- Neutral backgrounds.
- Minimal borders.
- No decorative gradients.
- Rounded floating controls at macOS utility scale.
- SF Symbols where appropriate.
- Strong focus and selected-tool states.
- Brief functional animation respecting Reduce Motion.
- Opaque controls when accessibility settings require them.

## Keyboard defaults

- Command-N / Command-O / Command-W: New / Open / Close Image
- Command-S / Shift-Command-S / Option-Command-S: Save / Save As / Save All (`.imagekid`)
- Command-Z / Shift-Command-Z: Undo / Redo (a continuous change is one step)
- Command-C / Command-X / Command-V / Command-A: Copy / Cut / Paste / Select All
- Delete: delete the selected layer or annotation
- Command-D: Duplicate
- Command-] / Command-[: Bring Forward / Send Backward; add Shift for Front / Back
- Option-Command-V / S / P / C / D / T: View, Select, Pick Colour, Crop, Draw, Text tools
- Option-Command-R: Image Size; Option-Command-C: Canvas Size; Option-Command-B: Rotate
- Command-R / Shift-Command-R: Rotate 90° clockwise / counterclockwise
- Command-I: Invert Mask
- Command-Plus / Command-Minus: Zoom; Command-0: Actual Size; Shift-Command-0: Fit to Window
- Shift-Command-F / L / Y / W: show or hide Files, Layers, History, Swatches
- Command-' / Shift-Command-': Grid / Snap to Grid
- Arrow keys: nudge the selection 1 px; Shift-arrow: 10 px
- While dragging: Control ignores smart guides; Shift switches a corner resize between proportional and free; Shift snaps rotation to 15°; Option-drag duplicates
- Return: confirm the current tool or deselect; Escape: cancel or leave the current tool
- While editing a mask: X swaps reveal/hide, [ and ] change the brush size

Known clashes (IMAGEKID-033): Option-Command-C is assigned to both Canvas Size and the Crop tool, and Option-Command-S to both Save All and the Select tool, so only one of each pair can fire.

Tool shortcuts use Option-Command so they never fire while typing (IMAGEKID-004); arrow-key nudging also leaves text fields and lists alone.

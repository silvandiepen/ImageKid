# Product definition

## Summary

ImageKid is a native layered image editor for macOS (with an iPhone and iPad version) for the everyday image work people bring to a Mac: inspecting, cropping, resizing, marking up, cutting out, enlarging, and combining images in layers. It also plays basic video.

The media is the interface. A file is dropped, pasted, or opened and immediately fills the canvas. The Files, Layers, and History panels dock at the edges and minimise to a rail; tools and their settings appear only when relevant. The same actions remain available from the macOS menu bar. See D-017.

## Problem

Simple media work is spread across oversized tools. Picking a colour, scaling an asset, marking a screenshot, or preparing a short recording should not require a full photo editor, nonlinear video timeline, account, upload, or subscription.

ImageKid combines those tasks — and the layered compositing they grow into — in one fast, local editor without becoming a heavyweight creative suite.

## Product promise

> Drop local media into a native window, inspect it immediately, make the small change you need, and export it without uploading anything.

## Audience

- Designers inspecting assets and colours.
- Developers preparing UI images and recordings.
- Product and QA teams annotating screenshots and short videos.
- Support teams marking problems in visual material.
- Writers preparing media for documentation.
- Mac users who need a simpler Preview-like tool.
- People combining photos, cutouts, and text into one image.

## Product principles

### Media-first

The canvas stays the largest thing in the window. Panels are dockable, stackable, and minimisable to the rail; no inspector or timeline is permanent chrome.

### Immediate

Opening media does not create a project or show an import workflow. The first result is the media itself.

### Progressive

Tools appear only when relevant. Resize uses a compact sheet. Annotation properties use contextual controls. Video timing uses a small scrubber rather than a timeline editor.

### Local-first

Core viewing and editing works without a connection. There is no account, activation, remote telemetry, advertising, or implicit cloud fallback. Two features use the network, only when the user starts them: downloading the optional Best Quality Core ML models (verified against pinned checksums, D-018) and Magic, a prompted edit that uses the user's own OpenAI API key.

### Native

Menus, keyboard shortcuts, drag and drop, pasteboard handling, trackpad gestures, file panels, colour management, hardware video encoding, accessibility, and window behaviour follow macOS conventions.

### Reversible

Crop, resize, layers, masks, and annotations stay non-destructive, and every edit is a named step in the History. The source file is never overwritten implicitly.

### Focused

One window holds the open documents; each document is one canvas. ImageKid does not become a photo catalogue, a nonlinear video editor, or a cloud service.

## Image use cases

- View, zoom, and pan an image.
- Inspect dimensions, format, alpha, metadata, and colour profile.
- Pick exact pixels with a magnified loupe.
- Collect colours and extract dominant palettes.
- Crop or resize.
- Annotate with text, arrows, shapes, markers, drawing, blur, and pixelation.
- Combine images as layers with masks, groups, blend modes, and opacity, arranged with smart guides, snapping, and arrow-key nudging.
- Remove a background or enlarge an image on device.
- Copy or export the flattened result at exactly the document's pixel size.

## Video use cases

- Play, pause, scrub, mute, and step through frames.
- Zoom and pan a paused frame.
- Pick colours from the current frame.
- Apply one crop or output size to the complete clip.
- Add static annotations over the complete clip or restrict them to a start and end time.
- Export a new self-contained video while preserving timing and audio.

## First release scope

### Shared

- Several documents per window, listed in the Files panel.
- Drag, paste, Open, Open With, and recent files.
- Fit, actual size, zoom, pan, and information display.
- Crop, resize, annotations, layers, a named undo history, copy, and export.
- Layered `.imagekid` documents.
- Fully local processing.
- Accessibility and keyboard support.

### Images

- PNG, JPEG, HEIC/HEIF, TIFF, GIF first frame, and safely supported Image I/O formats.
- Exact colour sampling and dominant palette extraction.
- High-quality standard resize and optional local Best Quality upscaling for enlarged exports.
- On-device image background removal.
- Full annotation toolset.

### Video

- Common unprotected MOV and MP4 input supported by AVFoundation.
- Playback and frame inspection.
- Crop, resize, colour sampling, and static time-ranged annotations.
- H.264 and HEVC export with audio retained where compatible.

## Explicit non-goals for the first release

- Cloud AI upscaling or bundled heavyweight machine-learning runtimes in the default app download.
- Multiple tracks, clips, transitions, titles, or timeline editing.
- Motion tracking or keyframed annotation movement.
- Trimming, splitting, speed changes, or audio editing.
- RAW photo development.
- Animated GIF editing.
- Built-in AI generation (Magic uses the user's own provider key), OCR, or object recognition.
- Batch pipelines beyond multi-file export and background removal.
- Accounts, collaboration, comments, or sync.

## Success criteria

- A first-time user can drop a file and use primary actions without onboarding.
- Normal viewing remains visually quiet.
- Pixel colour results remain stable at every zoom level.
- Exported geometry and colours match the preview.
- Video export preserves frame timing, duration, orientation, and audio synchronisation.
- Every core workflow works with networking disabled.
- Every core workflow is usable with keyboard and VoiceOver.

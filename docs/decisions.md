# Decisions

## D-001 — Native macOS application

ImageKid is implemented in Swift using SwiftUI and Apple media frameworks. Native file handling, menus, keyboard commands, colour management, video playback, accessibility, and distribution behaviour are core product requirements.

## D-002 — Media-first window (superseded by D-017)

The image or video occupies the window. There is no permanent sidebar, inspector, layer panel, or multitrack timeline. A floating action bar and native menus expose tools progressively.

## D-003 — One media item per window (superseded by D-017)

A window owns one image or one video session. Multiple files open in multiple windows rather than becoming tabs, a browser, or a project library.

## D-004 — Non-destructive session state

The source remains immutable. Crop, output size, annotations, timing, and other edits are stored as intent and applied during preview or export. The app never overwrites the source implicitly.

## D-005 — Normalised media coordinates

Crop and annotation geometry are stored relative to orientation-correct media, not window pixels. A shared coordinate mapper is used by interaction, preview, sampling, and export.

## D-006 — Offline without exceptions

Core behaviour must work with networking disabled. The app has no account, activation, analytics, paid SDK, or implicit cloud processing. Prompted image edits are the explicit exception: they use a user-supplied provider credential and only run after the user starts that action.

## D-007 — Apple frameworks first

Use AppKit, SwiftUI, Core Graphics, Core Image, Image I/O, AVFoundation, AVKit, VideoToolbox, and Uniform Type Identifiers before introducing third-party dependencies. A dependency requires a concrete capability or maintenance advantage.

## D-008 — Swift package for the foundation

The initial repository is a Swift Package Manager executable. This provides a small buildable source tree, Xcode support, command-line build and test, and straightforward CI.

A signed application target is added during release packaging, when bundle identifiers, entitlements, assets, archives, and notarisation become necessary.

## D-009 — Standard scaling always available (superseded in part by D-013)

The active product uses deterministic high-quality standard interpolation as the always-available default. This decision originally also deferred AI upscaling and removed it from the code and dependency graph; that part is superseded by D-013, which records the shipped Best Quality add-ons.

## D-010 — Images before processed video

Image editing establishes coordinate mapping, non-destructive state, annotation rendering, colour handling, and export first. Video reuses those domain concepts through a bounded AVFoundation frame pipeline afterward.

## D-011 — No full video timeline

Video has playback, a scrubber, and optional annotation start/end ranges. Multiple clips, tracks, transitions, keyframes, and audio editing are not introduced.

## D-012 — Buildability is distinct from distribution readiness

The repository must build and test now. App Sandbox entitlements, signing, notarisation, App Store metadata, and a production `.app` archive are separate release tasks and must not be implied by a successful SwiftPM build.

## D-013 — Optional Best Quality add-ons as downloaded local runtimes (mechanism superseded by D-018)

ImageKid ships two opt-in Best Quality add-ons alongside the built-in engines: AI upscaling via a downloaded Real-ESRGAN `ncnn-vulkan` runtime, and AI background removal via a downloaded ONNX model plus a locally built `rembg` Python runtime. Both download on demand from Settings, store to Application Support, and run on-device as subprocesses. They remain fully offline at inference time and use no accounts, cloud processing, or paid APIs.

This supersedes the D-009 position that AI upscaling was removed from the code and dependency graph, and it narrows the earlier "no runtime downloads" stance to "no cloud, accounts, or paid APIs." The built-in tiers (Core Image / Lanczos upscaling; Apple Vision background removal) remain the always-available defaults.

## D-014 — Core ML as the cross-platform inference direction

The downloaded-runtime mechanism in D-013 is macOS-specific and cannot move to iOS: iOS has no subprocesses, App Store review prohibits downloading executable code, there is no system Python, and there is no Vulkan. The intended direction is to convert the same models (Real-ESRGAN, ISNet) to Core ML and run inference in-process on both platforms, delivering weights as data rather than as an executable runtime. Adopting Core ML on macOS as well would let both apps share one engine and retire the binary download, Vulkan dependency, and Python runtime. See `ios-feasibility.md`.

## D-015 — Slicer is a separate focused canvas companion

ImageKid Slicer is a planned separate macOS companion target, not a mode or permanent tool surface inside the main ImageKid window. Its complete first-release workflow is: open one composite image, manually define rectangular slices directly on the image, then Save to a folder to create one source-resolution file per slice.

Unlike ImageKid Upscale and ImageKid Cutout, Slicer must not inherit the batch queue simply to make all companion apps look identical. The operation requires direct spatial input, so the correct interface is one media-first canvas with lightweight rectangle overlays and native Open/Save commands.

Slicer follows the existing suite decisions: native Apple frameworks first, source files immutable, no implicit cloud or account dependency, and geometry independent of window pixels. Slice rectangles are stored relative to the orientation-correct source image and resolved to integer source-image pixel bounds during export.

The first release deliberately excludes automatic object/grid/whitespace detection, AI slice suggestions, multiple source images, persistent project files, polygon slicing, editing/annotation tools, and an export-settings screen. These may only be considered later if they improve the focused workflow without changing the product into a general editor. See `slicer.md`.

## D-016 — Slicer holds several images, but stays a canvas

D-015 recorded that Slicer must not inherit the batch queue, and `slicer.md` listed multiple source images in one window as a first-release non-goal. Both are narrowed here: Slicer now opens any number of images into a filmstrip, each with its own slices, guides, crop, and view transform.

The reasoning behind D-015 stands and is unchanged: the interface is still one media-first canvas with direct manipulation, not a queue with per-file status rows. What the filmstrip adds is the ability to keep several sheets open, apply one layout across all of them, and export them in a single run — the repeat case a slicing tool actually gets used for. Nothing about it makes the operation less spatial or less manual.

Single-image use is untouched: the filmstrip only appears once a second image is open.

## D-017 — ImageKid is a layered editor

Recorded 2026-09-23 from Sil's direction after the Compositor investigation
(`~/Projects/ImageKid/research/2026-09-23-compositor-investigation.md`, card IMAGEKID-028). This
supersedes D-002 and D-003, which the editor had already outgrown without a decision.

ImageKid is a focused layered image editor, not a single-image viewer with markup. One window
holds several documents (the Files panel); a document is a base image plus image layers (masks,
groups, blend modes, opacity) and editable vector annotations in one shared stack, with a named
History and the layered `.imagekid` format. The goal is to be better than Compositor at the work
people bring to a Mac image editor — quick, precise, local — while keeping what made ImageKid
distinct: the media fills the window, panels are dockable and minimisable rather than permanent
chrome, tools appear when relevant, and everything runs on the Mac.

Compositor (Robbie Tilton, MIT) is a reference for concepts only. We study how it solves
problems and build our own implementation; no Compositor code is copied or ported, so no
attribution is required. D-004, D-005 and D-007 still apply; the photo catalogue, nonlinear
video editing and cloud processing stay out of scope.

## D-018 — Core ML models download as verified data

D-014's direction is implemented: the optional Best Quality engines (BiRefNet and U²-Net
background removal, Real-ESRGAN upscaling, AuraSR enhancement) are Core ML packages downloaded
as data from the ImageKid model server (`models-data.hakobs.com/v1`) and run in-process through
`ImageKidInference` on macOS and iOS. The ncnn-Vulkan and rembg/Python runtimes of D-013 are gone.

Every file's size and SHA-256 is pinned in the app (`HostedModel`); `HostedModelInstaller`
downloads into a staging folder, verifies, and only then replaces the installed package, so a
truncated, corrupted or swapped download installs nothing. The sandboxed ImageKid build carries
`com.apple.security.network.client` for this and for Magic (D-006) — the only two network uses,
both started by the user. The companion apps stay offline: they import packages the user picks.


# Upscaling

ImageKid provides two upscaling paths.

## Standard (built-in)

Deterministic high-quality interpolation using Core Image (Lanczos scaling with
unsharp masking for text and UI content). Always available, offline, no
download.

## Best Quality (optional add-on)

Optional AI upscaling with Real-ESRGAN, and Enhance with Real-ESRGAN or AuraSR,
as Core ML models run in-process through `ImageKidInference` on macOS and iOS.
The models download on request from Settings (or a Best Quality offer), are
verified against pinned SHA-256 checksums before they install, and are stored in
the shared ImageKid App Group. It is opt-in, runs locally, and makes no cloud or
paid-API calls. See D-018.

Source: `apps/native-macos/Sources/ImageKid/UpscaleService.swift` and
`packages/ImageKidInference`.

## Direction

Done: the earlier macOS-only `ncnn-vulkan` runtime was replaced by the Core ML
path above, which is what made the iOS version possible. See
[ios-feasibility.md](ios-feasibility.md) for the reasoning.

## History

Earlier documentation deferred AI upscaling entirely and treated any local
model runtime as out of scope. That guidance is superseded by the shipping
Best Quality add-on described above.

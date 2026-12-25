# Documentation

ImageKid is currently an offline native macOS image utility with basic video viewing. It also ships optional, opt-in local Best Quality add-ons for AI upscaling and background removal that download a model runtime on demand and run it on-device. The repository also contains focused companion-app work for ImageKid Upscale and ImageKid Cutout, plus the ImageKid Slicer utility.

- [Product definition](product.md) — purpose, audience, scope, principles, and non-goals.
- [Requirements](requirements.md) — functional and quality requirements for the core application.
- [User experience](ux.md) — media-first window, floating controls, tool behaviour, and native interaction.
- [Architecture](architecture.md) — current Swift package structure and intended rendering boundaries.
- [Implementation status](implementation.md) — what works in the current scaffold and what remains.
- [Decisions](decisions.md) — product and technical decisions.
- [Testing](testing.md) — validation strategy and release gates.
- [Roadmap](roadmap.md) — implementation order for images, then basic video processing.
- [Upscaling](upscaling.md) — standard and Best Quality upscaling paths.
- [Companion apps](companion-apps.md) — status, product strategy, and roadmap for ImageKid Upscale, ImageKid Cutout, and ImageKid Slicer.
- [Focused app family](focused-apps.md) — product boundaries and release direction for focused ImageKid and Fekthor tools.
- [ImageKid Convert](imagekid-convert.md) — planned local batch image converter, including safe SVG and PDF rendering.
- [ImageKid AppIcons](imagekid-appicons.md): planned app and CLI for validated app icon and favicon packages.
- [ImageKid Sheet](imagekid-sheet.md): planned app and CLI for contact sheets, reference sheets, and sprite atlases.
- [ImageKid Compress](imagekid-compress.md): planned app and CLI for visual, target-size, and batch compression.
- [Focused app CLIs](focused-cli.md): shared command behaviour, JSON results, exit codes, safety, and packaging.
- [ImageKid Slicer](slicer.md) — focused macOS tool for opening one composite image, defining rectangular slices directly on the canvas, and saving every slice as a separate local image.
- [ImageKid Sculptor](sculptor.md) — local macOS companion that turns one image, or a sheet of views, into an inspectable 3D model and exports GLB, OBJ, STL, or PLY. Working and packaged; not signed or released.
- [iOS feasibility](ios-feasibility.md) — whether upscaling and background removal can move to iOS, and the Core ML direction.
- [Build](build.md) — native and website development commands.
- [Website](website.md) — routes, content ownership, domains, and Cloudflare Pages deployment.

Per-app deep docs:

- [Fekthor](fekthor/EDITOR-PLAN.md) — the vector editor plan; also [Animations](fekthor/ANIMATIONS.md) and the planned [focused Fekthor apps](fekthor/FOCUSED-APPS.md).
- [Inka](inka/README.md) — the drawing & illustration app; the [brush engine](inka/BRUSH-ENGINE.md) and [architecture](inka/ARCHITECTURE.md).

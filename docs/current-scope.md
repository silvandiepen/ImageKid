# Current scope

ImageKid is a focused layered image editor (D-017). Its core scope:

- image and basic video viewing;
- zoom and pan;
- colour inspection and palettes;
- crop, standard resize, canvas size, rotate and flip;
- annotations and text;
- image layers with masks, groups, blend modes and opacity, arranged with smart guides;
- a named undo history and layered `.imagekid` documents;
- image export at the document's exact pixel size;
- offline, native macOS behaviour.

Beyond the core, opt-in Best Quality engines ship as Core ML models downloaded
on request and verified before install: AI upscaling and enhancement
(Real-ESRGAN, AuraSR) and AI background removal (BiRefNet). They are optional
and must not block or shape the core workflows. See `decisions.md` (D-018).

The repository also has separate focused companion-app scope. ImageKid Upscale
and ImageKid Cutout have initial macOS targets. ImageKid Slicer has a first
implementation: one composite image, regions defined by hand, by cutting
guides, by a grid, or from a template, and saved as separate files. Companion
apps do not expand the core ImageKid window or change its first-release scope.
See `companion-apps.md` and `slicer.md`.

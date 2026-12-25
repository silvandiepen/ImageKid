<template>
  <DocsShell>
    <div :class="bemm()">
      <p :class="bemm('eyebrow')">Roadmap</p>
      <h1 :class="bemm('title')">Finish the core before expanding it.</h1>
      <h2 :class="bemm('heading')">Current foundation</h2>
      <p :class="bemm('copy')">Image viewing and inspection, crop, resize, and canvas size, editable annotations and text, image layers with masks, blend modes, and opacity, smart guides, background removal and upscaling on your Mac, a named undo history, layered ImageKid documents, export at the exact pixel size, and basic local video playback are implemented in source.</p>
      <h2 :class="bemm('heading')">Next product work</h2>
      <ol :class="bemm('list')">
        <li :class="bemm('list-item')">Add the pixel-grid loupe, blur and pixelation, and rotation for shapes and text.</li>
        <li :class="bemm('list-item')">Add autosave, recovery, and a warning before quitting with unsaved documents.</li>
        <li :class="bemm('list-item')">Keep large, many-layer documents fast, and improve metadata, colour-profile, and accessibility handling.</li>
        <li :class="bemm('list-item')">Build video frame inspection, colour sampling, crop, resize, static time-ranged annotations, and local export as a separate technical slice.</li>
        <li :class="bemm('list-item')">Finish signing, release assets, and the App Store submission.</li>
      </ol>
      <h2 :class="bemm('heading')">Not on the current roadmap</h2>
      <p :class="bemm('copy')">Multiple video tracks, trimming, transitions, motion tracking, keyframes, audio editing, accounts, collaboration, and sync are not first-release goals.</p>
    </div>
  </DocsShell>
</template>

<script setup lang="ts">
import { useBemm } from "bemm";
import DocsShell from "../components/DocsShell";

const bemm = useBemm("roadmap-page", { includeBaseClass: true });
</script>

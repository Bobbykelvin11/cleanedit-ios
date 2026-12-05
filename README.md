# CleanEdit

Free iOS photo and video editor with a batch metadata cleaner. Unsigned IPA for sideloading (Sideloadly, AltStore, SideStore).

## What it does
- **Batch clean (main screen):** tap **Select Photos & Videos** (no limit, photos and videos mixed), then **Clean All**. Every item is re-encoded into a fresh file and saved to Photos as a new item, with a progress bar ("12 of 30") and a summary ("Saved 30 items, metadata removed") plus a before/after report.
- **Removes:** EXIF, GPS location, TIFF (camera, software), maker notes, IPTC, XMP, Content Credentials (C2PA / JUMBF), PNG text chunks (for example Stable Diffusion / ComfyUI prompts and workflows), comments, and QuickTime / MP4 metadata (location, device, creation date, timed metadata tracks).
- **Metadata viewer:** tap any item to see everything found, grouped (EXIF, GPS, TIFF, IPTC, XMP, PNG text chunks, Content Credentials, file structure / atoms).
- **Photo editing:** rotate, flip, centered crop (1:1, 4:5, 9:16, 16:9, 4:3), exposure, contrast, saturation, warmth, sharpness, 9 filters, text overlay.
- **Video editing:** trim, mute, crop to 9:16, 1:1 or 16:9, speed 0.5× to 2×.
- **Options:** output format (same as original, JPEG, HEIC, PNG), quality, keep orientation, set the date to now, save to Photos, keep a copy in Files, delete originals after cleaning (off by default; iOS asks to confirm).
- **Share extension:** "Clean with CleanEdit" in the share sheet cleans the shared photos/videos with default settings and saves them to Photos (no App Group needed).

## Scope
CleanEdit only removes metadata and edits media. It does not try to remove invisible watermarks or fool AI detectors. Platforms like TikTok may still detect AI content and require you to label realistic AI media.

## Build
Push to `main` (or run the workflow). GitHub Actions (macos-15) runs `swift test`, generates the project with XcodeGen, archives with `CODE_SIGNING_ALLOWED=NO`, and uploads the `CleanEdit-ipa` artifact.

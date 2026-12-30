---
name: audio
description: Use when adding, generating, replacing, or converting audio and sound effects in Subgame. Always persist sound assets as Ogg Vorbis (.ogg with libvorbis) using ffmpeg on the system.
---

# Audio & Sound Assets

Follow this rule whenever adding, generating, importing, or modifying sound effects or audio files in Subgame:

1. **Format invariant**: Always persist sound assets as **Ogg Vorbis (`.ogg` encoded with `libvorbis`)**. Do not commit or reference `.wav`, `.mp3`, `.flac`, `.m4a`, or other uncompressed/alternate audio formats in game collections or `.sound` components.
2. **Conversion with `ffmpeg`**: Whenever a source or generated sound is in another format, convert it to `.ogg` using `ffmpeg` with `-c:a libvorbis`:
   ```bash
   ffmpeg -y -i <input_file> -c:a libvorbis -q:a 5 <output_file>.ogg
   ```
   - Use `-q:a 4` to `-q:a 6` for standard sound effects (good quality/size balance).
   - Add `-ac 1` for mono spatial/3D SFX when appropriate.
3. **Cleanup**: Remove temporary intermediate files (e.g., `.wav`) after converting so only the `.ogg` asset is persisted in the repository.
4. **Defold `.sound` wiring**: Point each Defold `.sound` component's `sound` field directly to the persisted `.ogg` resource path.

# NoteVault

Private, offline notes that can write your typed text in your own handwriting.

Offline-first notes, Markdown and handwriting in a single HTML file.

## Run it

- **Quickest:** open `index.html` in any modern browser. It works fully offline, with no install and no server.
- **Install as an app (PWA):** serve the folder over HTTPS (GitHub Pages, Netlify, Cloudflare Pages, or `python3 -m http.server` for localhost). Then:
  - **Windows / macOS (Chrome, Edge):** click the install icon in the address bar.
  - **macOS Safari:** File → Add to Dock.
  - **Android (Chrome):** ⋮ → Add to Home screen / Install app.
  - **iOS / iPadOS (Safari):** Share → Add to Home Screen. Installing matters on iOS: otherwise Safari may delete site data after 7 days without a visit.

`manifest.webmanifest`, `sw.js` and the icons are only needed for installing. `index.html` has no other dependencies.

Each browser/device keeps its own local database. To move notes between devices, use Backup or Sync.

## Files

| File | Purpose |
| --- | --- |
| `index.html` | The whole app (UI, Markdown renderer, canvas, handwriting engine, crypto, sync) |
| `sw.js` | Service worker: caches the app shell for offline use when installed |
| `manifest.webmanifest`, `icon-*.png` | PWA install metadata |

## Data and backups

- Notes, canvases, images and your handwriting profile are stored in **IndexedDB** and saved as you type.
- **Sync → Export .json**: full backup. Import lets you **merge** (newest edit of each note wins) or **overwrite**.
- **Export encrypted .nvault**: AES-256-GCM with a key derived from your password (PBKDF2-SHA256, 310k iterations). A lost password can't be recovered.
- Single notes export as `.md` / `.txt`. Canvases export as PNG (one page) or PDF (all pages).
- API keys and sync tokens are never included in backups or sync.

## Cloud sync (optional, free)

**Google Drive (automatic):** connect once on each device and notes sync on their own across Android, Windows and iPhone (web version on GitHub Pages). They're encrypted with your passphrase and stored in a hidden app folder in your Drive. Setup: [GOOGLE_DRIVE_SETUP.md](GOOGLE_DRIVE_SETUP.md).

**GitHub Gist and WebDAV (manual):** use **Push** to upload and **Pull** to download. If both sides changed since the last sync, you get a conflict warning and can choose Merge, Overwrite remote, or Replace local.

- **GitHub Gist:** create a fine-grained or classic token with only the **gist** permission, and paste it on every device. NoteVault creates or finds its secret gist (`notevault.json`). Secret gists are unlisted, not private, so turn on **End-to-end encrypt** and use the same passphrase on each device.
- **WebDAV** (Nextcloud, Koofr, etc.): enter the full URL of a `notevault.json` file. The server must allow browser (CORS) requests.

## AI (optional, off by default)

Settings → AI assist: choose **Gemini**, **Groq** or any OpenAI-compatible endpoint, and paste your own free-tier key. It powers:
- Prompt → Custom Note generation
- Handwriting OCR ("Read page → text")
- Tidying text before rendering it in your handwriting

Model names are editable, because providers rename models. Without a key, or offline, Prompt → Note uses the built-in offline generator, and Tidy uses a simple offline cleanup.

## Handwriting

1. **Hand** in the sidebar → **Draw letters**: write each character on the guide lines, up to 3 variants each.
2. **Style traits**: adjust stroke weight, slant, spacing, wobble, size variation, line height and ink colour, with a live preview.
3. **From a photo**: analysed on your device to estimate ink colour, stroke weight, slant, spacing and baseline wobble.
4. On a canvas, type into **AI Handwriting** → **Add to Canvas**. Characters you've drawn use your glyphs. Any others use a handwriting-style system font with your traits applied. Long text flows onto new pages.
5. Select tool (V): drag a block to move it, use the corner dot to scale, the side dot to rewrap, and double-click to edit. Drag on empty space to select strokes, then move, duplicate or delete them.

Using a stylus switches finger touches to scrolling (palm rejection). The pen's eraser end erases.

## Shortcuts

| Keys | Action |
| --- | --- |
| Ctrl/Cmd+N (Alt+N in a browser tab) | New note |
| Ctrl/Cmd+Shift+H | New handwriting canvas |
| Ctrl/Cmd+Shift+G | Prompt → Custom Note |
| Ctrl/Cmd+K | Search & commands |
| Ctrl/Cmd+Shift+F | Focus / zen mode |
| Ctrl/Cmd+E | Cycle Edit / Split / Preview |
| Ctrl/Cmd+B / I / L | Bold / italic / checklist |
| Alt+↑ / ↓ | Previous / next note |
| P · H · E · V | Canvas pen · highlighter · eraser · select |
| Ctrl/Cmd+Z / Shift+Z | Canvas undo / redo |
| Ctrl/Cmd+/ | All shortcuts |

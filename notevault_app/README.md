# NoteVault (native app)

NoteVault is an offline-first notes app with a Markdown editor, a handwriting canvas that can write typed text in *your* handwriting, encrypted backups, and optional free cloud sync and AI. It's built with Flutter and runs as a real installed app on **Android, Windows, macOS, Linux and iOS/iPadOS**.

It uses the same data format as the single-file web version in the parent folder (`../index.html`), so backups and sync files move freely between the two.

---

## Getting the app onto each device

| Device | What you install | How to get it |
|---|---|---|
| Android phone/tablet | `app-release.apk` | Build it on this Linux PC (below) or via GitHub Actions |
| Windows | `NoteVault.exe` folder | GitHub Actions, or build on a Windows PC |
| macOS | `NoteVault.app` | GitHub Actions, or build on a Mac |
| Linux | `notevault` bundle | Build here after installing 4 system packages |
| iPad / iPhone | — | Needs a Mac with Xcode (see below) |

### Option 1: let GitHub build everything (easiest, free)

1. Create a GitHub repository and upload the contents of this `notevault_app` folder (the `build/` folder isn't needed).
2. Open the repository's **Actions** tab → **Build apps** → **Run workflow**.
3. After about 15 minutes, open the finished run. Download **NoteVault-android**, **NoteVault-windows**, **NoteVault-macos** or **NoteVault-linux** from the bottom of the page.

**Install notes:**
- **Android:** copy the `.apk` to the tablet and open it. Android will ask you to allow installing from that source; allow it once.
- **Windows:** unzip and run `NoteVault.exe`. The other files in the folder must stay next to it. SmartScreen may warn "unknown publisher" because the app isn't code-signed: click **More info → Run anyway**.
- **macOS:** unzip and drag `NoteVault.app` to Applications. The first time, **right-click → Open** (it isn't notarised by Apple).

### Option 2: build on your own machine

Install Flutter (stable) first: https://docs.flutter.dev/get-started/install. On this PC it's already at `~/development/flutter`. Add it to your PATH:

```bash
export PATH="$HOME/development/flutter/bin:$PATH"
```

**Android (from this Linux PC).** The Android SDK command-line tools are already in `~/Android/Sdk`. One-time setup:

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
flutter config --android-sdk "$ANDROID_HOME"
flutter doctor --android-licenses        # read and accept Google's SDK licences
flutter build apk --release
```

The app is written to `build/app/outputs/flutter-apk/app-release.apk`.

To install straight onto a tablet over USB:
1. On the tablet, enable **Developer options → USB debugging**.
2. Plug it in.
3. Run `flutter install`.

**Linux desktop**

```bash
sudo apt install clang ninja-build libgtk-3-dev pkg-config
flutter build linux --release
./build/linux/x64/release/bundle/notevault
```

**Windows** (on a Windows PC with Visual Studio's "Desktop development with C++" workload):

```powershell
flutter build windows --release
```

**macOS** (on a Mac with Xcode):

```bash
flutter build macos --release
```

**iPad / iPhone** needs a Mac with Xcode:
1. Open `ios/Runner.xcworkspace`.
2. Pick your Apple ID under *Signing & Capabilities*.
3. Run it on the connected device.

A free Apple ID works, but the app stops opening after 7 days and has to be re-run from Xcode. Keeping it permanently, or installing via TestFlight, needs the paid Apple Developer Program ($99/year).

If you have no Mac, use the web version on iPad: host `../index.html` and choose **Share → Add to Home Screen**.

---

## Features

**Notes and editing**
- **Markdown notes:** live preview, split view on wide screens, clickable checklists (the Markdown updates itself), code blocks, tables, images, folders, #tags, pinning, favourites, trash.
- **Prompt → Custom Note:** describe a note ("build log for my homelab…") and NoteVault builds a structure for it. This works offline, or uses AI if you add a key.

**Handwriting**
- **Handwriting canvas:** works with pen, highlighter, eraser and select tools; Plain, Ruled, Dot grid or Graph pages; multiple pages; undo/redo; zoom.
  - Works with mouse, touch and stylus. Once a stylus has been used, fingers only scroll, so your palm doesn't draw.
  - A stylus's eraser end erases.
- **My Handwriting:** draw your own letters (up to 3 variants each), adjust style traits, or analyse a photo of your writing.
- **Type → My Handwriting:** typed text is drawn with your letters and natural variation, snapped to ruled lines. Blocks can be moved, resized, rewrapped, edited or re-randomised.
- **Export:** PNG per page, or the whole canvas as a PDF.

**Data and privacy**
- **Backups:** JSON export/import (merge or overwrite), single notes as `.md`/`.txt`, and password-encrypted `.nvault` files (AES-256-GCM, PBKDF2 310k).
- **Sync (optional, free):** GitHub Gist or WebDAV, with manual Push/Pull and conflict warnings.
- **AI (optional, off by default):** your own Gemini, Groq or OpenAI-compatible key, used for note generation, reading handwriting into text, and tidying text. Everything else works without a key.

**Shortcuts:** Ctrl/Cmd+N new note, Ctrl/Cmd+K search, Ctrl/Cmd+Shift+F focus mode, Ctrl/Cmd+/ all shortcuts.

**Storage:** notes are kept as files in the app's private data folder on each device. Use Sync or Backup to move notes between devices.

---

## For developers

```bash
flutter test                         # 26 tests: logic, storage, crypto, UI flows
flutter test test/screens_test.dart  # writes screenshots to build/screens/
flutter analyze lib
```

| Path | What it holds |
|---|---|
| `lib/models.dart` | Data model (same JSON as the web version) |
| `lib/state.dart` | App state, saving, import/export, sync |
| `lib/markdown.dart` | Markdown parser and renderer |
| `lib/handwriting.dart` | Handwriting layout engine and page drawing |
| `lib/services.dart` | Encryption, AI client, offline note generator, photo analysis, PDF |
| `lib/storage/` | File storage (native) and localStorage (web) |
| `lib/ui/` | Screens |

The handwriting fallback font is Caveat (SIL Open Font License; see `assets/fonts/OFL.txt`).

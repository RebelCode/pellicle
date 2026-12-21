<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>

<h1 align="center">Pellicle</h1>

<p align="center">
<a href="LICENSE"><img src="https://img.shields.io/badge/LICENSE-MIT-5C9E31?style=for-the-badge" alt="License"></a>
<a href="https://rebelcode.com"><img src="https://img.shields.io/badge/BUILT%20BY-REBELCODE-8A2BE2?style=for-the-badge" alt="Built by"></a>
</p>

<p align="center"><b>Screenshots, annotations and screen recordings for macOS, from the menu bar.</b></p>

![Annotation editor](docs/images/editor.png)

## Features

- Capture an area, a window, the full screen or the previous area. The area picker has a magnifier, live dimensions, Space to move the selection and arrow keys to nudge it. Hold Control as you confirm to copy the capture instead of running the usual after-capture actions.
- All-in-One: one shortcut opens the area picker with a mode bar for area, window, full screen, scrolling, text, video and GIF, on the area you used last. Press A, W, F, S, T, R or G to switch modes.
- Self-timer of 3, 5 or 10 seconds, so menus and hover states can be set up before the shot.
- Shortcuts that capture an area and then copy, save, annotate or pin it, whatever the after-capture settings say.
- Save as PNG, JPEG, WebP or HEIC with a quality setting, optionally downscaled from Retina to 1x, and have Pellicle ask for a file name after each capture.
- A floating thumbnail after each capture: copy, save, annotate, pin or drag the file straight into another app.
- Annotate with arrows, lines, shapes, text, highlighter, pen, numbered steps, pixelate, blur, spotlight and crop. Zoom and pan the canvas, select several items at once, copy, paste or Option-drag to duplicate, and fine-tune color, opacity, size and position in the inspector. Everything stays editable until you export.
- Beautify a capture with an original wallpaper, a gradient, a color or your own picture, or let Auto Balance match the capture's edges. Set padding, inset, border, corners and shadow, pick one of eight aspect ratios or your own, and place the capture in any of nine positions. Save a look as a preset and apply your default automatically to window captures or to every capture.
- Record the screen to MP4 (H.264 or HEVC, 30 or 60 fps) with optional system audio, microphone and click highlights, or record straight to GIF.
- Trim a recording on a filmstrip with frame-accurate in and out points, set its volume or mute it, and export it as MP4 (H.264 or HEVC, in three quality levels and smaller sizes) or as a GIF.
- Scrolling capture that stitches a long page, scrolled down or sideways, into one image, with sticky headers and footers kept once, and can scroll it for you.
- Capture text from anything on screen with on-device OCR. QR codes and barcodes are read too.
- Pin any capture as an always-on-top window: scale or fade it with the trackpad, nudge it with the arrow keys, copy its text, lock it in place, and hide or close every pin with one shortcut.
- History of recent captures grouped by day, with search that reads the text inside your screenshots, filters for screenshots, recordings and GIFs, and undo for deletes. The menu bar menu lists the latest ones.
- Upload a capture or recording to your own S3-compatible storage (Cloudflare R2, Amazon S3, Backblaze B2, MinIO and others) and get a link on your clipboard, from the floating thumbnail, History, the editor's Share menu or as an after-capture action. Links use your own domain or expire after a time you pick, file names are random, and the secret key stays in your Keychain.
- Global shortcuts for every action and a `pellicle://` URL scheme for automation.
- Updates itself: Pellicle checks for a new signed release once a day, or whenever you pick Check for Updates in the menu bar.

Pellicle runs on your Mac. It goes online for the daily update check, which you can turn off in Settings › General, and for uploads to the storage you set up in Settings › Upload, straight from your Mac with no server in between.

![Beautify panel](docs/images/editor-beautify.png)

## Requirements

- macOS 15 or later
- To build: Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build

```
git clone https://github.com/RebelCode/pellicle.git
cd pellicle
scripts/build.sh
open build/Pellicle.app
```

`scripts/build.sh` produces a Release build in `build/Pellicle.app`. Set `CONFIGURATION=Debug` for a debug build. `NOTARY_PROFILE=<profile> scripts/release.sh [release-notes.md]` builds a signed, notarised DMG with a Developer ID certificate, then signs it with the Sparkle update key in your login Keychain and writes `build/appcast.xml`; attach both to the GitHub release, and raise `CURRENT_PROJECT_VERSION` for every release so the app sees it as new.

`scripts/shot.sh <app-path> <out-dir> <name> <pellicle-url> [wait-seconds] [app arguments]` screenshots the windows a debug route opens in a Debug build, for example `scripts/shot.sh build/Pellicle.app shots settings pellicle://debug/settings 2 -appearance dark`. It runs that copy with `-pellicleQuiet YES`, which keeps it behind other windows and never active, skips the hotkeys and menu bar icon, and keeps its settings, history and caches in a temporary folder, so it runs beside an installed Pellicle without touching it.

macOS ties the Screen Recording permission to the app's signature. An ad-hoc signed build asks again after every rebuild, so for day-to-day use sign with your own certificate by creating `Config/Local.xcconfig`:

```
DEVELOPMENT_TEAM = YOUR_TEAM_ID
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = Apple Development
```

On first capture Pellicle asks for Screen Recording access. Turn it on in System Settings › Privacy & Security › Screen & System Audio Recording, then relaunch the app.

## Shortcuts

| Action | Default |
| --- | --- |
| Capture area | ⌥⇧4 |
| Capture full screen | ⌥⇧3 |
| Capture window | ⌥⇧5 |
| Capture previous area | ⌥⇧6 |
| Capture text | ⌥⇧2 |
| Scrolling capture | ⌥⇧S |
| All-in-One | ⌥⇧A |
| Record screen | ⌥⇧R |

Self-Timer, Record GIF and Capture Area and… (Copy, Save, Annotate, Pin) have no default. Set any of them in Settings › Shortcuts.

## URL scheme

| Link | What it does |
| --- | --- |
| `pellicle://capture-area` | Capture an area |
| `pellicle://capture-area?x=0&y=0&width=800&height=600` | Capture that area straight away, with no selection |
| `pellicle://capture-window` | Capture a window |
| `pellicle://capture-fullscreen?display=2` | Capture a display; without `display`, the one under the pointer |
| `pellicle://capture-previous` | Capture the previous area again |
| `pellicle://capture-scrolling?start=true&autoscroll=true` | Start a scrolling capture; `start` skips the Start button, `autoscroll` scrolls for you |
| `pellicle://capture-text?linebreaks=join` | Copy the text in an area with wrapped lines run together; `file=` reads an image instead |
| `pellicle://all-in-one` | Open the All-in-One picker, on `x`, `y`, `width` and `height` when given |
| `pellicle://self-timer?seconds=5` | Capture after 1 to 99 seconds, of an area when one is given, otherwise of an area or window you pick |
| `pellicle://record-screen` | Start or stop a recording; with an area it starts recording that area |
| `pellicle://record-gif` | Start or stop a GIF recording; with an area it starts recording that area |
| `pellicle://stop-recording` | Stop the recording |
| `pellicle://pin?file=/path/to/image.png` | Pin an image to the screen; without `file`, pick one |
| `pellicle://quick-access?file=/path/to/file.mp4` | Add an image or a video to the Quick Access Overlay |
| `pellicle://restore-recently-closed` | Bring back the last closed Quick Access card |
| `pellicle://annotate?file=/path/to/image.png` | Open an image in the editor |
| `pellicle://upload?file=/path/to/image.png` | Upload an image or a video to your storage and copy its link, once you confirm it on the toast |
| `pellicle://open-history` | Open History |
| `pellicle://open-settings?tab=recording` | Open Settings, on `general`, `shortcuts`, `capture`, `quick-access`, `recording`, `history` or `upload` |

Capture links take `action` (`copy`, `save`, `annotate`, `pin` or `upload`) to do only that afterwards, and `cursor=true` or `cursor=false` to include the pointer or leave it out whatever Settings says. An area is in points from the bottom-left corner of `display`, where display 1 is the main display; without `display` it's the display under the pointer.

Any app or website can open a `pellicle://` link, so every link apart from `open-history` and `open-settings` only runs when Settings › General › Allow URL automation is turned on.

## Project layout

- `Pellicle/` holds the app, one folder per feature (Capture, QuickAccess, Editor, Recording, ScrollCapture, OCR, Pin, History, Settings).
- `Packages/PellicleKit/` holds the logic that needs no UI: the annotation model and renderer, frame stitching, the GIF encoder, file naming and image encoding. Run its tests with `cd Packages/PellicleKit && swift test`.
- `project.yml` is the XcodeGen spec; the Xcode project is generated from it.

## License

MIT. See [LICENSE](LICENSE).

![Slipeme for iPhone: Swipe to Clean Photos, Videos, and Files](docs/images/cover.jpg)

<div align="center">

<img src="docs/images/icon.png" width="76" height="76" alt="Slipeme iOS app icon" />

# Slipeme for iPhone

**Card-based cleanup for your iPhone Photos, Videos & Files — with AirPods gyro head-gesture controls.**

[![Platform: iOS 18+](https://img.shields.io/badge/iOS-18.0%2B-111827?style=flat-square)](https://github.com/Dr-RishTheFish/slipeme-ios)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Tests: 10 Passing](https://img.shields.io/badge/Tests-10%20Passing-16A34A?style=flat-square)](#running-tests)
[![Mac Sibling](https://img.shields.io/badge/macOS-Slipeme-374151?style=flat-square)](https://github.com/Dr-RishTheFish/slipeme)
[![License: MIT](https://img.shields.io/badge/License-MIT-374151?style=flat-square)](LICENSE)

[Privacy and safe use](PRIVACY.md) · [License](LICENSE)

</div>

---

**Slipeme for iPhone** brings fast, tactile swipe triage to both your **Photo Library** (`PhotoKit`) and **Files folders** (`UIDocumentPickerViewController`). Surface screenshots, burst/similar clusters, huge videos, duplicate downloads, and paired `.zip` archives first—then review everything in a safe **Trash Queue** or file keepers cleanly with **Quick Sort**.

Wearing **AirPods**? Turn on **Hands-Free Mode** and nod or shake your head using AirPods gyro motion (`CMHeadphoneMotionManager`)—or let Slipeme automatically fall back to your front TrueDepth camera (`Vision`).

---

## Highlights

- **Photos + Files in One Deck** — Switch cleanly between your iPhone **Photo Library** (photos, Live Photos, videos, screenshots) and any folder picked from **Files / iCloud Drive**.
- **Smart Clutter Ranking & Filter Chips** — Ranks **Screenshots**, **Large Videos** (`>= 50 MB` or `>= 60s`), **Similar Shots** (`<= 3s` burst clusters), **Duplicate Copies**, **Paired Archives**, **Large Files**, and **Stale Items** (`30d+`) at the top with live filter counts and a space-reclaimed meter.
- **Tactile Swipes, Tint & iOS Haptics** — Smooth 3-card spring stack with progressive coral/emerald card washes, `2pt` glowing threshold borders, and `UIImpactFeedbackGenerator` detents when crossing the commit boundary.
- **Hands-Free AirPods Gyro + Camera Fallback** — Uses `CoreMotion` `CMHeadphoneMotionManager` whenever Spatial AirPods are connected (works even with your phone resting on a desk or in dim light), and seamlessly falls back to front-camera `Vision` face tracking when AirPods disconnect.
- **Inline Video, Live Photo & Multi-Page PDF Peek** — Scrub videos/audio right inside cards (`AVPlayer`), flip PDF pages (`< 1 / N >` via `PDFKit`), inspect folders (**Folder Peek**), or tap **QuickLook** (`QLPreviewController`).
- **Quick Sort Sheet (`↓`) & Pairwise Archive Cleanup** — Swipe down to add photos to existing/new Photo Albums or move Files into organized folders, or tap **`Keep "folder/" & Stage .zip`**—with **Undo** available when possible.
- **Safe Trash Queue** — Photos move to iOS **Recently Deleted** (`PHAssetChangeRequest.deleteAssets`) and Files move to **Trash** (`FileManager.trashItem`) only after you confirm.

---

## Visual Tour

### AirPods Hands-Free Gyro Mode

![Nod Yes to Remove and Shake No to Keep using AirPods gyro tracking](docs/images/airpods-handsfree.jpg)

In **Auto** mode, Slipeme monitors `CMHeadphoneMotionManager` connect/disconnect events: the instant you put on Spatial AirPods, relative `CMAttitude` pitch/yaw feeds our calibrated `HeadGestureClassifier` (`0.4s` baseline centering, EMA smoothing, look-away pause, and `250ms` `NOD: REMOVE` / `SHAKE: KEEP` preview flash).

### Inline PDF & Media Peek + Quick Sort Sheet

![Files Mode inline PDF paging, pairwise archive button, and Quick Sort album sheet](docs/images/photos-and-swipes.jpg)

---

## Controls

| Gesture / Control | Action | Notes |
|---|---|---|
| **Swipe Left** | Stage for Removal | Queued in Trash Queue until confirmed |
| **Swipe Right** | Keep | Remembered per source so keepers don't reappear |
| **Swipe Up** | Skip | Defers for this session without remembering |
| **Swipe Down** | Quick Sort | Add photo to an Album or move file to a folder |
| **Hands-Free Nod** | Remove (default) | Via AirPods gyro (`CoreMotion`) or Front Camera (`Vision`) |
| **Hands-Free Shake** | Keep (default) | Flip anytime via **Invert Mapping** |
| **Undo Button** | Revert | Reverses swipes, album adds, pairwise actions, and file moves |

---

## Build & Run

### Requirements
- **iOS 18.0+**
- **Xcode 16+** (Swift 6.0)
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

```bash
git clone https://github.com/Dr-RishTheFish/slipeme-ios.git
cd slipeme-ios

# Generate Slipeme-iOS.xcodeproj from project.yml
xcodegen generate

# Run unit tests on iPhone 16 Pro Simulator
xcodebuild -project Slipeme-iOS.xcodeproj \
  -scheme Slipeme-iOS \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -derivedDataPath build \
  test
```

Open `Slipeme-iOS.xcodeproj` in Xcode, select your Apple ID signing team, and run on your iPhone to test live **Photo Library**, **AirPods gyro (`CMHeadphoneMotionManager`)**, and **Front Camera** tracking.

---

## Architecture

```text
Slipeme/
├── SlipemeApp.swift                 # App entry point & SwiftUI root
├── Models/
│   ├── CleanableItem.swift          # Unified Photo/File model, iOSClutterSignal, iOSDeckFilter
│   ├── PhotoLibraryScanner.swift    # PhotoKit scanner + 3s burst/similar clustering & ranking
│   ├── FilesFolderScanner.swift     # Security-scoped Files scanner, duplicates & paired archives
│   ├── iOSSessionStore.swift        # Thread-safe UserDefaults kept history & recent folders/albums
│   ├── HeadGestureClassifier.swift  # Pure Swift 6 EMA + sliding-window nod/shake state machine
│   └── UnifiedHeadPoseService.swift # CMHeadphoneMotionManager (AirPods) + AVFoundation/Vision camera
├── ViewModels/
│   └── iOSDeckViewModel.swift       # @Observable state, undo stack, album sort, file move & trash
└── Views/
    ├── ContentView.swift            # Source switcher, filter chips, reclaim meter & lifecycle sync
    ├── SwipeDeckView.swift          # 3-card spring touch deck, progressive tint, haptics & flashes
    ├── iOSCardView.swift            # PHImageManager/QLThumbnail previews, Folder Peek & pairwise pill
    ├── InlinePreviewView.swift      # AVPlayer video/audio scrub & PDFKit page stepper (< 1 / N >)
    ├── QuickSortSheet.swift         # Photo Album picker/creator & UIDocumentPicker folder mover
    ├── TrashQueueSheet.swift        # Reviewable staged queue -> Recently Deleted / Trash commit
    ├── HandsFreeViews.swift         # AirPods/Camera toolbar popover & 2D reactive tilt reticle
    └── QuickLookSheet.swift         # QLPreviewController wrapper
```
---

## Privacy and safe use

Read the [privacy and use notice](PRIVACY.md) before enabling Hands-Free or changing files. The apps process camera and motion input on device. Local preferences include kept-item history, recent destinations and optional calibration thresholds. Cloud providers can retrieve previews and sync deletions. The separate website demo uses MediaPipe, which reports usage and performance metrics to Google.

**Back up important items and review the entire queue.** Gestures and duplicate suggestions can be wrong. Moves and album edits can happen immediately. Undo and recovery are not guaranteed.

## License

Original Slipeme code and documentation are available under the [MIT license](LICENSE) © 2026 Rishab Ohri. Keep the copyright and permission notice with copies or substantial portions. See [third-party notices](https://github.com/Dr-RishTheFish/slipeme/blob/main/THIRD_PARTY.md) for website dependencies, media credits and trademarks.

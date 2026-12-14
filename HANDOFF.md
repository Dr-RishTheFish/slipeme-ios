# Slipeme-iOS — AI & Developer Context Handoff

> **Project Root:** `/Users/rishthefish/Downloads/slipeme/Slipeme-iOS`  
> **GitHub Repo:** `https://github.com/Dr-RishTheFish/slipeme-ios`  
> **Sibling Mac Repo:** `https://github.com/Dr-RishTheFish/slipeme` (parent directory; `Slipeme-iOS/` is gitignored there)  
> **Platform / Language:** iOS 18.0+, Swift 6.0, SwiftUI + UIKit + PhotoKit + CoreMotion + Vision + PDFKit + AVFoundation  
> **Project Generator:** XcodeGen (`project.yml` -> `Slipeme-iOS.xcodeproj`)

---

## 1. Build, Test & Simulator Commands

```bash
cd /Users/rishthefish/Downloads/slipeme/Slipeme-iOS

# Regenerate Xcode project whenever files or project.yml change
xcodegen generate

# Run all 8 Swift Testing unit tests on iPhone 16 Pro Simulator
xcodebuild -project Slipeme-iOS.xcodeproj \
  -scheme Slipeme-iOS \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -derivedDataPath build \
  test

# Build Release for iOS Simulator and launch on booted iPhone 16 Pro
xcodebuild -project Slipeme-iOS.xcodeproj \
  -scheme Slipeme-iOS \
  -configuration Release \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -derivedDataPath build \
  build

xcrun simctl install booted build/Build/Products/Release-iphonesimulator/Slipeme-iOS.app
xcrun simctl launch booted com.slipeme.ios
```

---

## 2. Complete Codebase Map (7,418 Lines across 17 Swift Files)

### Project Config & App Entry
| File | Purpose |
|---|---|
| `project.yml` | XcodeGen spec (`iOS 18.0`, `SWIFT_VERSION: 6.0`, `com.slipeme.ios`, `NSPhotoLibraryUsageDescription`, `NSCameraUsageDescription`, `NSMotionUsageDescription`, portrait orientation). |
| `Slipeme/Assets.xcassets/` | Opaque `AppIcon-1024.png` + `AccentColor.colorset`. |
| `Slipeme/SlipemeApp.swift` | `@main struct SlipemeApp: App` launching `ContentView(viewModel: iOSDeckViewModel())`. |

### Models (`Slipeme/Models/`)
| File | Lines | Key Symbols |
|---|---|---|
| `CleanableItem.swift` | 287 | `CleanableSourceKind` (`.photos`, `.files`), `iOSClutterSignal` (`.screenshot`, `.largeVideo`, `.similarShot`, `.duplicateName`, `.archiveWithExtractedFolder`, `.largeFile`, `.staleFile`), `iOSDeckFilter` (`.all`, `.screenshots`, `.largeVideos`, `.similar`, `.duplicates`, `.archives`, `.stale`), `CleanableItem`. |
| `PhotoLibraryScanner.swift` | 363 | `PhotoAssetEntry`, `PhotoLibraryScanner` (`analyzePhotoEntries(_:now:)`, `scanLibrary(now:)`, `requestAuthorizationIfNeeded()`). Clusters rapid-fire shots (`<= 3.0s`), tags screenshots/large videos/stale shots, ranks by priority & size. |
| `FilesFolderScanner.swift` | 297 | `iOSFileEntry`, `FilesFolderScanner` (`analyzeFileEntries(_:now:)`, `scanFolder(at:now:)`). Handles security-scoped URL access, detects duplicates, paired extracted folders, large (`>= 100 MB`) & stale (`> 30d`) files, and up to 4 `folderPeekItems`. |
| `iOSSessionStore.swift` | 184 | `iOSSessionStore` (`@unchecked Sendable`, `NSLock` + `UserDefaults`). Persists kept item signatures for Photos & per-folder Files, up to 3 recent custom folders, and recent Photo album IDs. |
| `HeadGestureClassifier.swift` | 474 | `HandsFreeSourceMode` (`.auto`, `.airPodsOnly`, `.cameraOnly`), `ActiveTrackingSource` (`.none`, `.airPods`, `.camera`), `HeadPoseSample`, `HeadGestureEvent`, `HeadGestureSensitivity`, `HeadPoseStatus`, `HeadGestureClassifierOutput`, `HeadGestureClassifier`. |
| `UnifiedHeadPoseService.swift` | 826 | `UnifiedHeadPoseService` (`@MainActor @Observable`). Integrates `CMHeadphoneMotionManager` + `CMHeadphoneMotionManagerDelegate` (`startingPose` + `CMAttitude.multiply(byInverseOf:)`) AND front-camera `AVCaptureSession` + `Vision` (`VNDetectFaceRectanglesRequest`), with `nonisolated` helpers `resolveActiveSource(mode:airPodsConnected:airPodsAvailable:)` and `relativeAngles(current:reference:)`. |

### ViewModel (`Slipeme/ViewModels/`)
| File | Lines | Key Symbols |
|---|---|---|
| `iOSDeckViewModel.swift` | 920 | `PhotoAlbumSummary`, `iOSDeckViewModel` (`@MainActor @Observable`). Manages `sourceKind`, `activeFilter`, `filteredDeck`, `stagedForTrash`, `keptItems`, `skippedItems`, `movedItems`, full reversible `undo()` stack, `commitTrash()` (`PHAssetChangeRequest.deleteAssets` / `FileManager.trashItem`), `keepPairedFolderAndStageArchive(_:)`, `moveFileItem(_:to:)`, `addPhotoItem(_:toAlbumID:)`, and `createAlbumAndAddPhotoItem(_:albumTitle:)`, with `nonisolated` `Task.detached` PhotoKit mutation helpers. |

### Views (`Slipeme/Views/`)
| File | Lines | Key Symbols |
|---|---|---|
| `ContentView.swift` | 651 | Root studio UI: `Photos`/`Files` switcher, `HandsFreeToolbarControl`, Trash Queue pill + reclaim meter, `iOSDeckFilter` chip bar, Photos permission/Files picker onboarding, completion & filtered-empty states, `scenePhase` + modal pause sync. |
| `SwipeDeckView.swift` | 631 | 3-card spring stack reading `filteredDeck`, progressive coral/emerald tint & `2pt` glowing border, `UIImpactFeedbackGenerator` detents (`±110pt`, `-90pt` up, `+90pt` down -> `QuickSortSheet`), `250ms` nod/shake flash, `HandsFreeDeckBanner`, and action dock. |
| `iOSCardView.swift` | 578 | Renders `PHImageManager` photo previews, Live Photo pills, `"Similar (N)"` badges, `InlinePreviewView` for video/audio/PDF, Directory Folder Peek, `QLThumbnailGenerator`, pairwise archive button, and QuickLook/Share trigger. |
| `InlinePreviewView.swift` | 599 | `InlinePreviewKind`, `InlinePreviewView`, `InlinePhotoVideoPeekView` (`AVPlayer` scrub for Photos & Files audio/video), `PDFKit` page stepper (`< 1 / N >`), automatic player teardown on disappear/card change. |
| `QuickSortSheet.swift` | 304 | `DocumentFolderPicker` (`UIDocumentPickerViewController` for `.folder`) + `QuickSortSheet` (existing/new Photo Album creation or Files destination sorting). |
| `TrashQueueSheet.swift` | 233 | Review staged deletions, reclaimed space summary, per-item Restore, and safe commit to Recently Deleted / Trash. |
| `HandsFreeViews.swift` | 475 | `HandsFreeToolbarControl` (source badge + popover for `HandsFreeSourceMode`, `HeadGestureSensitivity`, `Invert Mapping`) + `HandsFreeDeckBanner` (2D reactive tilt reticle + prompt + status captions). |
| `QuickLookSheet.swift` | 64 | `QLPreviewController` (`UIViewControllerRepresentable`) wrapper for full-screen file inspection. |

### Unit Tests (`SlipemeTests/` — 8 Tests, All Passing)
| File | Lines | Coverage |
|---|---|---|
| `SmartPhotoAndFileTests.swift` | 392 | `PhotoLibraryScanner` clustering/signals, `FilesFolderScanner` duplicates/paired archives/large/stale, `iOSDeckViewModel` filters/swipes/undo/restore/pairwise/collision-safe file moves (4 tests). |
| `AirPodsAndHeadGestureTests.swift` | 164 | `HandsFreeSourceMode` & `UnifiedHeadPoseService.resolveActiveSource`, nod/shake classification, axis isolation, look-away pause, and cooldown suppression (4 tests). |

---

## 3. Conventions & Gotchas
- **Keep `project.yml` authoritative:** Run `xcodegen generate` after adding/moving Swift files.
- **Swift 6 + `PHPhotoLibrary.performChanges` (Critical):** Never call `PHPhotoLibrary.shared().performChanges { ... }` directly inside a `@MainActor`-isolated method or inherited `Task`. In Swift 6, the closure inherits `@MainActor` isolation and crashes with `EXC_BREAKPOINT` / `_dispatch_assert_queue_fail` when PhotoKit runs it on `com.apple.PHPhotoLibrary.transaction.high`. Always wrap PhotoKit fetches + `performChanges` inside `nonisolated` `Task.detached` static helpers (see `deletePhotoAssets`, `addPhotoAsset`, `createPhotoAlbum`, and `removePhotoAsset` in `iOSDeckViewModel.swift`).
- **Privacy keys are mandatory:** Removing `NSMotionUsageDescription` crashes `CMHeadphoneMotionManager` on launch of updates; removing `NSPhotoLibraryUsageDescription` or `NSCameraUsageDescription` crashes `PhotoKit` / `AVCaptureSession`.
- **Physical device deployment:** Select your Personal Team in Xcode (**Signing & Capabilities**) and deploy via `⌘R` or `xcodebuild -destination 'id=<UDID>' -allowProvisioningUpdates build` + `xcrun devicectl device install app` / `process launch`. Live `CMHeadphoneMotionManager` AirPods tracking and `PHPhotoLibrary` deletion are verified on physical iPhone hardware (`iPhone 18 Pro Max`, iOS 27.2.1), while unit tests run on iPhone 16 Pro Simulator.

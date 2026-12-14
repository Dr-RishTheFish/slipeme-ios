# Slipeme-iOS — Changelog

## Latest Update: Mac-Parity Head Gesture Engine, Vision Landmarks, AirPods Gyro Assist & Guided Calibration

### Core Engine & ViewModel (`Slipeme-iOS/Slipeme/Models/`, `Slipeme-iOS/Slipeme/ViewModels/`)
- **`Slipeme-iOS/Slipeme/Models/HeadGestureClassifier.swift`**
  - Ported the Mac Double-Nod (`nodThreshold`: `0.055` / `0.075` / `0.105`, downward-first `dpitch <= -threshold`, `nodProgress: Int`) and tilt-tolerant two-sided Shake (`shakeThreshold`: `0.12` / `0.16` / `0.21`, `minSideExcursion`, `requiredSpan`, `pitchSpan < yawSpan * 0.90`) state machine, plus sustained look-away (`0.92 rad` held `>= 0.40s`) and `isCooldown` (`0.95s` / `1.15s` / `1.35s`).
  - Added `HandsFreeSourceMode`, `ActiveTrackingSource`, `FaceMappingSnapshot`, `PersonalHeadCalibration`, `HeadCalibrationStep`, `customCalibration`, `effectiveNodThreshold` / `effectiveShakeThreshold`, and 3-step guided calibration (`startGuidedCalibration()`, `cancelGuidedCalibration()`, `resetCalibration()`, `recenter()`).
- **`Slipeme-iOS/Slipeme/Models/UnifiedHeadPoseService.swift`**
  - Exposed `nodProgress`, `isReadyForGesture`, `previewSession`, `faceMapping`, `calibrationStep`, `activeCalibration`, `startGuidedCalibration()`, `cancelGuidedCalibration()`, `resetCalibration()`, and `recenterPose()`.
  - Added per-source `UserDefaults` persistence (`"com.slipeme.ios.calibration.camera"`, `"com.slipeme.ios.calibration.airpods"`).
  - Upgraded `CameraCaptureWorker` to `VNDetectFaceLandmarksRequest` (`VNDetectFaceLandmarksRequestRevision3`) computing `FaceMappingSnapshot` and emitting `onSessionChanged`.
  - Upgraded `HeadphoneMotionWorker` (AirPods `CMHeadphoneMotionManager`) with gyro pitch phase-lead assist (`relative.pitch + max(-0.05, min(0.05, motion.rotationRate.x * 0.025))`) and calibration/recenter propagation, plus `nonisolated` `resolveActiveSource(...)` and `relativeAngles(...)`.
- **`Slipeme-iOS/Slipeme/Models/CleanableItem.swift`, `PhotoLibraryScanner.swift`, `FilesFolderScanner.swift`, `iOSSessionStore.swift` & `ViewModels/iOSDeckViewModel.swift`**
  - Full Photos (`PHPhotoLibrary` screenshot, large video >= 50 MB / >= 60s, <= 3.0s rapid-fire similar shot clustering, stale) and security-scoped Files (duplicate copy, paired archive + extracted sibling folder, large >= 100 MB, stale, directory peek) scanning, filtering (`iOSDeckFilter`), pairwise keep+stage, collision-safe file moves, Photo album Quick Sort, reversible `undo()`, and `PHAssetChangeRequest.deleteAssets` / `FileManager.trashItem` staging.

### iOS 18 Studio UI (`Slipeme-iOS/Slipeme/Views/`)
- **`Slipeme-iOS/Slipeme/Views/ContentView.swift`**
  - Added `.topTrailing` placement of `CameraFaceMappingOverlayCard` below the header/filter bar, presented `HandsFreeCalibrationCard` when `headPoseService.calibrationStep != .idle`, injected `.environment(headPoseService)` on `mainStage`, and updated `shouldPauseHandsFree` to allow calibration when `filteredDeck.isEmpty`.
- **`Slipeme-iOS/Slipeme/Views/HandsFreeViews.swift`**
  - Updated `HandsFreeToolbarControl` with semantic `readyBlue` / `warningAmber` / `errorCoral` status dots and **Calibration** controls (`Calibrate…`, `Recenter`, `Reset`) + **Tracking Source** (`Auto`, `AirPods`, `Camera`) in its popover.
  - Updated `HandsFreeDeckBanner` with `"Double-Nod Yes · Shake No"` / inverted copy, `Ready` / `Wait…` / `Nod 1/2` status indicator, and 1-tap inline `Calibrate` button.
  - Added portrait `3:4` (`96x128`) `CameraFaceMappingOverlayCard` (`AVCaptureVideoPreviewLayer` with `.resizeAspect`, mirrored front camera, live `Canvas` face box & eye/nose landmarks, `READY`/`WAIT…`/`NOD 1/2` pill, collapse toggle, and `scope` Calibrate button) and 3-step `HandsFreeCalibrationCard`.
- **`Slipeme-iOS/Slipeme/Views/SwipeDeckView.swift`, `iOSCardView.swift`, `InlinePreviewView.swift`, `QuickSortSheet.swift`, `TrashQueueSheet.swift`, `QuickLookSheet.swift`**
  - Touch spring deck (`filteredDeck`), progressive coral/emerald tint + border, `UIImpactFeedbackGenerator` threshold haptics, `250ms` nod/shake preview flash, `PHImageManager` + `AVPlayer` + `PDFKit` inline previews, Quick Sort, Trash Queue, and `QLPreviewController` QuickLook.

### Packaging & Tests (`Slipeme-iOS/project.yml`, `Slipeme-iOS/SlipemeTests/`)
- **`Slipeme-iOS/SlipemeTests/SmartPhotoAndFileTests.swift`**: 4 Swift Testing tests covering `PhotoLibraryScanner.analyzePhotoEntries`, `FilesFolderScanner.analyzeFileEntries`, `iOSDeckViewModel` filtering/swipes/undo/restore, pairwise archive keep+stage + `undo()`, and collision-safe `moveFileItem` + `undo()`.
- **`Slipeme-iOS/SlipemeTests/AirPodsAndHeadGestureTests.swift`**: 6 Swift Testing tests covering `UnifiedHeadPoseService.resolveActiveSource`, Double-Nod/Shake presets, downward-first Double-Nod & chin-up rejection, off-center/tilted shake vs glance/diagonal rejection, sustained look-away & cooldown, and 3-step guided calibration (`startGuidedCalibration()`, threshold override, swipe suppression, cancel/reset).
- **Verification**:
  - `xcodebuild test` (`iPhone 16 Pro` Simulator): **10/10 tests across 2 suites passed** (`Slipeme-iOS AirPods & Head Gesture Tests` 6/6, `Slipeme-iOS Smart Photo & File Scanner + ViewModel Tests` 4/4) in `0.096s`.
  - Device Build & Install (`xcodebuild -destination 'id=00008160-001C43D42130000A' ... -allowProvisioningUpdates build` + `xcrun devicectl device install app`): `** BUILD SUCCEEDED **`, installed `com.slipeme.ios` onto `Dr.RishTheFish`; `devicectl device process launch` reported device locked (`Locked`), and Simulator `iPhone 16 Pro` launch succeeded cleanly (`PID 43003`).

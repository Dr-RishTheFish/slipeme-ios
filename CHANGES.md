# Slipeme-iOS — Changelog

## v2.0.0 (Build 2) — Gesture-Gated Calibration, Calmer Sensitivity & Mac Parity

### Core Engine & ViewModel (`Slipeme-iOS/Slipeme/Models/`, `Slipeme-iOS/Slipeme/ViewModels/`)
- **`Slipeme-iOS/Slipeme/Models/HeadGestureClassifier.swift`**
  - **Calmer Sensitivity Presets (~20% calmer) & Cooldowns**:
    - `.responsive`: `nodThreshold = 0.070`, `shakeThreshold = 0.14`, `cooldown = 1.00s`
    - `.balanced`: `nodThreshold = 0.095`, `shakeThreshold = 0.18`, `cooldown = 1.25s`
    - `.deliberate`: `nodThreshold = 0.130`, `shakeThreshold = 0.24`, `cooldown = 1.45s`
  - **Gesture-Gated 3-Step Calibration**:
    - Step 1 (`.neutral`): collects `0.80s` neutral baseline.
    - Step 2 (`.nod`): waits indefinitely until 2 real chin dips (`>= 0.050` entry with rebound, `> 0.90s` look-down timeout requiring neutral reset, `progress = Double(dipsCompleted) / 2.0`).
    - Step 3 (`.shake`): waits indefinitely until a full two-sided swing (`>= 0.08` each side of `anchorYaw`, `>= 0.18` span + `0.25s` settle or `<= 0.07` return near `anchorYaw`, `progress: 0.0 -> 0.45 -> 0.85 -> .completed`).
    - Calibrated floor/ceiling clamping: `nodThreshold = min(0.16, max(0.065, nodPeak * 0.65))`, `shakeThreshold = min(0.26, max(0.11, peakSpan * 0.38))`.
  - Includes Double-Nod downward-first detection, tilt-tolerant Shake, sustained look-away (`0.92 rad` held `>= 0.40s`), `FaceMappingSnapshot`, `PersonalHeadCalibration`, `HeadCalibrationStep`, `HandsFreeSourceMode`, and `ActiveTrackingSource`.
- **`Slipeme-iOS/Slipeme/Models/UnifiedHeadPoseService.swift`**
  - Updated `setPaused(_:)`, `startGuidedCalibration()`, `startAirPodsPipeline()`, and `startCameraWorker()` so active `calibrationStep` and `customCalibration` are preserved across pause/unpause for both Camera (`VNDetectFaceLandmarksRequestRevision3`) and AirPods (`CMHeadphoneMotionManager` with gyro pitch phase-lead assist).
  - Persists `PersonalHeadCalibration` per source (`"com.slipeme.ios.calibration.camera"`, `"com.slipeme.ios.calibration.airpods"`).
- **`Slipeme-iOS/Slipeme/Models/CleanableItem.swift`, `PhotoLibraryScanner.swift`, `FilesFolderScanner.swift`, `iOSSessionStore.swift` & `ViewModels/iOSDeckViewModel.swift`**
  - Unified Photos (`PHPhotoLibrary`) and security-scoped Files triage, clustering, filtering, pairwise archive keep+stage, collision-safe file moves, Photo album Quick Sort, reversible `undo()`, and Trash/Recently Deleted staging.

### iOS 18 Studio UI (`Slipeme-iOS/Slipeme/Views/`)
- **`Slipeme-iOS/Slipeme/Views/HandsFreeViews.swift`**
  - Updated `HandsFreeToolbarControl.sensitivitySubtitle(for:)` to match Mac (`"Subtle double-nod (~4.5°) · ~8° shake"`, `"Natural double-nod (~6°) · ~11° shake"`, `"Intentional double-nod (~8°) · ~14° shake"`).
  - Updated `HandsFreeCalibrationCard` real-time status prompts (`"1 of 2 nods detected — dip once more!"`, `"Great! Now swing the other way"`, `"Got it — centering…"`) and kept threshold summary + `"Redo"` / `"Done"` controls.
  - Includes `CameraFaceMappingOverlayCard` (`3:4` `96x128` mirrored `AVCaptureVideoPreviewLayer` + live Vision landmarks + `READY`/`WAIT…`/`NOD 1/2` pill) and `HandsFreeDeckBanner`.
- **`Slipeme-iOS/Slipeme/Views/ContentView.swift`**
  - Placed `CameraFaceMappingOverlayCard` at `.topTrailing`, presented `HandsFreeCalibrationCard` when `calibrationStep != .idle`, and updated `shouldPauseHandsFree` to allow calibration when `filteredDeck.isEmpty`.

### Packaging & Tests (`Slipeme-iOS/project.yml`, `Slipeme-iOS/SlipemeTests/`)
- **`Slipeme-iOS/project.yml`**: Set `MARKETING_VERSION: "2.0.0"`, `CURRENT_PROJECT_VERSION: "2"`.
- **`Slipeme-iOS/SlipemeTests/AirPodsAndHeadGestureTests.swift`**: Updated for v2.0.0 thresholds/cooldowns, 4.0s indefinite wait checks during `.nod` and `.shake`, calibrated floor clamping (`>= 0.065` nod, `>= 0.11` shake), and `UnifiedHeadPoseService.resolveActiveSource(...)`.
- **`Slipeme-iOS/SlipemeTests/SmartPhotoAndFileTests.swift`**: Covers Photo/File scanning, filtering, swipe/undo/restore, pairwise archive keep+stage, and collision-safe moves.
- **Verification**:
  - `xcodebuild test` (`iPhone 16 Pro` Simulator): **10/10 tests across 2 suites passed** (`Slipeme-iOS AirPods & Head Gesture Tests` 6/6, `Slipeme-iOS Smart Photo & File Scanner + ViewModel Tests` 4/4) in `0.098s`.
  - Simulator Launch (`iPhone 16 Pro` `C22BC42D-7EEA-4254-8E8E-BAA254C90909`): `** BUILD SUCCEEDED **`, installed and launched cleanly (`com.slipeme.ios: 91963`).
  - Signed Device Build (`generic/platform=iOS`, `-allowProvisioningUpdates DEVELOPMENT_TEAM=L3ZM5X4NF8 CODE_SIGN_STYLE=Automatic`): `** BUILD SUCCEEDED **` (`CFBundleShortVersionString = "2.0.0"`, `CFBundleVersion = "2"`); physical iPhone `Dr.RishTheFish` (`00008160-001C43D42130000A`) was `unavailable` (disconnected) during v2.0.0 deployment.

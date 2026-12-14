import SwiftUI
import UIKit

struct SwipeDeckView: View {
    @Bindable var viewModel: iOSDeckViewModel
    var headPoseService: UnifiedHeadPoseService

    @State private var dragOffset: CGSize = .zero
    @State private var isExiting = false
    @State private var isAnimatingSwipe = false
    @State private var hasCrossedSwipeThreshold = false
    @State private var gestureFlash: GesturePreviewFlash?
    @State private var gestureTask: Task<Void, Never>?
    @State private var quickSortTargetItem: CleanableItem?
    @State private var quickLookItem: QuickLookTarget?
    @State private var hapticGenerator = UIImpactFeedbackGenerator(style: .medium)

    private enum SwipeDirection {
        case left
        case right
        case up
    }

    private struct GesturePreviewFlash: Equatable {
        let itemID: CleanableItem.ID
        let direction: SwipeDirection
        let title: String
        let systemImage: String
    }

    private struct QuickLookTarget: Identifiable {
        let id: String
        let url: URL
        let title: String
    }

    private let removeColor = Color(red: 0.90, green: 0.29, blue: 0.27)
    private let keepColor = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let sortColor = Color.accentColor
    private let skipColor = Color.secondary

    private var visibleCards: [CleanableItem] {
        Array(viewModel.filteredDeck.prefix(3))
    }

    private var topItem: CleanableItem? {
        viewModel.filteredDeck.first
    }

    private var isInteractionLocked: Bool {
        isAnimatingSwipe || gestureFlash != nil
    }

    private var isUpwardDominant: Bool {
        Self.isUpwardDominant(for: dragOffset)
    }

    private var isDownwardDominant: Bool {
        Self.isDownwardDominant(for: dragOffset)
    }

    private var dragProgress: CGFloat {
        let horizontal = abs(dragOffset.width) / 110.0
        let upward = isUpwardDominant ? abs(dragOffset.height) / 90.0 : 0
        let downward = isDownwardDominant ? abs(dragOffset.height) / 90.0 : 0
        return min(1.0, max(horizontal, max(upward, downward)))
    }

    private var horizontalRatio: Double {
        guard !isUpwardDominant && !isDownwardDominant else { return 0 }
        return min(1.0, max(0.0, Double(abs(dragOffset.width) - 12) / 98.0))
    }

    var body: some View {
        GeometryReader { proxy in
            let cardWidth = min(390, max(280, proxy.size.width - 34))
            let reservedHeight: CGFloat = headPoseService.isEnabled ? 172 : 118
            let cardHeight = min(476, max(320, proxy.size.height - reservedHeight))

            VStack(spacing: headPoseService.isEnabled ? 10 : 14) {
                if headPoseService.isEnabled {
                    HandsFreeDeckBanner(
                        status: headPoseService.status,
                        liveTilt: headPoseService.liveTilt,
                        invertMapping: headPoseService.invertMapping,
                        isPaused: headPoseService.isPaused,
                        activeSource: headPoseService.activeSource
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                deckStack(cardWidth: cardWidth, cardHeight: cardHeight)
                    .frame(width: cardWidth, height: cardHeight + 18, alignment: .top)

                actionBar
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .animation(.easeOut(duration: 0.18), value: headPoseService.isEnabled)
        }
        .sheet(isPresented: $viewModel.showQuickSortSheet, onDismiss: {
            quickSortTargetItem = nil
        }) {
            if let target = quickSortTargetItem ?? topItem {
                QuickSortSheet(viewModel: viewModel, item: target)
                    .presentationDetents([.medium, .large])
            }
        }
        .sheet(item: $quickLookItem) { target in
            QuickLookSheet(url: target.url, title: target.title)
        }
        .onAppear {
            hapticGenerator.prepare()
            headPoseService.onGesture = { gesture in
                handleHeadGesture(gesture)
            }
        }
        .onDisappear {
            gestureTask?.cancel()
            gestureTask = nil
            gestureFlash = nil
            hasCrossedSwipeThreshold = false
            headPoseService.onGesture = nil
        }
        .onChange(of: viewModel.showQuickSortSheet) { _, isPresented in
            if !isPresented {
                quickSortTargetItem = nil
            }
        }
        .onChange(of: viewModel.filteredDeck.first?.id) { _, newID in
            if let flash = gestureFlash, flash.itemID != newID {
                gestureTask?.cancel()
                gestureTask = nil
                gestureFlash = nil
            }
            if !isAnimatingSwipe {
                dragOffset = .zero
                hasCrossedSwipeThreshold = false
            }
        }
    }

    private func deckStack(cardWidth: CGFloat, cardHeight: CGFloat) -> some View {
        ZStack(alignment: .top) {
            ForEach(Array(visibleCards.enumerated().reversed()), id: \.element.id) { index, item in
                let isTop = index == 0
                let cardScale = scaleForCard(at: index)
                let cardOffsetY = verticalOffsetForCard(at: index)
                let cardOpacity = isTop ? (isExiting ? 0.0 : 1.0) : opacityForCard(at: index)

                iOSCardView(
                    item: item,
                    cardWidth: cardWidth,
                    cardHeight: cardHeight,
                    onQuickLook: item.url.map { url in
                        {
                            quickLookItem = QuickLookTarget(id: item.id, url: url, title: item.title)
                        }
                    },
                    onKeepPairedFolderAndStageArchive: item.pairedFolderName != nil ? {
                        performPairwiseArchiveStage(item: item)
                    } : nil
                )
                .overlay {
                    if isTop {
                        progressiveTintOverlay
                        directionalStampOverlay
                        if let flash = gestureFlash, flash.itemID == item.id {
                            gestureFlashOverlay(flash)
                        }
                    }
                }
                .shadow(
                    color: .black.opacity(isTop ? 0.14 : 0.08),
                    radius: isTop ? 18 : 9,
                    x: 0,
                    y: isTop ? 8 : 4
                )
                .scaleEffect(cardScale, anchor: .bottom)
                .offset(
                    x: isTop ? dragOffset.width : 0,
                    y: isTop ? dragOffset.height : cardOffsetY
                )
                .rotationEffect(isTop ? rotationAngle : .zero, anchor: .bottom)
                .opacity(cardOpacity)
                .allowsHitTesting(isTop && !isInteractionLocked)
                .gesture(isTop ? cardDragGesture(for: item) : nil)
                .zIndex(Double(visibleCards.count - index))
            }
        }
    }

    @ViewBuilder
    private var progressiveTintOverlay: some View {
        if gestureFlash == nil && horizontalRatio > 0 {
            let tintColor = dragOffset.width < -12 ? removeColor : keepColor
            cardTintWashOverlay(color: tintColor, ratio: horizontalRatio)
        }
    }

    @ViewBuilder
    private var directionalStampOverlay: some View {
        ZStack {
            if !isUpwardDominant && !isDownwardDominant && dragOffset.width < -16 {
                let strength = min(1.0, Double((abs(dragOffset.width) - 16) / 94))
                stampPill(
                    title: "REMOVE",
                    systemImage: "trash",
                    color: removeColor
                )
                .rotationEffect(.degrees(7))
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(18)
            } else if !isUpwardDominant && !isDownwardDominant && dragOffset.width > 16 {
                let strength = min(1.0, Double((dragOffset.width - 16) / 94))
                stampPill(
                    title: "KEEP",
                    systemImage: "checkmark",
                    color: keepColor
                )
                .rotationEffect(.degrees(-7))
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(18)
            } else if isUpwardDominant {
                let strength = min(1.0, Double((abs(dragOffset.height) - 18) / 72))
                stampPill(
                    title: "SKIP",
                    systemImage: "arrow.up",
                    color: skipColor
                )
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 20)
            } else if isDownwardDominant {
                let strength = min(1.0, Double((dragOffset.height - 18) / 72))
                stampPill(
                    title: "SORT",
                    systemImage: "folder.badge.plus",
                    color: sortColor
                )
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 18)
            }
        }
        .allowsHitTesting(false)
    }

    private func cardTintWashOverlay(color: Color, ratio: Double) -> some View {
        let clampedRatio = min(1.0, max(0.0, ratio))
        let cardShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            cardShape
                .fill(color.opacity(0.28 * clampedRatio))

            cardShape
                .strokeBorder(color.opacity(0.75 * clampedRatio), lineWidth: 2)
                .shadow(color: color.opacity(0.45 * clampedRatio), radius: 10)
        }
        .allowsHitTesting(false)
    }

    private func stampPill(title: String, systemImage: String, color: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThickMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(color.opacity(0.65), lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
    }

    private func gestureFlashOverlay(_ flash: GesturePreviewFlash) -> some View {
        let flashColor = flash.direction == .left ? removeColor : keepColor
        return cardTintWashOverlay(color: flashColor, ratio: 1.0)
            .overlay(alignment: flash.direction == .left ? .topTrailing : .topLeading) {
                stampPill(title: flash.title, systemImage: flash.systemImage, color: flashColor)
                    .rotationEffect(.degrees(flash.direction == .left ? 7 : -7))
                    .padding(18)
            }
            .transition(.opacity)
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            DeckThumbButton(
                systemImage: "arrow.uturn.backward",
                tint: .secondary,
                size: 40,
                isDisabled: !viewModel.canUndo || isInteractionLocked
            ) {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    viewModel.undo()
                }
            }

            DeckThumbButton(
                systemImage: "xmark",
                tint: removeColor,
                size: 52,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    performSwipe(.left, item: topItem)
                }
            }

            DeckThumbButton(
                systemImage: topItem?.sourceKind == .photos ? "rectangle.stack.badge.plus" : "folder.badge.plus",
                tint: sortColor,
                size: 42,
                isActive: viewModel.showQuickSortSheet,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    openQuickSortSheet(for: topItem)
                }
            }

            if let topURL = topItem?.url, let currentTop = topItem {
                DeckThumbButton(
                    systemImage: "eye",
                    tint: .secondary,
                    size: 42,
                    isDisabled: isInteractionLocked
                ) {
                    quickLookItem = QuickLookTarget(id: currentTop.id, url: topURL, title: currentTop.title)
                }
            } else {
                DeckThumbButton(
                    systemImage: "arrow.up",
                    tint: .secondary,
                    size: 42,
                    isDisabled: topItem == nil || isInteractionLocked
                ) {
                    if let topItem {
                        performSwipe(.up, item: topItem)
                    }
                }
            }

            DeckThumbButton(
                systemImage: "checkmark",
                tint: keepColor,
                size: 52,
                isDisabled: topItem == nil || isInteractionLocked
            ) {
                if let topItem {
                    performSwipe(.right, item: topItem)
                }
            }
        }
    }

    private var rotationAngle: Angle {
        let clamped = max(-8.0, min(8.0, Double(dragOffset.width / 150.0) * 8.0))
        return .degrees(clamped)
    }

    private func scaleForCard(at index: Int) -> CGFloat {
        switch index {
        case 0:
            return 1.0
        case 1:
            return 0.96 + (0.04 * dragProgress)
        default:
            return 0.92 + (0.04 * dragProgress)
        }
    }

    private func verticalOffsetForCard(at index: Int) -> CGFloat {
        switch index {
        case 0:
            return 0
        case 1:
            return 10 - (10 * dragProgress)
        default:
            return 20 - (10 * dragProgress)
        }
    }

    private func opacityForCard(at index: Int) -> Double {
        switch index {
        case 0:
            return 1.0
        case 1:
            return 0.95 + (0.05 * Double(dragProgress))
        default:
            return 0.86 + (0.09 * Double(dragProgress))
        }
    }

    private func cardDragGesture(for item: CleanableItem) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !isInteractionLocked else { return }
                if dragOffset == .zero {
                    hapticGenerator.prepare()
                }
                dragOffset = value.translation
                updateThresholdHaptic(for: value.translation)
            }
            .onEnded { value in
                guard !isInteractionLocked else { return }
                let translation = value.translation

                if translation.width <= -110 {
                    performSwipe(.left, item: item)
                } else if translation.width >= 110 {
                    performSwipe(.right, item: item)
                } else if translation.height <= -90 && abs(translation.height) > abs(translation.width) {
                    performSwipe(.up, item: item)
                } else if translation.height >= 90 && abs(translation.height) > abs(translation.width) {
                    snapBackToZero()
                    openQuickSortSheet(for: item)
                } else {
                    snapBackToZero()
                }
            }
    }

    private func handleHeadGesture(_ gesture: HeadGestureEvent) {
        guard headPoseService.isEnabled,
              !headPoseService.isPaused,
              !isInteractionLocked,
              !viewModel.showTrashQueue,
              !viewModel.showQuickSortSheet,
              !viewModel.isScanning,
              !viewModel.isCommittingTrash,
              let currentTop = viewModel.filteredDeck.first else {
            return
        }

        let invert = headPoseService.invertMapping
        let direction: SwipeDirection
        let title: String
        let systemImage: String

        switch gesture {
        case .nodYes:
            if invert {
                direction = .right
                title = "NOD: KEEP"
                systemImage = "checkmark"
            } else {
                direction = .left
                title = "NOD: REMOVE"
                systemImage = "trash"
            }
        case .shakeNo:
            if invert {
                direction = .left
                title = "SHAKE: REMOVE"
                systemImage = "trash"
            } else {
                direction = .right
                title = "SHAKE: KEEP"
                systemImage = "checkmark"
            }
        }

        hapticGenerator.impactOccurred(intensity: 0.8)
        withAnimation(.easeOut(duration: 0.10)) {
            gestureFlash = GesturePreviewFlash(
                itemID: currentTop.id,
                direction: direction,
                title: title,
                systemImage: systemImage
            )
        }

        gestureTask?.cancel()
        gestureTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else {
                gestureFlash = nil
                return
            }

            let flashDirection = gestureFlash?.direction ?? direction
            gestureFlash = nil

            guard viewModel.filteredDeck.first?.id == currentTop.id,
                  !viewModel.showTrashQueue,
                  !viewModel.showQuickSortSheet,
                  !viewModel.isScanning,
                  !viewModel.isCommittingTrash else {
                return
            }

            performSwipe(flashDirection, item: currentTop)
        }
    }

    private func performSwipe(_ direction: SwipeDirection, item: CleanableItem) {
        animateCardExit(direction: direction, item: item) {
            switch direction {
            case .left:
                viewModel.swipeLeft(item)
            case .right:
                viewModel.swipeRight(item)
            case .up:
                viewModel.swipeUp(item)
            }
        }
    }

    private func performPairwiseArchiveStage(item: CleanableItem) {
        animateCardExit(direction: .left, item: item) {
            viewModel.keepPairedFolderAndStageArchive(item)
        }
    }

    private func animateCardExit(
        direction: SwipeDirection,
        item: CleanableItem,
        commit: @escaping @MainActor () -> Void
    ) {
        guard !isInteractionLocked, viewModel.filteredDeck.first?.id == item.id else { return }
        isAnimatingSwipe = true
        hasCrossedSwipeThreshold = false

        let targetOffset: CGSize = switch direction {
        case .left:
            CGSize(width: -480, height: 28)
        case .right:
            CGSize(width: 480, height: 28)
        case .up:
            CGSize(width: 0, height: -520)
        }

        withAnimation(.easeOut(duration: 0.16)) {
            dragOffset = targetOffset
            isExiting = true
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            dragOffset = .zero
            isExiting = false

            if viewModel.filteredDeck.first?.id == item.id {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    commit()
                }
            }
            isAnimatingSwipe = false
        }
    }

    private func snapBackToZero() {
        hasCrossedSwipeThreshold = false
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            dragOffset = .zero
        }
    }

    private func openQuickSortSheet(for item: CleanableItem) {
        quickSortTargetItem = item
        viewModel.lastError = nil
        viewModel.showQuickSortSheet = true
    }

    private func updateThresholdHaptic(for offset: CGSize) {
        guard !isAnimatingSwipe else { return }

        let crossedHorizontal = abs(offset.width) >= 110
        let crossedUpward = Self.isUpwardDominant(for: offset) && offset.height <= -90
        let crossedDownward = Self.isDownwardDominant(for: offset) && offset.height >= 90
        let isPastThreshold = crossedHorizontal || crossedUpward || crossedDownward

        if isPastThreshold && !hasCrossedSwipeThreshold {
            hasCrossedSwipeThreshold = true
            hapticGenerator.impactOccurred(intensity: 0.9)
        } else if !isPastThreshold && hasCrossedSwipeThreshold {
            hasCrossedSwipeThreshold = false
        }
    }

    private static func isUpwardDominant(for offset: CGSize) -> Bool {
        offset.height < -18
            && abs(offset.height) > abs(offset.width) * 1.15
            && abs(offset.width) < 110
    }

    private static func isDownwardDominant(for offset: CGSize) -> Bool {
        offset.height > 18
            && abs(offset.height) > abs(offset.width) * 1.15
            && abs(offset.width) < 110
    }
}

private struct DeckThumbButton: View {
    let systemImage: String
    let tint: Color
    let size: CGFloat
    var isActive: Bool = false
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(isActive ? tint : (isDisabled ? tint.opacity(0.35) : tint))
                .frame(width: size, height: size)
                .background(
                    isActive ? AnyShapeStyle(tint.opacity(0.14)) : AnyShapeStyle(.regularMaterial),
                    in: Circle()
                )
                .overlay {
                    Circle()
                        .strokeBorder(
                            isActive ? tint.opacity(0.35) : Color.primary.opacity(0.10),
                            lineWidth: 1
                        )
                }
                .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
    }
}

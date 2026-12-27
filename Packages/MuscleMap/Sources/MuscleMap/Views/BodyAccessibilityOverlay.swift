//
//  BodyAccessibilityOverlay.swift
//  MuscleMap
//
//  Created by Melih Colpan on 2026-02-10.
//  Copyright © 2026 Melih Colpan. All rights reserved.
//  Licensed under the MIT License.
//

import SwiftUI

/// An invisible overlay that exposes each visible muscle as an accessibility element for VoiceOver.
struct BodyAccessibilityOverlay: View {

    let gender: BodyGender
    let side: BodySide
    let highlights: [Muscle: MuscleHighlight]
    let style: BodyViewStyle
    let selectedMuscles: Set<Muscle>
    let size: CGSize
    let onMuscleSelected: ((Muscle, MuscleSide) -> Void)?
    let onMuscleLongPressed: ((Muscle, MuscleSide) -> Void)?
    var hideSubGroups: Bool = true

    var body: some View {
        let renderer = BodyRenderer(
            gender: gender,
            side: side,
            highlights: highlights,
            style: style,
            selectedMuscles: selectedMuscles,
            hideSubGroups: hideSubGroups
        )
        let muscles = visibleMuscles(renderer: renderer)

        ZStack {
            ForEach(muscles, id: \.muscle) { item in
                accessibilityElement(for: item)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(NSLocalizedString("accessibility.bodyMap", bundle: .module, comment: ""))
    }

    @ViewBuilder
    private func accessibilityElement(for item: MuscleAccessibilityItem) -> some View {
        let isSelected = selectedMuscles.contains(item.muscle)
        let valueKey = isSelected ? "accessibility.selected" : "accessibility.notSelected"
        let hintKey = onMuscleLongPressed != nil ? "accessibility.hint.longPress" : "accessibility.hint.tap"
        let traits: AccessibilityTraits = isSelected ? [.isButton, .isSelected] : [.isButton]

        Color.clear
            .frame(width: item.rect.width, height: item.rect.height)
            .position(x: item.rect.midX, y: item.rect.midY)
            .accessibilityElement()
            .accessibilityLabel(item.muscle.displayName)
            .accessibilityValue(NSLocalizedString(valueKey, bundle: .module, comment: ""))
            .accessibilityHint(NSLocalizedString(hintKey, bundle: .module, comment: ""))
            .accessibilityAddTraits(traits)
            .accessibilityAction(.default) {
                onMuscleSelected?(item.muscle, .both)
            }
            .accessibilityAction(named: Text(NSLocalizedString("accessibility.hint.longPress", bundle: .module, comment: ""))) {
                onMuscleLongPressed?(item.muscle, .both)
            }
    }

    // MARK: - Private

    /// The items depend on the body's geometry alone, so they are kept per figure and size: building them
    /// parses every muscle's outline, and the overlay is rebuilt on every render of the map around it.
    private struct ItemsKey: Hashable {
        let gender: BodyGender; let side: BodySide; let width: CGFloat; let height: CGFloat; let hideSubGroups: Bool
    }
    @MainActor private static var itemsMemo: [ItemsKey: [MuscleAccessibilityItem]] = [:]

    /// Returns visible muscles sorted top-to-bottom for natural VoiceOver traversal.
    /// Excludes cosmetic parts (e.g., head).
    @MainActor
    private func visibleMuscles(renderer: BodyRenderer) -> [MuscleAccessibilityItem] {
        let key = ItemsKey(gender: gender, side: side, width: size.width, height: size.height,
                           hideSubGroups: hideSubGroups)
        if let known = Self.itemsMemo[key] { return known }
        let items = buildVisibleMuscles(renderer: renderer)
        if Self.itemsMemo.count > 32 { Self.itemsMemo.removeAll() }
        Self.itemsMemo[key] = items
        return items
    }

    private func buildVisibleMuscles(renderer: BodyRenderer) -> [MuscleAccessibilityItem] {
        let bodyParts = BodyPathProvider.paths(gender: gender, side: side)
        var seen = Set<Muscle>()
        var items: [MuscleAccessibilityItem] = []

        for bodyPart in bodyParts {
            guard let muscle = bodyPart.slug.muscle,
                  !muscle.isCosmeticPart,
                  !seen.contains(muscle) else { continue }
            if hideSubGroups && muscle.isSubGroup && !muscle.isAlwaysVisibleSubGroup { continue }
            seen.insert(muscle)

            if let rect = renderer.boundingRect(for: muscle, in: size), !rect.isEmpty {
                items.append(MuscleAccessibilityItem(muscle: muscle, rect: rect))
            }
        }

        // Sort top-to-bottom (by minY) for anatomical VoiceOver traversal
        items.sort { $0.rect.minY < $1.rect.minY }
        return items
    }
}

/// A muscle with its bounding rect for accessibility layout.
fileprivate struct MuscleAccessibilityItem {
    let muscle: Muscle
    let rect: CGRect
}

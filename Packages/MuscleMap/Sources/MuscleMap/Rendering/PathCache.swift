//
//  PathCache.swift
//  MuscleMap
//
//  Created by Melih Colpan on 2026-02-09.
//  Copyright © 2026 Melih Colpan. All rights reserved.
//  Licensed under the MIT License.
//

import SwiftUI

final class PathCache: @unchecked Sendable {

    static let shared = PathCache()

    private struct Key: Hashable {
        let svgPath: String; let scale: CGFloat; let offsetX: CGFloat; let offsetY: CGFloat
    }
    private var cache: [Key: Path] = [:]
    private let lock = NSLock()
    /// A few sizes of both figures; past it the cache starts over rather than growing with every size seen.
    private let limit = 6_000

    func path(
        for svgPath: String,
        scale: CGFloat,
        offsetX: CGFloat,
        offsetY: CGFloat
    ) -> Path {
        let key = Key(svgPath: svgPath, scale: scale, offsetX: offsetX, offsetY: offsetY)

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let built = PathBuilder.buildPath(from: svgPath, scale: scale, offsetX: offsetX, offsetY: offsetY)

        lock.lock()
        if cache.count >= limit { cache.removeAll(keepingCapacity: true) }
        cache[key] = built
        lock.unlock()

        return built
    }

    func invalidate() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }
}

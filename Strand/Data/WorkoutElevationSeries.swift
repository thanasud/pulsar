import Foundation
import StrandAnalytics

/// A recorded route's heights (`RouteElevationSeries`, shared with Android), from the points the iPhone stores.
typealias WorkoutElevationSeries = RouteElevationSeries

extension RouteElevationSeries {
    static func make(points: [WorkoutRoutePoint]) -> RouteElevationSeries? {
        // Active time counts from the first point with a usable height, for a route stored without its own.
        let usesBarometer = points.contains { $0.baroAltitudeM != nil }
        guard let firstMs = points.first(where: { (usesBarometer ? $0.baroAltitudeM : $0.altitudeM)?.isFinite == true })?.tMs
        else { return nil }
        return make(samples: points.map {
            Sample(lat: $0.lat, lon: $0.lon, activeSeconds: $0.activeSeconds ?? Double($0.tMs - firstMs) / 1000,
                   segment: $0.segment ?? 0, altitudeM: $0.altitudeM, baroM: $0.baroAltitudeM)
        })
    }
}

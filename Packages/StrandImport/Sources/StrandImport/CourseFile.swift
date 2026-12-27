import Foundation

/// A course from a GPX file: the points in order with their height, whether the file is a recorded track or a planned
/// route. A plan has no times, which the activity import needs and a course does not.
public struct CourseFile: Sendable, Equatable {
    public struct Point: Sendable, Equatable {
        public var lat: Double
        public var lon: Double
        public var elevationM: Double?
    }

    public var points: [Point]

    /// nil when the file is not a GPX file with at least two places in it.
    public static func read(_ data: Data) -> CourseFile? {
        guard data.count <= ActivityFileImporter.maxBytes else { return nil }
        let points = GpxParser.places(data: data)
        return points.count >= 2 ? CourseFile(points: points) : nil
    }
}

import Foundation
import GRDB

extension WhoopStore {
    /// The starts of the `bucketSeconds` stretches in which the strap stored motion. Motion rows only ever come from the
    /// strap's stored history, so a stretch without one was not recorded, or has not been handed over yet.
    public nonisolated func motionBucketStarts(deviceId: String, from: Int, to: Int, bucketSeconds: Int) async throws -> [Int] {
        let bucket = max(1, bucketSeconds)
        return try await asyncRead { db in
            try Int.fetchAll(db, sql: """
                SELECT DISTINCT (ts / ?) * ? FROM gravitySample WHERE deviceId = ? AND ts >= ? AND ts <= ? ORDER BY 1
                """, arguments: [bucket, bucket, deviceId, from, to])
        }
    }
}

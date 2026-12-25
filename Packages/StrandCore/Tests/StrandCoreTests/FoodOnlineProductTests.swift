import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import StrandCore

/// A barcode lookup tells "Open Food Facts does not know it" (nil) from "it could not be asked" (an error).
final class FoodOnlineProductTests: XCTestCase {
    private final class HTTP: URLProtocol, @unchecked Sendable {
        static let lock = NSLock()
        nonisolated(unsafe) static var answer: (status: Int, body: String) = (200, "{}")
        static func set(_ status: Int, _ body: String) { lock.lock(); answer = (status, body); lock.unlock() }
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.lock.lock(); let answer = Self.answer; Self.lock.unlock()
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.status,
                                                                  httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTTP.self]
        return URLSession(configuration: configuration)
    }

    private func lookUp() async throws -> FoodItem? {
        try await FoodOnline.product(barcode: "4006381333931", language: "de", session: session)
    }

    func testAnUnknownBarcodeIsNoProduct() async throws {
        HTTP.set(404, #"{"status":0,"status_verbose":"product not found"}"#)
        let missing = try await lookUp()
        XCTAssertNil(missing)
        HTTP.set(200, #"{"status":0}"#)
        let unknown = try await lookUp()
        XCTAssertNil(unknown)
    }

    func testAServerErrorIsNotAnUnknownBarcode() async {
        HTTP.set(500, "")
        do {
            _ = try await lookUp()
            XCTFail("a server error must be thrown")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
        }
    }

    func testAKnownBarcodeIsTheProduct() async throws {
        HTTP.set(200, #"{"status":1,"product":{"code":"4006381333931","product_name":"Oats","nutriments":{"energy-kcal_100g":370,"proteins_100g":13,"carbohydrates_100g":59,"fat_100g":7}}}"#)
        let found = try await lookUp()
        XCTAssertEqual(found?.name, "Oats")
    }
}

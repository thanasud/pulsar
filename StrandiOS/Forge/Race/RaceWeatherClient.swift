#if os(iOS)
import Foundation
import StrandTraining

// The one place the iPhone asks for weather (G25 to G27). The core says whether anything is due and names the
// addresses: Open-Meteo with a place rounded to about 10 km and dates. No cookie, no cache on disk, no name, no device
// model; without the wearer's yes the core names no address at all.
//
// Analysis migration required: no.

@MainActor
enum RaceWeatherClient {
    private static var running = false

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "NOOP", "Accept-Language": "en"]
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    /// Reads what is due and stores it. True when something was asked, so a page reads itself again.
    @discardableResult
    static func refresh(_ studio: StudioController, repo: Repository) async -> Bool {
        guard !running else { return false }
        running = true
        defer { running = false }
        let jobs = await studio.weatherDue(repo: repo)
        for job in jobs {
            var bodies: [Data?] = []
            for text in job.urls { bodies.append(await body(text)) }
            await studio.keepWeather(bodies, for: job, repo: repo)
        }
        return !jobs.isEmpty
    }

    private static func body(_ text: String) async -> Data? {
        guard let url = URL(string: text), url.scheme == "https",
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
#endif

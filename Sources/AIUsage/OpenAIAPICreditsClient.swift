import AIUsageCore
import Foundation

enum OpenAIAPICreditsClient {
    enum FetchError: Error {
        case http(Int)
        case malformed
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    static func fetchCosts(apiKey: String, period: DateInterval, now: Date) async throws -> [OpenAIAPICredits.CostBucket] {
        let start = Int(period.start.timeIntervalSince1970)
        let end = Int(OpenAIAPICredits.costsQueryEnd(for: period, now: now).timeIntervalSince1970)
        guard start < end else { return [] }
        var url = URLComponents(string: "https://api.openai.com/v1/organization/costs")!
        let query = [
            URLQueryItem(name: "start_time", value: String(start)),
            URLQueryItem(name: "end_time", value: String(end)),
            URLQueryItem(name: "bucket_width", value: "1d"),
            URLQueryItem(name: "limit", value: "32"),
        ]
        var buckets: [OpenAIAPICredits.CostBucket] = []
        var seenCursors: Set<String> = []
        var cursor: String?
        repeat {
            url.queryItems = query + (cursor.map { [URLQueryItem(name: "page", value: $0)] } ?? [])
            var request = URLRequest(url: url.url!, timeoutInterval: 20)
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw FetchError.malformed }
            guard (200..<300).contains(status) else { throw FetchError.http(status) }
            let page = try JSONDecoder().decode(OpenAIAPICredits.CostsPage.self, from: data)
            buckets.append(contentsOf: page.buckets)
            cursor = page.nextPage
            if let cursor, !seenCursors.insert(cursor).inserted {
                throw FetchError.malformed
            }
        } while cursor != nil
        return buckets
    }
}

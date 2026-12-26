import Foundation

/// What a search query points to on X, beyond the videos already loaded.
enum SearchTarget: Equatable, Sendable {
    case post(id: String)
    /// `isExplicit` when written as `@name` or a profile link, as opposed to a word that could be a handle.
    case handle(String, isExplicit: Bool)
    case text

    init(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = query.range(of: #"(?<=/status/)\d+"#, options: .regularExpression) {
            self = .post(id: String(query[match]))
        } else if query.range(of: #"^\d{15,20}$"#, options: .regularExpression) != nil {
            self = .post(id: query)
        } else if let handle = XChannel.parseHandle(query) {
            self = .handle(handle, isExplicit: query.hasPrefix("@") || query.contains("/"))
        } else {
            self = .text
        }
    }
}

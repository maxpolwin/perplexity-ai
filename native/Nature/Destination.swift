import Foundation

/// The two sites the original desktop app offered.
enum Destination: String, CaseIterable, Identifiable {
    case search
    case labs

    var id: String { rawValue }

    var url: URL {
        switch self {
        case .search: URL(string: "https://www.perplexity.ai/")!
        case .labs: URL(string: "https://labs.perplexity.ai/")!
        }
    }

    var title: String {
        switch self {
        case .search: "Perplexity Search"
        case .labs: "Perplexity Labs"
        }
    }

    var host: String { url.host ?? "" }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .labs: "flask"
        }
    }
}

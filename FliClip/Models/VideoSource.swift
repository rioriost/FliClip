import Foundation

enum VideoSource: Identifiable, Hashable {
    case youtube(id: String, title: String)
    case photos(localIdentifier: String, title: String)
    case file(url: URL, title: String)

    var id: String {
        switch self {
        case let .youtube(id, _):
            return "youtube:\(id)"
        case let .photos(localIdentifier, _):
            return "photos:\(localIdentifier)"
        case let .file(url, _):
            return "file:\(url.absoluteString)"
        }
    }

    var title: String {
        switch self {
        case let .youtube(_, title), let .photos(_, title), let .file(_, title):
            return title
        }
    }

    var kindLabel: String {
        switch self {
        case .youtube:
            return "YouTube"
        case .photos:
            return AppText.t(ja: "写真", en: "Photos")
        case .file:
            return AppText.t(ja: "ファイル", en: "Files")
        }
    }
}

extension String {
    var trimmedForFliClip: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

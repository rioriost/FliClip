import Foundation

enum VideoImportState: Equatable {
    case idle
    case loading
    case invalidInput
    case failed
    case empty
    case invalidCount(required: Int, actual: Int)
    case completed(total: Int, selected: Int, replaced: Bool)

    func message(isYouTube: Bool, japanese: Bool) -> String? {
        switch self {
        case .idle:
            return nil
        case .loading:
            if isYouTube {
                return japanese ? "YouTubeリストを取得中..." : "Loading YouTube sources..."
            }
            return japanese ? "写真ライブラリから動画を読み込み中..." : "Loading videos from Photos..."
        case .invalidInput:
            return japanese ? "対応するYouTube URLまたは動画IDを入力してください。" : "Enter a supported YouTube URL or video ID."
        case .failed:
            if isYouTube {
                return japanese ? "YouTubeリストを取得できませんでした。" : "Could not load YouTube sources."
            }
            return japanese ? "動画を読み込めませんでした。もう一度選択してください。" : "Could not import the videos. Please select them again."
        case .empty:
            return japanese ? "動画IDとタイトルを取得できませんでした。" : "No video IDs and titles found."
        case let .invalidCount(required, actual):
            return japanese
                ? "\(required)本の動画を選択してください。現在は\(actual)本です。"
                : "Select \(required) videos. Current selection: \(actual)."
        case let .completed(total, selected, replaced):
            if !isYouTube {
                return japanese ? "\(selected)本の動画を設定しました。" : "Set \(selected) videos."
            }
            if replaced {
                return japanese ? "\(total)件から\(selected)件を設定しました。" : "Set \(selected) of \(total) videos."
            }
            return japanese ? "\(total)件から\(selected)件を追加しました。" : "Added \(selected) of \(total) videos."
        }
    }
}

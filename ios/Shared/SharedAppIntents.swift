import AppIntents
import Foundation

@available(iOS 18.0, *)
struct AutoShrinkOver50MBIntent: AppIntent {
    static var title: LocalizedStringResource = "5MB超えの直前録画を自動で軽くする"
    static var description = IntentDescription("直近5分以内の録画が50MBを超えているときだけ、アプリを開かずに自動で軽くして写真の一番上へ保存します")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await ClipRecStorage.autoShrinkLatestIfNeeded()
        return .result()
    }
}

@available(iOS 18.0, *)
struct StartClipRecIntent: AppIntent {
    static var title: LocalizedStringResource = "直前の録画を5MB以下にする"
    static var description = IntentDescription("アプリを開かずに、直前に撮った画面録画を5MB以下へ軽くして写真の一番上に保存します")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        _ = await ClipRecStorage.compressLatestPhotoVideo()
        return .result()
    }
}

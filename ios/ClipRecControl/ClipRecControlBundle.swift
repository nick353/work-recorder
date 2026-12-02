import SwiftUI
import WidgetKit

@main
struct ClipRecControlBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            ClipRecControlWidget()
        }
    }
}

@available(iOS 18.0, *)
struct ClipRecControlWidget: ControlWidget {
    static let kind = "com.example.cliprec.control.record"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartClipRecIntent()) {
                Label("5MB以下にする", systemImage: "arrow.down.circle.fill")
            }
        }
        .displayName("直前の録画を5MB以下にする")
        .description("アプリを開かずに直前の画面録画を5MB以下へ軽くして写真の一番上に保存します")
    }
}

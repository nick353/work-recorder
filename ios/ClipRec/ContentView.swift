import Photos
import SwiftUI
import UserNotifications

@MainActor
final class ClipRecViewModel: ObservableObject {
    @Published var latest: RecordingMeta?
    @Published var photoAuthorized = false
    @Published var notifyAuthorized = false
    @Published var working = false
    @Published var statusMessage: String?

    init() {
        refresh()
        checkPermissions()
        registerDarwinObserver()
    }

    func refresh() {
        latest = RecordingMeta.loadLatest()
    }

    func compressNow() {
        guard !working else { return }
        working = true
        statusMessage = "直前の動画を5MB以下に軽くしています…"
        Task {
            let res = await ClipRecStorage.compressLatestPhotoVideo()
            self.working = false
            self.statusMessage = res.message
            self.refresh()
        }
    }

    func checkPermissions() {
        let rw = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photoAuthorized = (rw == .authorized || rw == .limited)
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            Task { @MainActor in
                self?.notifyAuthorized = (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
            }
        }
    }

    func requestPermissions() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
            Task { @MainActor in self?.checkPermissions() }
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            Task { @MainActor in self?.checkPermissions() }
        }
    }

    private func registerDarwinObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let pointer = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        CFNotificationCenterAddObserver(
            center,
            pointer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let vm = Unmanaged<ClipRecViewModel>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in vm.refresh() }
            },
            ClipRecConfig.darwinDoneNotification,
            nil,
            .deliverImmediately
        )
    }
}

struct ContentView: View {
    @StateObject private var vm = ClipRecViewModel()
    @Environment(\.scenePhase) private var scenePhase

    private let bg = Color(red: 0.04, green: 0.04, blue: 0.05)
    private let card = Color(red: 0.10, green: 0.10, blue: 0.12)
    private let accentGreen = Color(red: 0.36, green: 0.80, blue: 0.45)

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            VStack(spacing: 20) {
                HStack {
                    Text("軽量録画")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("5MB以下で写真保存")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(accentGreen.opacity(0.14), in: Capsule())
                }
                .padding(.top, 12)

                if !vm.photoAuthorized || !vm.notifyAuthorized {
                    Button(action: { vm.requestPermissions() }) {
                        HStack(spacing: 10) {
                            Image(systemName: "photo.badge.plus")
                                .foregroundStyle(.orange)
                            Text("写真へのアクセス（すべて許可）と通知をオンにする")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("許可")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(.white, in: Capsule())
                        }
                        .padding(14)
                        .background(card, in: RoundedRectangle(cornerRadius: 14))
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accentGreen)
                        Text("準備OK（もうこのアプリは開かなくて大丈夫です）")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                    }
                    .padding(14)
                    .background(card, in: RoundedRectangle(cornerRadius: 14))
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("アプリを開かずに5MB以下にする使い方")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)

                    stepRow(num: "1", text: "いつも通り iPhone 標準の「画面収録」で撮って止める")
                    stepRow(num: "2", text: "コントロールセンターの「5MB以下にする」ボタンを1回押す（アプリは開きません）")
                    stepRow(num: "3", text: "数秒で5MB以下の動画が写真の一番上に自動で入ります")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(card, in: RoundedRectangle(cornerRadius: 16))

                Button(action: { vm.compressNow() }) {
                    HStack(spacing: 8) {
                        if vm.working {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        Text(vm.working ? "5MB以下に軽くしています…" : "いま直前の動画を5MB以下にする")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
                }
                .disabled(vm.working)

                if let msg = vm.statusMessage {
                    Text(msg)
                        .font(.system(size: 13))
                        .foregroundStyle(accentGreen)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let meta = vm.latest {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("直近で軽くした動画")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.55))
                            HStack(spacing: 8) {
                                Text(meta.sizeText)
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(accentGreen)
                                Text("・\(meta.durationText)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                        Spacer()
                        if meta.savedToPhotos {
                            Label("写真保存済み", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accentGreen)
                        }
                    }
                    .padding(16)
                    .background(card, in: RoundedRectangle(cornerRadius: 16))
                }

                Spacer()
            }
            .padding(.horizontal, 20)
        }
        .onAppear {
            vm.refresh()
            vm.checkPermissions()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                vm.refresh()
                vm.checkPermissions()
            }
        }
    }

    private func stepRow(num: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(num)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 22, height: 22)
                .background(.white, in: Circle())
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.88))
        }
    }
}

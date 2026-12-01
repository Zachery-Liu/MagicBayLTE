// SPDX-License-Identifier: AGPL-3.0-only
import AppKit
import SwiftUI
import Combine

@MainActor final class UpdateModel: ObservableObject {
    static let shared = UpdateModel()
    @Published var checking = false
    @Published var release: UpdateRelease?
    @Published var message = "检查 GitHub 上的最新正式版本。"
    @Published var lastChecked: Date?
    @Published var automatic: Bool {
        didSet {
            defaults.set(automatic,forKey:"updates.automatic")
            if automatic { checkIfDue() }
        }
    }
    private let defaults: UserDefaults
    private let client: ReleaseClient
    private let current: ReleaseVersion?
    private let presentAutomaticUpdate: @MainActor (UpdateModel) -> Void
    private var timer: Timer?
    private var started = false
    var currentVersion: String { client.currentVersion }
    var hasUpdate: Bool { release != nil }

    init(defaults: UserDefaults = .standard, client: ReleaseClient? = nil,
         presentAutomaticUpdate: (@MainActor (UpdateModel) -> Void)? = nil) {
        self.defaults = defaults
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.0.0"
        self.client = client ?? ReleaseClient(currentVersion:version)
        current = ReleaseVersion(self.client.currentVersion)
        self.presentAutomaticUpdate = presentAutomaticUpdate ?? { UpdateWindow.show(model: $0, activate: false) }
        automatic = defaults.object(forKey:"updates.automatic") as? Bool ?? true
        lastChecked = defaults.object(forKey:"updates.lastSuccess") as? Date
        if let data = defaults.data(forKey:"updates.cached"), let cached = try? ReleaseClient.decode(data),
           let current = current, cached.version > current {
            release = cached
            message = "发现新版本 \(cached.version)"
        }
    }
    func begin() {
        guard !started else { return }
        started = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds:10_000_000_000)
            self?.checkIfDue()
        }
        timer = Timer.scheduledTimer(withTimeInterval:3600,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        RunLoop.main.add(timer!,forMode:.common)
    }
    func checkIfDue() {
        if UpdatePolicy.isDue(enabled:automatic,lastAttempt:defaults.object(forKey:"updates.lastAttempt") as? Date) {
            check(automatically: true)
        }
    }
    func check(automatically: Bool = false) {
        guard !checking else { return }
        checking = true
        message = "正在检查更新…"
        defaults.set(Date(),forKey:"updates.lastAttempt")
        Task { @MainActor in
            defer { checking = false }
            do {
                guard let current = current else { throw ReleaseError.invalid }
                let response = try await client.check(cached:defaults.data(forKey:"updates.cached"),
                                                       etag:defaults.string(forKey:"updates.etag"))
                defaults.set(response.data,forKey:"updates.cached")
                defaults.set(response.etag,forKey:"updates.etag")
                let now = Date()
                defaults.set(now,forKey:"updates.lastSuccess")
                lastChecked = now
                if let newest = response.release, newest.version > current {
                    release = newest
                    message = "发现新版本 \(newest.version)"
                    if automatically && automatic { presentIfNew(newest.version) }
                } else {
                    release = nil
                    message = response.release == nil ? "GitHub 上暂时没有正式发行版。" : "已是最新正式版本。"
                }
            } catch {
                message = (error as? ReleaseError)?.localizedDescription ?? "暂时无法连接 GitHub，请检查网络后重试。"
            }
        }
    }
    private func presentIfNew(_ version: ReleaseVersion) {
        let key = "updates.lastPresentedVersion"
        if let last = defaults.string(forKey: key).flatMap(ReleaseVersion.init), last >= version { return }
        defaults.set(version.description, forKey: key)
        presentAutomaticUpdate(self)
    }
    func show(checkNow: Bool = true) {
        UpdateWindow.show(model:self)
        if checkNow { check() }
    }
}

struct UpdateView: View {
    @ObservedObject var model: UpdateModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing:13) {
                Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:5) {
                    Text("Magic Bay LTE 软件更新").font(.title2)
                    Text("当前版本 \(model.currentVersion)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if model.checking { ProgressView().controlSize(.small) }
            }
            Text(model.message).font(.callout).fixedSize(horizontal:false,vertical:true)
            if let release = model.release {
                ScrollView {
                    Text(release.notes.isEmpty ? "此版本未提供更新说明。" : release.notes)
                        .font(.callout).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.trailing)
                }.frame(height: 160)
                HStack {
                    Link("发行页面 ↗",destination:release.page)
                    Spacer()
                    if let url = release.package {
                        Link("下载安装包 ↗",destination:url).buttonStyle(.borderedProminent)
                    }
                }.font(.callout)
                Text(release.package == nil ? "此发行版尚未提供 Intel 安装包，可前往发行页面查看。" :
                     "下载后打开安装包完成更新，需要管理员授权。若正使用 LTE，请先连接其他可用网络。")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            Toggle("自动检查更新",isOn:$model.automatic).toggleStyle(.switch)
                .font(.callout)
            Text("应用运行时每天检查一次正式版。每个新版本只自动弹窗提示一次。")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                if let checked = model.lastChecked {
                    Text("上次检查 \(checked.formatted(date:.abbreviated,time:.shortened))")
                        .font(.footnote).foregroundStyle(.tertiary)
                } else {
                    Link("GitHub Releases ↗",destination:ReleaseClient.releasesPage).font(.footnote)
                }
                Spacer()
                Button(model.checking ? "检查中…" : "检查更新") { model.check() }.disabled(model.checking)
            }
        }.padding().frame(width: 430).fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor enum UpdateWindow {
    private static var window: NSWindow?
    static func show(model: UpdateModel, activate: Bool = true) {
        if window == nil {
            let controller = NSHostingController(rootView: UpdateView(model: model))
            let created = NSWindow(contentViewController: controller)
            created.title = "Magic Bay LTE · 软件更新"
            created.styleMask = [.titled, .closable]
            created.isReleasedWhenClosed = false
            window = created
        }
        guard let window = window else { return }
        if !window.isVisible { window.center() }
        if activate {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
        } else if !window.isVisible {
            window.orderFrontRegardless()
        }
    }
}

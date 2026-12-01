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
    private var timer: Timer?
    private var started = false
    var currentVersion: String { client.currentVersion }
    var hasUpdate: Bool { release != nil }

    init(defaults: UserDefaults = .standard, client: ReleaseClient? = nil) {
        self.defaults = defaults
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.0.0"
        self.client = client ?? ReleaseClient(currentVersion:version)
        current = ReleaseVersion(self.client.currentVersion)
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
            check()
        }
    }
    func check() {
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
                } else {
                    release = nil
                    message = response.release == nil ? "GitHub 上暂时没有正式发行版。" : "已是最新正式版本。"
                }
            } catch {
                message = (error as? ReleaseError)?.localizedDescription ?? "暂时无法连接 GitHub，请检查网络后重试。"
            }
        }
    }
    func show(checkNow: Bool = true) {
        UpdateWindow.show(model:self)
        if checkNow { check() }
    }
}

struct UpdateView: View {
    @ObservedObject var model: UpdateModel
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:13) {
                Image(systemName:"arrow.down.circle").font(.system(size:34,weight:.light)).foregroundStyle(cellularGreen)
                VStack(alignment:.leading,spacing:5) {
                    Text("软件更新").font(.system(size:23,weight:.bold,design:.rounded))
                    Text("当前版本 \(model.currentVersion)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if model.checking { ProgressView().controlSize(.small) }
            }
            Text(model.message).font(.system(size:13,weight:.medium)).fixedSize(horizontal:false,vertical:true)
            if let release = model.release {
                ScrollView {
                    Text(release.notes.isEmpty ? "此版本未提供更新说明。" : release.notes)
                        .font(.system(size:12)).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(14)
                }.frame(height:200).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:14))
                HStack {
                    Link("发行页面 ↗",destination:release.page)
                    Spacer()
                    if let url = release.package {
                        Link("下载安装包 ↗",destination:url).buttonStyle(.borderedProminent).tint(cellularGreen)
                    }
                }.font(.system(size:12))
                Text(release.package == nil ? "此发行版尚未提供 Intel 安装包，可前往发行页面查看。" :
                     "下载后打开安装包完成更新，需要管理员授权。若正使用 LTE，请先连接其他可用网络。")
                    .font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if model.release == nil { Spacer(minLength:0) }
            Divider()
            Toggle("自动检查更新",isOn:$model.automatic).toggleStyle(.switch).controlSize(.small).tint(cellularGreen)
                .font(.system(size:12))
            Text("应用运行时每天检查一次正式版，发现更新会在 LTE 面板提示。")
                .font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                if let checked = model.lastChecked {
                    Text("上次检查 \(checked.formatted(date:.abbreviated,time:.shortened))")
                        .font(.system(size:10)).foregroundStyle(.tertiary)
                } else {
                    Link("GitHub Releases ↗",destination:ReleaseClient.releasesPage).font(.system(size:11))
                }
                Spacer()
                Button(model.checking ? "检查中…" : "检查更新") { model.check() }.disabled(model.checking)
            }
        }.padding(26).frame(width:470,height:model.hasUpdate ? 610 : 320,alignment:.topLeading)
    }
}

@MainActor enum UpdateWindow {
    private static var window: NSWindow?
    private static var observation: AnyCancellable?
    static func show(model: UpdateModel) {
        if window == nil {
            let surface = glassSurface(UpdateView(model:model),fallback:.regularMaterial,cornerRadius:18)
            let size = NSSize(width:470,height:model.hasUpdate ? 610 : 320)
            let created = NSWindow(
                contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable],
                backing:.buffered,defer:false
            )
            created.contentViewController = surface.controller
            created.title = "Magic Bay LTE · 软件更新"
            if surface.isGlass {
                created.isOpaque = false
                created.backgroundColor = .clear
                created.styleMask.insert(.fullSizeContentView)
                created.titlebarAppearsTransparent = true
                created.titleVisibility = .hidden
            }
            created.setContentSize(size)
            created.isReleasedWhenClosed = false
            created.center()
            window = created
            observation = model.$release.map { $0 == nil ? 320 : 610 }.removeDuplicates().sink { [weak created] height in
                DispatchQueue.main.async {
                    guard let created = created else { return }
                    let top = created.frame.maxY
                    created.setContentSize(NSSize(width:470,height:CGFloat(height)))
                    var frame = created.frame
                    frame.origin.y = top - frame.height
                    created.setFrame(frame,display:true)
                }
            }
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
}

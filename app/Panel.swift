// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

struct LTEPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updates = UpdateModel.shared
    @State private var details = false

    private var snapshot: Snapshot { model.snapshot }
    private var statusTitle: String {
        if let enabled = model.desiredEnabled {
            return enabled ? "正在连接 LTE" : "正在关闭 LTE"
        }
        if model.busy { return ConnectionMode.reconnecting.title }
        return snapshot.heroTitle
    }
    private var network: String {
        guard snapshot.enabled, snapshot.modulePresent != false, snapshot.mode != .recovery else { return "—" }
        return "\(snapshot.networkType) · \(snapshot.registrationText)"
    }
    private var signal: String {
        if let dbm = snapshot.dbm { return "\(dbm) dBm" }
        if !snapshot.enabled { return "—" }
        return snapshot.signalUpdated == nil ? "读取中" : "未知"
    }
    private var metering: String {
        if snapshot.mode == .ready { return "数据未启用" }
        if !snapshot.enabled { return "—" }
        return snapshot.metered.map { $0 ? "按流量计费" : "未标记" } ?? "读取中"
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(maxHeight: 560)
        .padding()
        .frame(width: 320)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Magic Bay LTE").font(.headline)
                Spacer()
                Button { model.refresh() } label: {
                    Label("刷新 LTE 状态", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .help("刷新 LTE 状态")
                actions
            }

            if let release = updates.release {
                Button { updates.show(checkNow: false) } label: {
                    Label("版本 \(release.version) 可用", systemImage: "arrow.down.circle")
                }
            }

            GroupBox {
                HStack(spacing: 8) {
                    Image(nsImage: cellularIcon(snapshot))
                        .resizable()
                        .scaledToFit()
                        .frame(width: 28, height: 23)
                        .foregroundStyle(snapshot.connected ? Color.green : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle).font(.headline)
                        Text(model.busy ? "正在更新连接设置" : snapshot.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }

            GroupBox {
                LabeledContent("启用 LTE") {
                    if model.busy { ProgressView().controlSize(.small) }
                    Toggle("启用 LTE", isOn: Binding(
                        get: { model.desiredEnabled ?? snapshot.enabled },
                        set: { model.setEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(model.busy || !snapshot.installed)
                }
            }

            GroupBox {
                VStack(spacing: 6) {
                    statusRow("模块", "cable.connector", snapshot.moduleText)
                    statusRow("SIM 卡", "simcard", snapshot.simText)
                    Divider()
                    statusRow("运营商", "antenna.radiowaves.left.and.right", snapshot.carrierText)
                    statusRow("网络", "cellularbars", network)
                    statusRow("数据连接", "link", snapshot.dataText)
                }
            }

            GroupBox {
                VStack(spacing: 6) {
                    LabeledContent {
                        Text(signal).monospacedDigit().foregroundStyle(.secondary)
                        Image(nsImage: cellularIcon(snapshot))
                            .accessibilityLabel("蜂窝信号 \(snapshot.litBars) 格，共 4 格")
                        Button(model.signalBusy ? "检测中…" : "检测") { model.detectSignal() }
                            .disabled(model.signalBusy || !snapshot.enabled || !snapshot.modemAvailable || snapshot.modulePresent != true)
                            .help("立即检测 LTE 信号")
                    } label: {
                        Label("信号", systemImage: "waveform")
                    }

                    HStack {
                        Text("RSSI")
                        Spacer()
                        if let updated = snapshot.signalUpdated {
                            Text("每 30 秒检测 · \(updated, style: .relative)前")
                        } else if snapshot.enabled {
                            Text("等待模块响应")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(!snapshot.enabled)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("本次 LTE 流量").font(.headline)
                GroupBox {
                    HStack(alignment: .top, spacing: 12) {
                        traffic("下载", "arrow.down", snapshot.received, snapshot.downloadRate)
                        Divider()
                        traffic("上传", "arrow.up", snapshot.sent, snapshot.uploadRate)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let notice = model.notice {
                Text(notice)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DisclosureGroup("更多信息", isExpanded: $details) {
                VStack(spacing: 6) {
                    detailRow("IPv4", snapshot.ipv4 ?? "—")
                    detailRow("运营商代码", snapshot.providerId ?? "—")
                    detailRow("网络计费", metering)
                    detailRow("连接时间", snapshot.connectedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—")
                    detailRow("联网检查", snapshot.lteHealthy.map { $0 ? "最近一次通过" : "未通过" } ?? "尚未检查")
                    Text("流量取自 LTE 接口统计，包含后台检测。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 6)
            }

            Divider()

            HStack {
                if let updated = snapshot.updated {
                    Text("状态更新于 \(updated, style: .relative)前")
                } else {
                    Text("等待读取状态")
                }
                Spacer()
                Link(destination: URL(string: "https://github.com/Zachery-Liu/MagicBayLTE")!) {
                    Label {
                        Text("ZacheryLiu")
                    } icon: {
                        GitHubMark().frame(width: 12, height: 12)
                    }
                }
                .help("在 GitHub 查看 MagicBayLTE 项目")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .font(.callout)
        .labeledContentStyle(PanelRowStyle())
    }

    private var actions: some View {
        Menu {
            Button("重新连接 LTE") { model.reconnect() }
                .disabled(model.busy || !snapshot.enabled || snapshot.mode == .recovery)
            Link("运营商服务 ↗", destination: URL(string: "https://aoac.lenovoconnect.com/")!)
            Divider()
            Button("打开 LTE 日志") { model.openLogs() }
            Toggle("登录时显示图标", isOn: Binding(get: { model.loginEnabled }, set: { model.setLogin($0) }))
            Divider()
            Button(updates.hasUpdate ? "有可用更新…" : "检查更新…") { updates.show() }
            Button("关于与开源许可证") { AboutWindow.show() }
            Button("退出 Magic Bay LTE") { NSApplication.shared.terminate(nil) }
        } label: {
            Label("更多选项", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多选项")
    }

    private func statusRow(_ title: String, _ symbol: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).foregroundStyle(.secondary)
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    private func traffic(_ title: String, _ symbol: String, _ bytes: UInt64?, _ rate: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .foregroundStyle(.secondary)
            Text(readableBytes(bytes))
                .font(.title3)
                .monospacedDigit()
            Text(bytes == nil ? "—" : "\(readableBytes(UInt64(max(0, rate))))/s")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value).textSelection(.enabled).foregroundStyle(.secondary)
        }
    }
}

private struct PanelRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            HStack { configuration.content }
        }
    }
}

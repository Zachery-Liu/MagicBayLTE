// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

struct LTEPanel: View {
    static let width: CGFloat = 338
    private static let statusGreen = Color(red: 0.10, green: 0.71, blue: 0.40)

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
        content
            .padding()
            .frame(width: Self.width)
            // The menu bar host initially measures the panel with almost no height.
            .fixedSize(horizontal: false, vertical: true)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Magic Bay LTE").font(.system(.title3, design: .rounded).bold())
                Spacer()
                Button { model.refresh() } label: {
                    Label("刷新 LTE 状态", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("刷新 LTE 状态")
                actions
            }
            .padding(.horizontal, 12)

            if let release = updates.release {
                Button { updates.show(checkNow: false) } label: {
                    Label("版本 \(release.version) 可用", systemImage: "arrow.down.circle")
                }
            }

            GroupBox {
                HStack(spacing: 10) {
                    Image(nsImage: cellularIcon(snapshot))
                        .resizable()
                        .scaledToFit()
                        .frame(width: 23, height: 19)
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background {
                            let color = snapshot.connected ? Self.statusGreen : Color.secondary
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(.linearGradient(colors: [color.opacity(0.76), color],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle).font(.title3.weight(.semibold))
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
                    .tint(Self.statusGreen)
                    .disabled(model.busy || !snapshot.installed)
                }
            }

            GroupBox {
                VStack(spacing: 8) {
                    statusRow("模块", "cable.connector", snapshot.moduleText,
                              confirmed: snapshot.modulePresent == true && snapshot.mode != .recovery)
                    statusRow("SIM 卡", "simcard", snapshot.simText,
                              confirmed: snapshot.simState == 1 && snapshot.enabled)
                    Divider()
                    statusRow("运营商", "antenna.radiowaves.left.and.right", snapshot.carrierText)
                    statusRow("网络", "cellularbars", network)
                    statusRow("数据连接", "link", snapshot.dataText, confirmed: snapshot.dataConnected)
                }
            }

            GroupBox {
                VStack(spacing: 6) {
                    LabeledContent {
                        Text(signal).monospacedDigit().foregroundStyle(.secondary)
                        Image(nsImage: cellularIcon(snapshot))
                            .foregroundStyle(snapshot.connected ? Self.statusGreen : Color.secondary)
                            .accessibilityLabel("蜂窝信号 \(snapshot.litBars) 格，共 4 格")
                        Button(model.signalBusy ? "检测中…" : "检测") { model.detectSignal() }
                            .disabled(model.signalBusy || !snapshot.enabled || !snapshot.modemAvailable || snapshot.modulePresent != true)
                            .help("立即检测 LTE 信号")
                    } label: {
                        Label("信号", systemImage: "waveform")
                            .labelStyle(PanelIconLabelStyle())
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
                    .padding(.leading, PanelIconLabelStyle.titleInset)
                    .accessibilityHidden(!snapshot.enabled)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("本次 LTE 流量")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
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
                    .padding(.horizontal, 12)
            }

            DisclosureGroup("更多信息", isExpanded: $details) {
                ScrollView {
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
                }
                .frame(height: 124)
                .padding(.top, 6)
            }
            .padding(.horizontal, 12)

            HStack {
                Circle()
                    .fill(snapshot.mode == .warning ? Color.orange : Color.secondary.opacity(0.5))
                    .frame(width: 4, height: 4)
                    .accessibilityHidden(true)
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
            .padding(.horizontal, 12)
            .padding(.top, 2)
        }
        .font(.callout)
        .labeledContentStyle(PanelRowStyle())
        .groupBoxStyle(PanelCardStyle())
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
            Label("更多选项", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多选项")
    }

    private func statusRow(_ title: String, _ symbol: String, _ value: String, confirmed: Bool = false) -> some View {
        LabeledContent {
            if confirmed {
                Circle().fill(Self.statusGreen).frame(width: 4, height: 4).accessibilityHidden(true)
            }
            Text(value).foregroundStyle(confirmed ? Self.statusGreen : Color.secondary)
        } label: {
            Label(title, systemImage: symbol).labelStyle(PanelIconLabelStyle())
        }
    }

    private func traffic(_ title: String, _ symbol: String, _ bytes: UInt64?, _ rate: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .foregroundStyle(.secondary)
            Text(readableBytes(bytes))
                .font(.system(.title2, design: .rounded).weight(.semibold))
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

private struct PanelIconLabelStyle: LabelStyle {
    private static let iconWidth: CGFloat = 18
    private static let spacing: CGFloat = 8
    static let titleInset = iconWidth + spacing

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Self.spacing) {
            configuration.icon
                .foregroundStyle(.secondary)
                .frame(width: Self.iconWidth)
            configuration.title
        }
    }
}

private struct PanelCardStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.primary.opacity(0.04))
                    .allowsHitTesting(false)
            }
    }
}

import AppKit
import SwiftUI

struct NetworkSettingsSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var proxyDraft = ""
    @State private var validationError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("网络与工具")
                .font(.system(size: 18, weight: .semibold))

            VStack(alignment: .leading, spacing: 8) {
                Text("网络代理（可选）")
                    .font(.system(size: 13, weight: .semibold))
                TextField("例如 http://127.0.0.1:7897", text: $proxyDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                Text("用于下载/更新工具、解析视频和下载视频。支持 http、https、socks5 格式；留空则按系统默认网络直连。")
                    .font(.system(size: 12))
                    .foregroundStyle(EVDTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if !validationError.isEmpty {
                    Text(validationError)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0x8E1B16))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("外部工具")
                    .font(.system(size: 13, weight: .semibold))
                VStack(spacing: 8) {
                    ForEach(viewModel.setup.items) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Text(item.kind.displayName)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 58, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.isReady ? "\(item.versionLabel) · \(item.sourceLabel)" : item.sourceLabel)
                                    .font(.system(size: 12))
                                    .foregroundStyle(item.isReady ? EVDTheme.text : EVDTheme.muted)
                                if item.isReady {
                                    Text(item.path)
                                        .font(.system(size: 11))
                                        .foregroundStyle(EVDTheme.muted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(10)
                .background(Color(hex: 0xF5F7FA), in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 12) {
                    Button("打开应用工具目录") {
                        try? FileManager.default.createDirectory(at: viewModel.toolsDirectoryURL, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(viewModel.toolsDirectoryURL)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(EVDTheme.primary)

                    Button("重新检测工具") {
                        Task { await viewModel.refreshTools(allowAutoUpdate: false) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(EVDTheme.primary)
                    .disabled(viewModel.isBusy || viewModel.isUpdatingTools)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(EVDTheme.background)
        .foregroundStyle(EVDTheme.text)
        .onAppear {
            proxyDraft = viewModel.settings.proxyURLString
        }
    }

    private func save() {
        guard ProxySupport.isValid(proxyDraft) else {
            validationError = "代理格式不正确，请填写类似 http://127.0.0.1:7897 的地址，或留空。"
            return
        }
        if viewModel.updateProxy(proxyDraft) {
            dismiss()
        }
    }
}

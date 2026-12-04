import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

public struct BackupHistoryRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let filename: String
    public let destination: String
    public let encrypted: Bool
    public let byteCount: Int
    public let sha256: String
    public let createdAt: Int64
    public let saved: Bool

    public init(id: String, filename: String, destination: String, encrypted: Bool,
                byteCount: Int, sha256: String, createdAt: Int64, saved: Bool = false) {
        self.id = id
        self.filename = filename
        self.destination = destination
        self.encrypted = encrypted
        self.byteCount = byteCount
        self.sha256 = sha256
        self.createdAt = createdAt
        self.saved = saved
    }
}

public struct BackupPreparedFile: Sendable {
    public let id: String
    public let filename: String
    public let encrypted: Bool
    public let bundleJSON: String
}

public struct BackupRestorePreview: Sendable {
    public let token: String
    public let summary: String
    public let encrypted: Bool
}

public struct BackupRecoveredArchive: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let messageCount: Int
    public let importedAt: Int64?
}

public struct BackupRecoveredMessage: Identifiable, Sendable {
    public let id: String
    public let role: String
    public let text: String
    public let timestamp: Int64?
}

private struct BackupExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    // This document is only for exporting. Imports go through bounded, scoped I/O.
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

enum BackupFileInput {
    static let maxBytes = 4 * 1024 * 1024

    enum Error: Swift.Error { case tooLarge, invalidFile, invalidEncoding }

    /// One byte beyond the limit is sufficient to reject an oversized file.
    /// Reading the actual byte stream prevents inconsistent provider metadata from evading the cap.
    static func boundedBytes(from handle: FileHandle) throws -> Data {
        var bytes = Data()
        while bytes.count <= maxBytes {
            let count = min(65_536, maxBytes + 1 - bytes.count)
            guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else { return bytes }
            bytes.append(chunk)
        }
        throw Error.tooLarge
    }

    static func read(from url: URL) throws -> String {
        guard url.isFileURL else { throw Error.invalidFile }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // File providers (including iCloud Drive) may materialize the file at read coordination.
        var coordinatorError: NSError?
        var content: Result<String, Swift.Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { file in
            content = Result {
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Error.invalidFile }
                if let size = values.fileSize, size > maxBytes { throw Error.tooLarge }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let bytes = try boundedBytes(from: handle)
                guard !bytes.isEmpty, let json = String(data: bytes, encoding: .utf8) else { throw Error.invalidEncoding }
                return json
            }
        }
        if let coordinatorError { throw coordinatorError }
        guard let content else { throw Error.invalidFile }
        return try content.get()
    }
}

/// iOS 16's SwiftUI fileExporter does not report cancellation. Use the native
/// Files picker there so cancellation has a real delegate callback and cleanup.
private final class LegacyBackupExport: Identifiable {
    let id = UUID()
    let folder: URL
    let url: URL

    init(bytes: Data, name: String) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DSBotBackup-" + UUID().uuidString, isDirectory: true)
        folder = dir
        url = dir.appendingPathComponent(name + ".json")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    func removeTemporaryCopy() { try? FileManager.default.removeItem(at: folder) }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

/// Keep input in place; a sandbox copy made by the picker would be unbounded
/// and could leave an unnecessary second copy of a user's unencrypted backup.
private struct BackupFilesPicker: UIViewControllerRepresentable {
    enum Operation {
        case readInPlace
        case legacyExport(LegacyBackupExport)
    }

    let operation: Operation
    let completed: ([URL]?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker: UIDocumentPickerViewController
        switch operation {
        case .readInPlace:
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .data], asCopy: false)
            picker.allowsMultipleSelection = false
        case .legacyExport(let prepared):
            picker = UIDocumentPickerViewController(forExporting: [prepared.url], asCopy: true)
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var completed: (([URL]?) -> Void)?
        init(completed: @escaping ([URL]?) -> Void) { self.completed = completed }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

        private func finish(_ urls: [URL]?) {
            let callback = completed
            completed = nil
            callback?(urls)
        }
    }
}

public struct BackupRestoreView: View {
    @ObservedObject var host: LocalAgentHost
    @Environment(\.scenePhase) private var scenePhase
    @State private var enableEncryption = true
    @State private var exportPassphrase = ""
    @State private var importPassphrase = ""
    @State private var history: [BackupHistoryRecord] = []
    @State private var archives: [BackupRecoveredArchive] = []
    @State private var archiveLoadFailed = false
    @State private var selectedArchive: BackupRecoveredArchive?
    @State private var exportDocument: BackupExportDocument?
    @State private var legacyExport: LegacyBackupExport?
    @State private var exportID: String?
    @State private var exportName: String?
    @State private var presentedExporter = false
    @State private var presentedImporter = false
    @State private var selectedImportURL: URL?
    @State private var preview: BackupRestorePreview?
    @State private var showPlaintextConfirm = false
    @State private var busy = false
    @State private var activeWork: Task<Void, Never>?
    @State private var status: String?
    @State private var statusIsError = false

    public init(host: LocalAgentHost) { self.host = host }

    private var mayStart: Bool {
        !busy && exportID == nil && !presentedImporter && !showPlaintextConfirm
            && selectedImportURL == nil && preview == nil
    }

    public var body: some View {
        exportPicker {
            List {
                exportSection
                importSection
                recoveredArchivesSection
                historySection
                if let status {
                    Section {
                        Text(status)
                            .dsFont(.captionRegular)
                            .foregroundStyle(statusIsError ? DS.Color.statusDanger : DS.Color.inkSecondary)
                            .accessibilityAddTraits(.updatesFrequently)
                    } header: {
                        settingsSectionHeader("操作状态")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DS.Color.surfaceGrouped)
        }
        .navigationTitle("加密备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $presentedImporter) {
            BackupFilesPicker(operation: .readInPlace) { urls in
                presentedImporter = false
                importPassphrase = ""
                guard let urls else { return }
                guard let url = urls.first, urls.count == 1 else {
                    updateStatus("无法选择备份文件。请重试。", error: true)
                    return
                }
                selectedImportURL = url
                updateStatus("文件已选中。加密备份请输入原口令，再校验。")
            }
            .interactiveDismissDisabled()
        }
        .confirmationDialog("导出未加密备份？", isPresented: $showPlaintextConfirm, titleVisibility: .visible) {
            Button("导出未加密备份", role: .destructive) { startExport(encrypted: false) }
            Button("取消", role: .cancel) { enableEncryption = true }
        } message: {
            Text("文件包含可直接读取的聊天文本。请只保存到你信任的位置。")
        }
        .sheet(item: $selectedArchive) { archive in
            BackupRecoveredArchiveView(host: host, archive: archive)
        }
        .task { await reloadLists() }
        .onChange(of: scenePhase) { if $0 == .background { clearPassphrases() } }
        .onDisappear {
            activeWork?.cancel()
            clearPassphrases()
            selectedImportURL = nil
            discardRestore()
            discardExport()
        }
    }

    private var exportSection: some View {
        Section {
            Toggle("AES-256-GCM 加密", isOn: $enableEncryption)
                .tint(DS.Color.accent)
                .frame(minHeight: DS.Space.minTap)
                .disabled(!mayStart)
                .onChange(of: enableEncryption) {
                    DSHaptics.impact(.soft)
                    if !$0 { exportPassphrase = "" }
                }
            if enableEncryption {
                SecureField("加密口令（请自行保管）", text: $exportPassphrase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!mayStart)
            }
            DSActionButton("导出到「文件」", icon: "square.and.arrow.up", variant: .prominent) {
                guard mayStart else { return }
                if enableEncryption { startExport(encrypted: true) }
                else { showPlaintextConfirm = true }
            }
            .disabled(!mayStart)
        } header: {
            settingsSectionHeader("导出普通会话文本备份")
        } footer: {
            Text("通过「文件」选择本机或 iCloud Drive。口令不会被保存。仅包含普通会话已保存的用户与助手正文。不包含私密会话、实时未提交的内容、推理过程、工具记录、附件、记忆、模型设置或应用保存的凭据。正文中你曾输入的敏感内容仍会保留。")
                .dsFont(.captionRegular)
                .foregroundStyle(DS.Color.inkTertiary)
        }
    }

    private var importSection: some View {
        Section {
            DSActionButton("从「文件」选择备份", icon: "folder", variant: .glass) {
                guard mayStart else { return }
                presentedImporter = true
            }
            .disabled(!mayStart)

            if selectedImportURL != nil {
                SecureField("备份口令（未加密则留空）", text: $importPassphrase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(busy)
                Button("校验并预览", action: inspectSelection).disabled(busy)
                Button("取消选择", role: .cancel) {
                    selectedImportURL = nil
                    importPassphrase = ""
                    updateStatus("已取消导入。")
                }
                .disabled(busy)
            }
            if let preview {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("已校验，尚未导入")
                        .dsFont(.intentTitle)
                        .foregroundStyle(DS.Color.inkPrimary)
                    Text(verbatim: preview.summary)
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                    Text("只导入文本副本，不覆盖现有会话，也不会执行任何工具。")
                        .dsFont(.captionRegular)
                        .foregroundStyle(DS.Color.inkSecondary)
                }
                Button("确认导入只读副本") { applyRestore(preview) }.disabled(busy)
                Button("取消导入", role: .cancel) {
                    discardRestore()
                    updateStatus("已取消导入。")
                }
                .disabled(busy)
            }
        } header: {
            settingsSectionHeader("从备份导入")
        } footer: {
            Text("最大 4 MiB。恢复会新增只读会话副本，不改变原有会话、设置或凭据。")
                .dsFont(.captionRegular)
                .foregroundStyle(DS.Color.inkTertiary)
        }
    }

    private var recoveredArchivesSection: some View {
        Section {
            if archiveLoadFailed {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    DSSettingsEmptyCard(
                        icon: "exclamationmark.triangle.fill",
                        title: "暂时无法读取恢复副本",
                        subtitle: "本地归档索引读取异常，可点击下方重试。",
                        tint: DS.Color.statusDanger
                    )
                    Button("重新加载恢复副本") {
                        DSHaptics.impact(.soft)
                        Task { await reloadLists() }
                    }
                    .dsFont(.captionSemibold)
                    .buttonStyle(DSPressableButtonStyle(scale: 0.98))
                }
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            } else if busy && archives.isEmpty {
                DSSettingsEmptyCard(
                    icon: "arrow.triangle.2.circlepath",
                    title: "正在读取备份与恢复列表…",
                    subtitle: "正在同步本地已保存的备份与只读恢复副本。",
                    tint: DS.Color.statusRunning,
                    isLoading: true
                )
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            } else if archives.isEmpty {
                DSSettingsEmptyCard(
                    icon: "tray",
                    title: "暂无恢复副本",
                    subtitle: "通过上方「从文件选择备份」导入后，只读会话副本将展示在此处。"
                )
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            }
            ForEach(archives) { archive in
                Button {
                    DSHaptics.impact(.soft)
                    selectedArchive = archive
                } label: {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(archive.title.isEmpty ? "恢复会话" : archive.title)
                            .dsFont(.intentTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                        Text("\(archive.messageCount) 条文字消息")
                            .dsFont(.captionRegular)
                            .foregroundStyle(DS.Color.inkSecondary)
                    }
                    .frame(minHeight: DS.Space.minTap, alignment: .leading)
                }
                .buttonStyle(DSPressableButtonStyle(scale: 0.985))
            }
        } header: {
            settingsSectionHeader("已恢复的只读会话")
        }
    }

    private var historySection: some View {
        Section {
            if history.isEmpty {
                DSSettingsEmptyCard(
                    icon: "externaldrive.badge.icloud",
                    title: "暂无备份记录",
                    subtitle: "点击上方「导出到文件」生成首个 AES-256-GCM 加密备份。"
                )
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                .listRowBackground(Color.clear)
            }
            ForEach(history) { item in
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    HStack {
                        Text(item.filename)
                            .dsFont(.metaMono)
                            .foregroundStyle(DS.Color.inkPrimary)
                        Spacer()
                        DSStatusBadge(item.saved ? "已保存" : "未确认保存",
                                      color: item.saved ? DS.Color.statusRunning : DS.Color.statusWarning,
                                      icon: item.saved ? "checkmark.circle" : "questionmark.circle")
                    }
                    Text("\(item.encrypted ? "已加密" : "未加密") · \(item.byteCount) B · SHA-256 \(item.sha256.prefix(12))…")
                        .dsFont(.metaMono)
                        .foregroundStyle(DS.Color.inkSecondary)
                }
                .frame(minHeight: DS.Space.minTap, alignment: .leading)
            }
        } header: {
            settingsSectionHeader("备份记录", subtitle: "\(history.count) 条")
        }
    }

    @ViewBuilder
    private func exportPicker<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 17.0, *) {
            content()
                .fileExporter(isPresented: $presentedExporter, document: exportDocument,
                              contentTypes: [.json], defaultFilename: exportName) { result in
                    switch result {
                    case .success: exportFinished(saved: true)
                    case .failure: exportFinished(saved: false, failed: true)
                    }
                } onCancellation: {
                    exportFinished(saved: false)
                }
        } else {
            content()
                .sheet(item: $legacyExport) { prepared in
                    BackupFilesPicker(operation: .legacyExport(prepared)) { urls in
                        exportFinished(saved: urls?.count == 1, failed: urls != nil && urls?.count != 1)
                    }
                    .interactiveDismissDisabled()
                }
        }
    }

    private func startExport(encrypted: Bool) {
        guard !busy, exportID == nil else { return }
        if encrypted && exportPassphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateStatus("请输入非空加密口令。尚未生成备份。", error: true)
            return
        }
        let passphrase = encrypted ? exportPassphrase : nil
        exportPassphrase = ""
        enableEncryption = true  // An unencrypted export is a one-time choice.
        busy = true
        updateStatus("正在准备备份…")
        activeWork = Task {
            defer { busy = false; activeWork = nil }
            do {
                let prepared = try await host.createDataBackup(destination: "files", encrypted: encrypted, passphrase: passphrase)
                exportID = prepared.id
                try Task.checkCancellation()
                guard prepared.encrypted == encrypted else {
                    discardExport()
                    updateStatus("备份加密状态与选择不符，未导出。", error: true)
                    return
                }
                let bytes = Data(prepared.bundleJSON.utf8)
                guard !bytes.isEmpty, bytes.count <= BackupFileInput.maxBytes else {
                    discardExport()
                    updateStatus("备份超过可导入的大小上限，未导出。", error: true)
                    return
                }
                let sanitize = URL(fileURLWithPath: prepared.filename).deletingPathExtension().lastPathComponent
                let name = sanitize.isEmpty || sanitize == "." || sanitize == ".." ? "DSBot-backup" : sanitize
                exportName = name
                updateStatus("备份已准备，等待在「文件」中保存。")
                if #available(iOS 17.0, *) {
                    exportDocument = BackupExportDocument(bytes: bytes)
                    presentedExporter = true
                } else {
                    legacyExport = try LegacyBackupExport(bytes: bytes, name: name)
                }
            } catch is CancellationError {
                discardExport()
            } catch {
                discardExport()
                let failure = error as NSError
                updateStatus(failure.domain == "DSBotBackup"
                    ? failure.localizedDescription : "准备备份失败，尚未保存文件。", error: true)
            }
        }
    }

    private func exportFinished(saved: Bool, failed: Bool = false) {
        guard let id = exportID else { return }
        if !saved {
            discardExport()
            updateStatus(failed ? "「文件」未能完成保存，请检查可用空间或位置。" : "已取消保存，未标记导出成功。",
                         error: failed)
            return
        }
        clearExportState()
        busy = true
        updateStatus("「文件」已报告保存，正在确认备份记录…")
        Task {
            let confirmed = await host.confirmBackupExport(id: id)
            busy = false
            if confirmed {
                updateStatus("已保存到你在「文件」中选择的位置。")
                DSHaptics.notify(.success)
            } else {
                updateStatus("「文件」已报告保存，但备份历史未确认。请到所选位置核对文件。", error: true)
            }
            await reloadLists()
        }
    }

    private func inspectSelection() {
        guard let url = selectedImportURL, !busy else { return }
        let passphrase = importPassphrase.isEmpty ? nil : importPassphrase
        importPassphrase = ""
        busy = true
        updateStatus("正在校验备份文件…")
        activeWork = Task {
            defer { busy = false; activeWork = nil }
            do {
                let json = try await Task.detached(priority: .userInitiated) { try BackupFileInput.read(from: url) }.value
                try Task.checkCancellation()
                let prepared = try await host.inspectBackupBundle(bundleJSON: json, passphrase: passphrase)
                if Task.isCancelled {
                    await host.discardBackupRestore(token: prepared.token)
                    return
                }
                selectedImportURL = nil
                preview = prepared
                updateStatus("文件校验通过，尚未导入。")
            } catch BackupFileInput.Error.tooLarge {
                selectedImportURL = nil
                updateStatus("备份文件超过 4 MiB，未读取完整内容。", error: true)
            } catch is CancellationError {
                selectedImportURL = nil
            } catch {
                let failure = error as NSError
                updateStatus(failure.domain == "DSBotBackup"
                    ? failure.localizedDescription : "备份校验失败。请检查文件格式、版本和口令。", error: true)
            }
        }
    }

    private func applyRestore(_ presented: BackupRestorePreview) {
        guard preview?.token == presented.token, !busy else { return }
        preview = nil
        busy = true
        updateStatus("正在导入只读会话副本…")
        // Once confirmed, the backend owns this operation; abandoning the view does not repeat it.
        Task {
            defer { busy = false }
            do {
                let summary = try await host.applyBackupRestore(token: presented.token)
                updateStatus(summary)
                DSHaptics.notify(.success)
                await reloadLists()
            } catch {
                updateStatus("未确认导入成功。请刷新恢复记录；如无副本，请重新选择并校验备份。", error: true)
                await reloadLists()
            }
        }
    }

    private func discardRestore() {
        guard let current = preview else { return }
        preview = nil
        Task { await host.discardBackupRestore(token: current.token) }
    }

    private func reloadLists() async {
        history = await host.listBackupHistory()
        do {
            archives = try await host.listRecoveredBackupArchives()
            archiveLoadFailed = false
        } catch {
            archiveLoadFailed = true
        }
    }

    private func clearPassphrases() {
        exportPassphrase = ""
        importPassphrase = ""
    }

    private func discardExport() {
        let id = exportID
        clearExportState()
        if let id { Task { await host.discardBackupExport(id: id) } }
    }

    private func clearExportState() {
        exportDocument = nil
        exportID = nil
        exportName = nil
        presentedExporter = false
        legacyExport?.removeTemporaryCopy()
        legacyExport = nil
    }

    private func updateStatus(_ text: String, error: Bool = false) {
        status = SecretRedactor.redactCommonTokens(text)
        statusIsError = error
    }
}

private struct BackupRecoveredArchiveView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var host: LocalAgentHost
    let archive: BackupRecoveredArchive
    @State private var messages: [BackupRecoveredMessage] = []
    @State private var loadFailed = false
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    DSSettingsEmptyCard(
                        icon: "arrow.triangle.2.circlepath",
                        title: "正在读取副本…",
                        subtitle: "正在加载已恢复的只读会话文字消息。",
                        tint: DS.Color.statusRunning,
                        isLoading: true
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else if loadFailed {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        DSSettingsEmptyCard(
                            icon: "exclamationmark.triangle.fill",
                            title: "未能读取副本",
                            subtitle: "只读副本加载失败，可点击下方重试。",
                            tint: DS.Color.statusDanger
                        )
                        Button("重新读取副本") {
                            DSHaptics.impact(.soft)
                            Task { await load() }
                        }
                        .dsFont(.captionSemibold)
                        .buttonStyle(DSPressableButtonStyle(scale: 0.98))
                    }
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                } else if messages.isEmpty {
                    DSSettingsEmptyCard(
                        icon: "doc.text",
                        title: "此副本不含文字消息",
                        subtitle: "该归档内未包含可展示的纯文本对话内容。"
                    )
                    .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.md, bottom: DS.Space.xs, trailing: DS.Space.md))
                    .listRowBackground(Color.clear)
                }
                ForEach(messages) { message in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(message.role == "user" ? "用户" : message.role == "assistant" ? "助手" : "记录")
                            .dsFont(.captionSemibold)
                            .foregroundStyle(DS.Color.inkSecondary)
                        Text(verbatim: message.text)
                            .dsFont(.chatBody)
                            .foregroundStyle(DS.Color.inkPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, DS.Space.xxs)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DS.Color.surfaceGrouped)
            .navigationTitle(archive.title.isEmpty ? "恢复会话" : archive.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task(id: archive.id) { await load() }
            .onDisappear { messages = [] }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let rows = try await host.readRecoveredBackupArchive(id: archive.id)
            try Task.checkCancellation()
            messages = rows
            loadFailed = false
        } catch is CancellationError {
        } catch {
            loadFailed = true
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

public struct SessionFolderRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let icon: String
    public let color: String
}

public struct OrganizedSessionRecord: Identifiable, Equatable, Sendable {
    public let sessionId: String
    public let title: String
    public let folderId: String?
    public let tags: [String]
    public var id: String { sessionId }
}

/// Feature 1: Session folders, drag-and-drop categorization, tag filtering,
/// and full-transcript export (Markdown & PDF with tool calls).
public struct SessionOrganizerView: View {
    @ObservedObject var host: LocalAgentHost
    @State private var folders: [SessionFolderRecord] = []
    @State private var sessions: [OrganizedSessionRecord] = []
    @State private var selectedFolderId: String? = nil
    @State private var selectedTag: String? = nil
    @State private var newFolderName = ""
    @State private var showCreateFolder = false
    @State private var exportDocument: OrganizerExportDocument?
    @State private var exportType: UTType = .plainText
    @State private var showExporter = false
    @State private var isWorking = false
    @State private var exportFilename = ""
    @State private var statusBanner: String?
    @State private var statusIsError = false

    public init(host: LocalAgentHost) {
        self.host = host
    }

    private var allTags: [String] {
        Array(Set(sessions.flatMap(\.tags))).sorted()
    }

    private var filteredSessions: [OrganizedSessionRecord] {
        sessions.filter { item in
            let matchFolder = selectedFolderId == nil || item.folderId == selectedFolderId
            let matchTag = selectedTag == nil || item.tags.contains(selectedTag ?? "")
            return matchFolder && matchTag
        }
    }

    public var body: some View {
        List {
            // Folders with drag-and-drop destination
            Section("文件夹（支持拖拽会话归类）") {
                Button {
                    selectedFolderId = nil
                } label: {
                    HStack {
                        Image(systemName: "tray.full.fill")
                            .foregroundStyle(DS.Color.accent)
                        Text("全部会话")
                        Spacer()
                        if selectedFolderId == nil {
                            Image(systemName: "checkmark").foregroundStyle(DS.Color.accent)
                        }
                    }
                }
                .foregroundStyle(.primary)

                ForEach(folders) { folder in
                    HStack(spacing: DS.Space.s8) {
                        Image(systemName: folder.icon)
                            .foregroundStyle(DS.Color.accent)
                        Text(folder.name)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        if selectedFolderId == folder.id {
                            Image(systemName: "checkmark").foregroundStyle(DS.Color.accent)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        DSHaptics.impact(.light)
                        selectedFolderId = folder.id
                    }
                    .dropDestination(for: String.self) { droppedSessionIds, _ in
                        guard !isWorking, let sid = droppedSessionIds.first,
                              sessions.contains(where: { $0.sessionId == sid }) else { return false }
                        Task {
                        await move(sid, to: folder)
                        }
                        return true
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task {
                                await mutate {
                                    try await host.deleteOrganizerFolder(id: folder.id)
                                    if selectedFolderId == folder.id { selectedFolderId = nil }
                                }
                            }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }

            // Tag filter strip
            if !allTags.isEmpty {
                Section("标签筛选") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s8) {
                            DSActionButton("全部标签", variant: selectedTag == nil ? .prominent : .chip) {
                                selectedTag = nil
                            }
                            ForEach(allTags, id: \.self) { tag in
                                DSActionButton("#\(tag)", variant: selectedTag == tag ? .prominent : .chip) {
                                    selectedTag = (selectedTag == tag) ? nil : tag
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            // Draggable sessions + export actions
            Section("会话列表（\(filteredSessions.count)）") {
                if filteredSessions.isEmpty {
                    Text("当前筛选下暂无会话")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredSessions) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.title.isEmpty ? item.sessionId : item.title)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Menu {
                                    Button {
                                        Task { await export(sessionId: item.sessionId, format: "markdown") }
                                    } label: {
                                        Label("导出 Markdown（含工具记录）", systemImage: "doc.plaintext")
                                    }
                                    Button {
                                        Task { await export(sessionId: item.sessionId, format: "html-pdf") }
                                    } label: {
                                        Label("导出 PDF（含工具记录）", systemImage: "doc.richtext")
                                    }
                                    ForEach(folders) { folder in
                                        Button {
                                            Task {
                                                await move(item.sessionId, to: folder)
                                            }
                                        } label: {
                                            Label("移至「\(folder.name)」", systemImage: "folder")
                                        }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(DS.Color.accent)
                                        .frame(minWidth: DS.Space.minTap, minHeight: 32)
                                }
                            }
                            if !item.tags.isEmpty {
                                Text(item.tags.map { "#\($0)" }.joined(separator: "  "))
                                    .font(.caption2)
                                    .foregroundStyle(DS.Color.statusRunning)
                            }
                        }
                        .draggable(item.sessionId)
                    }
                }
            }

            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(statusIsError ? DS.Color.statusDanger : DS.Color.statusRunning)
                }
            }
        }
        .disabled(isWorking)
        .navigationTitle("会话整理与导出")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                DSActionButton("新建文件夹", icon: "folder.badge.plus", variant: .glass) {
                    showCreateFolder = true
                }
            }
        }
        .alert("新建会话文件夹", isPresented: $showCreateFolder) {
            TextField("例如：架构研究、日常工作", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Task {
                    await mutate {
                        try await host.createOrganizerFolder(name: name)
                        newFolderName = ""
                    }
                }
            }
        }
        .fileExporter(isPresented: $showExporter, document: exportDocument,
                      contentType: exportType, defaultFilename: exportFilename) { result in
            switch result {
            case .success:
                statusIsError = false
                statusBanner = "已保存：\(exportFilename)"
                DSHaptics.notify(.success)
            case .failure(let error):
                statusIsError = true
                statusBanner = "保存失败：\(error.localizedDescription)"
                DSHaptics.notify(.error)
            }
            exportDocument = nil
        }
        .task { _ = await reloadData() }
        .refreshable { _ = await reloadData() }
    }

    private func reloadData() async -> Bool {
        do {
            let loadedFolders = try await host.listOrganizerFolders()
            let loadedSessions = try await host.listOrganizedSessions()
            try Task.checkCancellation()
            folders = loadedFolders
            sessions = loadedSessions
            return true
        } catch {
            if !Task.isCancelled {
                statusBanner = "无法刷新列表，保留上次内容：\(error.localizedDescription)"
                statusIsError = true
            }
            return false
        }
    }

    private func export(sessionId: String, format: String) async {
        guard !isWorking, !showExporter else { return }
        isWorking = true
        defer { isWorking = false }
        guard let result = await host.exportOrganizedSession(sessionId: sessionId, format: format) else {
            statusIsError = true
            statusBanner = "导出失败，请确认会话已写入索引"
            return
        }
        if format == "html-pdf" {
            #if canImport(UIKit)
            let pdfData = Self.renderHTMLToPDF(html: result.content)
            exportDocument = OrganizerExportDocument(bytes: pdfData)
            exportType = .pdf
            #endif
        } else {
            exportDocument = OrganizerExportDocument(bytes: Data(result.content.utf8))
            exportType = UTType(filenameExtension: "md") ?? .plainText
        }
        exportFilename = URL(fileURLWithPath: result.filename).lastPathComponent
        statusBanner = "已生成文件，请选择保存位置。"
        statusIsError = false
        showExporter = true
    }

    @MainActor
    private func move(_ sessionId: String, to folder: SessionFolderRecord) async {
        await mutate {
            try await host.assignSession(sessionId, toFolder: folder.id)
        }
    }

    @MainActor
    private func mutate(_ action: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await action()
            if await reloadData() {
                statusBanner = "操作已保存。"
                statusIsError = false
            } else {
                statusBanner = "操作已保存，但列表刷新失败。请下拉重试。"
                statusIsError = true
            }
            DSHaptics.notify(.success)
        } catch {
            statusBanner = "操作失败：\(error.localizedDescription)"
            statusIsError = true
            DSHaptics.notify(.error)
        }
    }

    #if canImport(UIKit)
    static func renderHTMLToPDF(html: String) -> Data {
        let formatter = UIMarkupTextPrintFormatter(markupText: html)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        let pageRect = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4
        let printable = pageRect.insetBy(dx: 36, dy: 36)
        renderer.setValue(NSValue(cgRect: pageRect), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: printable), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, pageRect, nil)
        for i in 0..<max(1, renderer.numberOfPages) {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: i, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }
    #endif
}

/// Exports the generated bytes, including binary PDF, instead of presenting
/// the source HTML in a text-only sheet.
struct OrganizerExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        bytes = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

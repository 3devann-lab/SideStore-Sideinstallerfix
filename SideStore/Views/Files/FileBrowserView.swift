//
//  FileBrowserView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import QuickLook
import UniformTypeIdentifiers

struct FilesRootView: View {
    var body: some View {
        NavigationView {
            FolderView(url: FileOps.documents, title: NSLocalizedString("Files", comment: ""))
        }
        .navigationViewStyle(.stack)
    }
}

struct FolderView: View {
    let title: String
    @StateObject private var model: FolderModel

    @State private var searchText = ""
    @State private var showImporter = false
    @State private var previewURL: URL?
    @State private var pendingDelete: FileEntry?
    @State private var hexURL: URL?
    @State private var showBatch = false

    init(url: URL, title: String? = nil) {
        self.title = title ?? url.lastPathComponent
        _model = StateObject(wrappedValue: FolderModel(url: url))
    }

    private var filtered: [FileEntry] {
        guard !searchText.isEmpty else { return model.entries }
        return model.entries.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        dialogs(listing)
            .onAppear { model.reload() }
    }

    private var listing: some View {
        ZStack {
            SideStoreBackground()

            if model.entries.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { entry in
                            row(for: entry)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .refreshable { model.reload() }
            }

            if let message = model.busyMessage {
                busyOverlay(message)
            }

            NavigationLink(isActive: Binding(get: { hexURL != nil }, set: { if !$0 { hexURL = nil } })) {
                if let hexURL { HexViewerView(url: hexURL) }
            } label: { EmptyView() }
        }
        .navigationTitle(title)
        .searchable(text: $searchText)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) { addMenu }
        }
    }

    private var ipaURLs: [URL] {
        model.entries.filter { $0.kind == .ipa }.map(\.url)
    }

    private var previewBinding: Binding<PreviewItem?> {
        Binding(get: { previewURL.map(PreviewItem.init) }, set: { previewURL = $0?.url })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }

    private func dialogs<Content: View>(_ content: Content) -> some View {
        let imported = content
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.importItems(urls) }
            }
            .sheet(item: previewBinding) { item in
                QuickLookPreview(url: item.url).ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showBatch) {
                BatchInstallView(urls: ipaURLs) { showBatch = false }
            }
        let confirmed = imported
            .confirmationDialog(NSLocalizedString("Delete this item?", comment: ""), isPresented: deleteBinding,
                                titleVisibility: .visible, presenting: pendingDelete) { entry in
                SwiftUI.Button(NSLocalizedString("Delete", comment: ""), role: .destructive) { model.delete(entry) }
            } message: { entry in
                Text(entry.name)
            }
        return confirmed
            .alert(NSLocalizedString("Something went wrong", comment: ""), isPresented: errorBinding) {
                SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    private var addMenu: some View {
        Menu {
            SwiftUI.Button { showImporter = true } label: {
                Label(NSLocalizedString("Import Files", comment: ""), systemImage: "square.and.arrow.down")
            }
            SwiftUI.Button {
                UIGlass.prompt(title: NSLocalizedString("New Folder", comment: ""), text: NSLocalizedString("New Folder", comment: ""),
                               action: NSLocalizedString("Create", comment: "")) { model.createFolder(named: $0) }
            } label: {
                Label(NSLocalizedString("New Folder", comment: ""), systemImage: "folder.badge.plus")
            }
            SwiftUI.Button {
                UIGlass.prompt(title: NSLocalizedString("New Text File", comment: ""), text: "untitled.txt",
                               action: NSLocalizedString("Create", comment: "")) { model.createTextFile(named: $0) }
            } label: {
                Label(NSLocalizedString("New Text File", comment: ""), systemImage: "doc.badge.plus")
            }
            if ipaURLs.count > 1 {
                SwiftUI.Button { showBatch = true } label: {
                    Label(String(format: NSLocalizedString("Install Several IPAs (%d)", comment: ""), ipaURLs.count), systemImage: "square.stack.3d.down.right")
                }
            }
            Picker(NSLocalizedString("Sort By", comment: ""), selection: $model.sort) {
                ForEach(FileSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray")
                .font(.system(size: 46, weight: .light))
                .foregroundColor(.secondary)
            Text(NSLocalizedString("This folder is empty", comment: ""))
                .font(.headline)
            Text(NSLocalizedString("Import IPAs, zips or any file to edit them here.", comment: ""))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            SwiftUI.Button { showImporter = true } label: {
                Label(NSLocalizedString("Import Files", comment: ""), systemImage: "square.and.arrow.down")
            }
            .glassButton(prominent: true)
        }
        .padding(32)
    }

    private func busyOverlay(_ message: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(message).font(.subheadline.weight(.semibold))
        }
        .padding(24)
        .glassCard(cornerRadius: 20)
    }

    @ViewBuilder
    private func row(for entry: FileEntry) -> some View {
        switch entry.kind {
        case .folder, .bundle:
            NavigationLink(destination: FolderView(url: entry.url)) { FileRow(entry: entry) }
                .buttonStyle(.plain)
                .contextMenu { menu(for: entry) }
        case .ipa:
            NavigationLink(destination: IPAEditorView(ipaURL: entry.url)) { FileRow(entry: entry) }
                .buttonStyle(.plain)
                .contextMenu { menu(for: entry) }
        case .text, .plist:
            NavigationLink(destination: TextFileEditorView(url: entry.url)) { FileRow(entry: entry) }
                .buttonStyle(.plain)
                .contextMenu { menu(for: entry) }
        case .archive:
            SwiftUI.Button { model.unzip(entry) } label: { FileRow(entry: entry) }
                .buttonStyle(.plain)
                .contextMenu { menu(for: entry) }
        case .image, .other:
            SwiftUI.Button { previewURL = entry.url } label: { FileRow(entry: entry) }
                .buttonStyle(.plain)
                .contextMenu { menu(for: entry) }
        }
    }

    @ViewBuilder
    private func menu(for entry: FileEntry) -> some View {
        if entry.kind == .ipa || entry.ext == "app" {
            SwiftUI.Button { FileOps.install(entry.url) } label: {
                Label(NSLocalizedString("Install", comment: ""), systemImage: "arrow.down.app")
            }
        }
        if entry.kind == .ipa || entry.kind == .archive {
            SwiftUI.Button { model.unzip(entry) } label: {
                Label(NSLocalizedString("Extract", comment: ""), systemImage: "archivebox")
            }
        }
        if entry.kind == .folder && FileManager.default.fileExists(atPath: entry.url.appendingPathComponent("Payload").path) {
            SwiftUI.Button { model.compress(entry, asIPA: true) } label: {
                Label(NSLocalizedString("Pack as IPA", comment: ""), systemImage: "shippingbox")
            }
        }
        if entry.kind != .archive && entry.kind != .ipa {
            SwiftUI.Button { model.compress(entry) } label: {
                Label(NSLocalizedString("Compress", comment: ""), systemImage: "doc.zipper")
            }
        }
        if !entry.isDirectory && entry.kind != .text && entry.kind != .plist {
            SwiftUI.Button { previewURL = entry.url } label: {
                Label(NSLocalizedString("Quick Look", comment: ""), systemImage: "eye")
            }
        }
        if !entry.isDirectory {
            SwiftUI.Button { hexURL = entry.url } label: {
                Label(NSLocalizedString("Hex View", comment: ""), systemImage: "number.square")
            }
        }
        if entry.kind == .ipa && ipaURLs.count > 1 {
            SwiftUI.Button { showBatch = true } label: {
                Label(NSLocalizedString("Install Several…", comment: ""), systemImage: "square.stack.3d.down.right")
            }
        }
        SwiftUI.Button {
            UIGlass.prompt(title: NSLocalizedString("Rename", comment: ""), text: entry.name,
                           action: NSLocalizedString("Rename", comment: "")) { model.rename(entry, to: $0) }
        } label: {
            Label(NSLocalizedString("Rename", comment: ""), systemImage: "pencil")
        }
        SwiftUI.Button { model.duplicate(entry) } label: {
            Label(NSLocalizedString("Duplicate", comment: ""), systemImage: "plus.square.on.square")
        }
        SwiftUI.Button { UIGlass.share([entry.url]) } label: {
            Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
        }
        SwiftUI.Button(role: .destructive) { pendingDelete = entry } label: {
            Label(NSLocalizedString("Delete", comment: ""), systemImage: "trash")
        }
    }
}

private struct PreviewItem: Identifiable {
    let url: URL
    var id: URL { url }
}

struct FileRow: View {
    let entry: FileEntry

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: entry.icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 42, height: 42)
                .background(entry.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 8)
            if entry.isDirectory || entry.kind == .ipa || entry.kind == .text || entry.kind == .plist {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var subtitle: String {
        var parts: [String] = []
        if !entry.isDirectory { parts.append(FileOps.formattedSize(entry.size)) }
        if let date = entry.modified {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        if entry.kind == .archive { parts.append(NSLocalizedString("Tap to extract", comment: "")) }
        return parts.joined(separator: " · ")
    }
}

struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
#endif

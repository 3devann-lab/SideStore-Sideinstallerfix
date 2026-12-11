//
//  TextFileEditorView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

struct TextFileEditorView: View {
    let url: URL
    var onSave: (() -> Void)? = nil

    @State private var text = ""
    @State private var original = ""
    @State private var plistFormat: PropertyListSerialization.PropertyListFormat?
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var savedBanner = false

    private static let maxEditableSize = 8 * 1024 * 1024

    init(url: URL, onSave: (() -> Void)? = nil) {
        self.url = url
        self.onSave = onSave
    }

    var body: some View {
        editorWithChrome
            .alert(NSLocalizedString("Couldn't Save", comment: ""), isPresented: saveErrorBinding) {
                SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .onAppear(perform: load)
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
    }

    private var editorWithChrome: some View {
        content
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .overlay(alignment: .top) { banner }
    }

    @ViewBuilder
    private var content: some View {
        if let loadError {
            VStack(spacing: 12) {
                Image(systemName: "doc.questionmark")
                    .font(.system(size: 44, weight: .light))
                    .foregroundColor(.secondary)
                Text(loadError)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
            }
            .padding(32)
        } else {
            TextEditor(text: $text)
                .font(.system(.footnote, design: .monospaced))
                .disableAutocorrection(true)
                .autocapitalization(.none)
                .padding(.horizontal, 8)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            HStack(spacing: 10) {
                if let plistFormat {
                    Text(plistFormat == .binary ? "Binary plist" : "XML plist")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                SwiftUI.Button(NSLocalizedString("Save", comment: "")) { save() }
                    .disabled(loadError != nil || text == original)
            }
        }
    }

    @ViewBuilder
    private var banner: some View {
        if savedBanner {
            Label(NSLocalizedString("Saved", comment: ""), systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassCard(cornerRadius: 20, tint: .green)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else {
            loadError = NSLocalizedString("This file couldn't be read.", comment: "")
            return
        }
        guard data.count <= Self.maxEditableSize else {
            loadError = NSLocalizedString("This file is too large to edit here.", comment: "")
            return
        }

        var format = PropertyListSerialization.PropertyListFormat.xml
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
           format != .openStep,
           ["plist", "entitlements", "strings"].contains(url.pathExtension.lowercased()) || format == .binary,
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
           let string = String(data: xml, encoding: .utf8) {
            plistFormat = format
            text = string
        } else if let string = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
            text = string
        } else {
            loadError = NSLocalizedString("This file isn't text. Use Quick Look to view it.", comment: "")
            return
        }
        original = text
    }

    private func save() {
        do {
            let data: Data
            if let plistFormat {
                guard let xml = text.data(using: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
                let plist = try PropertyListSerialization.propertyList(from: xml, options: [], format: nil)
                data = try PropertyListSerialization.data(fromPropertyList: plist, format: plistFormat, options: 0)
            } else {
                guard let encoded = text.data(using: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
                data = encoded
            }
            try data.write(to: url, options: .atomic)
            original = text
            onSave?()
            withAnimation { savedBanner = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                withAnimation { savedBanner = false }
            }
        } catch {
            saveError = plistFormat != nil
                ? String(format: NSLocalizedString("The plist isn't valid: %@", comment: ""), error.localizedDescription)
                : error.localizedDescription
        }
    }
}
#endif

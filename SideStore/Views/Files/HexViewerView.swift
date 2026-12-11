//
//  HexViewerView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

final class HexSource {
    let url: URL
    let size: Int
    private let handle: FileHandle?
    private var cache: [Int: Data] = [:]
    private let chunk = 64 * 1024

    init(url: URL) {
        self.url = url
        handle = try? FileHandle(forReadingFrom: url)
        size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    deinit { try? handle?.close() }

    func bytes(at offset: Int, count: Int) -> [UInt8] {
        let index = offset / chunk
        let data: Data
        if let cached = cache[index] {
            data = cached
        } else {
            try? handle?.seek(toOffset: UInt64(index * chunk))
            data = (try? handle?.read(upToCount: chunk)) ?? Data()
            if cache.count > 32 { cache.removeAll() }
            cache[index] = data
        }
        let start = offset - index * chunk
        guard start < data.count else { return [] }
        let end = min(start + count, data.count)
        return Array(data[data.startIndex + start..<data.startIndex + end])
    }
}

struct HexViewerView: View {
    private let source: HexSource
    @State private var jumpText = ""
    @State private var target: Int?

    init(url: URL) {
        source = HexSource(url: url)
    }

    private var rowCount: Int { (source.size + 15) / 16 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "number").foregroundColor(.secondary)
                TextField(NSLocalizedString("Go to offset (hex)", comment: ""), text: $jumpText)
                    .font(.system(.body, design: .monospaced))
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .onSubmit(jump)
                Text(FileOps.formattedSize(Int64(source.size)))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(12)
            .glassCard(cornerRadius: 16)
            .padding(12)

            ScrollViewReader { proxy in
                ScrollView([.vertical]) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<rowCount, id: \.self) { row in
                            line(row).id(row)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 20)
                }
                .onChange(of: target) { value in
                    guard let value else { return }
                    withAnimation { proxy.scrollTo(value, anchor: .top) }
                }
            }
        }
        .background(SideStoreBackground())
        .navigationTitle(source.url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func jump() {
        let cleaned = jumpText.lowercased().replacingOccurrences(of: "0x", with: "")
        guard let offset = Int(cleaned, radix: 16), offset >= 0, offset < max(source.size, 1) else { return }
        target = offset / 16
    }

    private func line(_ row: Int) -> some View {
        let bytes = source.bytes(at: row * 16, count: 16)
        let hex = (0..<16).map { $0 < bytes.count ? String(format: "%02X", bytes[$0]) : "  " }
        let grouped = hex[0..<8].joined(separator: " ") + "  " + hex[8..<16].joined(separator: " ")
        let ascii = String(bytes.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
        return HStack(spacing: 10) {
            Text(String(format: "%08X", row * 16)).foregroundColor(.sideStorePrimary)
            Text(grouped)
            Text(ascii).foregroundColor(.secondary)
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
        .fixedSize()
    }
}

struct IconCropView: View {
    let image: UIImage
    let onDone: (UIImage) -> Void
    let onCancel: () -> Void

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var cornerPreview = true

    init(image: UIImage, onDone: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
        self.image = image
        self.onDone = onDone
        self.onCancel = onCancel
    }

    private let side: CGFloat = 280

    private var baseSize: CGSize {
        let fill = max(side / max(image.size.width, 1), side / max(image.size.height, 1))
        return CGSize(width: image.size.width * fill, height: image.size.height * fill)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 24) {
                Text(NSLocalizedString("Pinch to zoom, drag to move.", comment: ""))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: baseSize.width * scale, height: baseSize.height * scale)
                        .offset(offset)
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: cornerPreview ? side * 0.2237 : 0, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: cornerPreview ? side * 0.2237 : 0, style: .continuous).stroke(Color.white.opacity(0.4), lineWidth: 1))
                .contentShape(Rectangle())
                .gesture(dragGesture.simultaneously(with: zoomGesture))

                Toggle(NSLocalizedString("Preview icon corners", comment: ""), isOn: $cornerPreview)
                    .tint(.sideStorePrimary)
                    .padding(.horizontal, 40)
                SwiftUI.Button(NSLocalizedString("Reset", comment: "")) {
                    withAnimation { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero }
                }
                .glassButton()
                Spacer()
            }
            .padding(.top, 30)
            .frame(maxWidth: .infinity)
            .background(SideStoreBackground())
            .navigationTitle(NSLocalizedString("Crop Icon", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SwiftUI.Button(NSLocalizedString("Cancel", comment: ""), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SwiftUI.Button(NSLocalizedString("Use", comment: "")) { onDone(render()) }
                }
            }
        }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = clamp(CGSize(width: lastOffset.width + value.translation.width,
                                      height: lastOffset.height + value.translation.height))
            }
            .onEnded { _ in lastOffset = offset }
    }

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = min(max(lastScale * value, 1), 6)
                offset = clamp(offset)
            }
            .onEnded { _ in
                lastScale = scale
                lastOffset = offset
            }
    }

    private func clamp(_ proposed: CGSize) -> CGSize {
        let maxX = max(0, (baseSize.width * scale - side) / 2)
        let maxY = max(0, (baseSize.height * scale - side) / 2)
        return CGSize(width: min(max(proposed.width, -maxX), maxX), height: min(max(proposed.height, -maxY), maxY))
    }

    private func render() -> UIImage {
        let output: CGFloat = 1024
        let ratio = output / side
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: output, height: output), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: output, height: output))
            let width = baseSize.width * scale * ratio
            let height = baseSize.height * scale * ratio
            let x = (output - width) / 2 + offset.width * ratio
            let y = (output - height) / 2 + offset.height * ratio
            image.draw(in: CGRect(x: x, y: y, width: width, height: height))
        }
    }
}
#endif

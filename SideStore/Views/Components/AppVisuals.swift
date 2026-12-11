//
//  AppVisuals.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UIKit
import CoreImage

final class IconColorCache: @unchecked Sendable {
    static let shared = IconColorCache()

    private let cache = NSCache<NSString, UIColor>()
    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    func cachedColor(for key: String) -> UIColor? {
        cache.object(forKey: key as NSString)
    }

    func color(for image: UIImage, key: String) -> UIColor {
        if let cached = cache.object(forKey: key as NSString) { return cached }
        let color = dominantColor(of: image) ?? .altPrimary
        cache.setObject(color, forKey: key as NSString)
        return color
    }

    private func dominantColor(of image: UIImage) -> UIColor? {
        guard let cgImage = image.cgImage else { return nil }
        let size = 24
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        let pixels = data.bindMemory(to: UInt8.self, capacity: size * size * 4)

        var buckets: [Int: (count: Double, r: Double, g: Double, b: Double)] = [:]
        for index in 0..<(size * size) {
            let offset = index * 4
            let alpha = Double(pixels[offset + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = Double(pixels[offset]) / 255 / alpha
            let g = Double(pixels[offset + 1]) / 255 / alpha
            let b = Double(pixels[offset + 2]) / 255 / alpha
            let maxValue = max(r, g, b)
            let minValue = min(r, g, b)
            let saturation = maxValue == 0 ? 0 : (maxValue - minValue) / maxValue
            let weight = 0.2 + saturation * 2 + (maxValue > 0.15 ? 0.5 : 0)
            let key = (Int(r * 5) << 6) | (Int(g * 5) << 3) | Int(b * 5)
            var bucket = buckets[key] ?? (0, 0, 0, 0)
            bucket.count += weight
            bucket.r += r * weight
            bucket.g += g * weight
            bucket.b += b * weight
            buckets[key] = bucket
        }
        guard let best = buckets.values.max(by: { $0.count < $1.count }), best.count > 0 else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        let color = UIColor(red: best.r / best.count, green: best.g / best.count, blue: best.b / best.count, alpha: 1)
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return UIColor(hue: hue, saturation: min(max(saturation, 0.35), 0.9), brightness: min(max(brightness, 0.45), 0.92), alpha: 1)
    }
}

@MainActor
final class InstalledAppIconLoader: ObservableObject {
    @Published var image: UIImage?
    @Published var color: Color = .sideStorePrimary

    private var loadedKey: String?

    func load(_ app: InstalledApp) {
        let key = app.bundleIdentifier
        guard loadedKey != key else { return }
        loadedKey = key
        Task {
            guard let icon = try? await app.loadIcon() else { return }
            self.image = icon
            let tint = await Task.detached { IconColorCache.shared.color(for: icon, key: key) }.value
            withAnimation(.easeOut(duration: 0.3)) { self.color = Color(tint) }
        }
    }
}

struct InstalledAppIcon: View {
    let app: InstalledApp
    var size: CGFloat = 44
    @StateObject private var loader = InstalledAppIconLoader()

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image).resizable()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .padding(size * 0.22)
                    .foregroundColor(.white)
                    .background(Color.sideStorePrimary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .onAppear { loader.load(app) }
    }
}

struct TintedAppCard<Content: View>: View {
    let app: InstalledApp
    let content: Content
    @StateObject private var loader = InstalledAppIconLoader()

    init(app: InstalledApp, @ViewBuilder content: () -> Content) {
        self.app = app
        self.content = content()
    }

    var body: some View {
        content
            .padding(12)
            .background(
                LinearGradient(colors: [loader.color.opacity(0.35), loader.color.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            )
            .glassCard(cornerRadius: 20, tint: loader.color)
            .onAppear { loader.load(app) }
    }
}

struct ExpiryRing: View {
    let refreshed: Date
    let expires: Date
    var lineWidth: CGFloat = 4
    var tint: Color = .sideStorePrimary

    private var fraction: Double {
        let total = max(expires.timeIntervalSince(refreshed), 1)
        return min(max(expires.timeIntervalSinceNow / total, 0), 1)
    }

    private var daysLeft: Int { max(Int(ceil(expires.timeIntervalSinceNow / 86_400)), 0) }

    private var color: Color {
        if daysLeft <= 1 { return .red }
        if daysLeft <= 2 { return .orange }
        return tint
    }

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(fraction))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(daysLeft)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(color)
        }
        .animation(.easeOut(duration: 0.6), value: fraction)
    }
}
#endif

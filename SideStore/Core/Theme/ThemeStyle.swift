//
//  ThemeStyle.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UIKit

struct AppTheme: Identifiable, Equatable {
    enum Backdrop: String { case aurora, midnight, mono }

    let id: String
    let name: String
    let accentHex: String
    let secondaryHex: String
    let backdrop: Backdrop
    let forceDark: Bool

    var accent: Color { Color(UIColor(hex: accentHex) ?? .defaultAltPrimary) }
    var secondary: Color { Color(UIColor(hex: secondaryHex) ?? .defaultAltPrimary) }

    static let all: [AppTheme] = [
        AppTheme(id: "purple", name: "Purple Glass", accentHex: "#8B5CF6", secondaryHex: "#EC4899", backdrop: .aurora, forceDark: false),
        AppTheme(id: "midnight", name: "Midnight", accentHex: "#A78BFA", secondaryHex: "#312E81", backdrop: .midnight, forceDark: true),
        AppTheme(id: "sunset", name: "Sunset", accentHex: "#F97316", secondaryHex: "#EC4899", backdrop: .aurora, forceDark: false),
        AppTheme(id: "mint", name: "Mint", accentHex: "#10B981", secondaryHex: "#06B6D4", backdrop: .aurora, forceDark: false),
        AppTheme(id: "ocean", name: "Ocean", accentHex: "#3B82F6", secondaryHex: "#22D3EE", backdrop: .aurora, forceDark: false),
        AppTheme(id: "mono", name: "Mono", accentHex: "#8E8E93", secondaryHex: "#48484A", backdrop: .mono, forceDark: false),
        AppTheme(id: "classic", name: "Classic", accentHex: "#19D3B5", secondaryHex: "#19D3B5", backdrop: .aurora, forceDark: false),
    ]
}

@MainActor
final class ThemeStyle: ObservableObject {
    static let shared = ThemeStyle()

    @Published private(set) var themeID: String
    @Published private(set) var secondary: Color
    @Published private(set) var backdrop: AppTheme.Backdrop
    @Published private(set) var forceDark: Bool

    private init() {
        let defaults = UserDefaults.standard
        themeID = defaults.string(forKey: "sideStoreThemeID") ?? "custom"
        let secondaryHex = defaults.string(forKey: "sideStoreThemeSecondary")
        secondary = secondaryHex.flatMap { UIColor(hex: $0) }.map { Color($0) } ?? .sideStorePrimary
        backdrop = AppTheme.Backdrop(rawValue: defaults.string(forKey: "sideStoreThemeBackdrop") ?? "") ?? .aurora
        forceDark = defaults.bool(forKey: "sideStoreThemeForceDark")
        NotificationCenter.default.addObserver(forName: ThemeManager.themeDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send() }
        }
    }

    var current: AppTheme? { AppTheme.all.first { $0.id == themeID } }

    func apply(_ theme: AppTheme) {
        let defaults = UserDefaults.standard
        defaults.set(theme.id, forKey: "sideStoreThemeID")
        defaults.set(theme.secondaryHex, forKey: "sideStoreThemeSecondary")
        defaults.set(theme.backdrop.rawValue, forKey: "sideStoreThemeBackdrop")
        defaults.set(theme.forceDark, forKey: "sideStoreThemeForceDark")
        themeID = theme.id
        secondary = theme.secondary
        backdrop = theme.backdrop
        forceDark = theme.forceDark
        if let color = UIColor(hex: theme.accentHex) { ThemeManager.shared.primaryColor = color }
        applyToWindows()
    }

    func applyToWindows() {
        let style: UIUserInterfaceStyle = forceDark ? .dark : .unspecified
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
                window.tintColor = ThemeManager.shared.primaryColor
            }
        }
    }

    static func applyGlobalAppearance() {
        func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
            return UIFont(descriptor: descriptor, size: size)
        }
        let navigation = UINavigationBar.appearance()
        navigation.largeTitleTextAttributes = [.font: rounded(34, .bold)]
        navigation.titleTextAttributes = [.font: rounded(17, .semibold)]

        if #unavailable(iOS 26.0) {
            let tabAppearance = UITabBarAppearance()
            tabAppearance.configureWithDefaultBackground()
            tabAppearance.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
            UITabBar.appearance().standardAppearance = tabAppearance
            UITabBar.appearance().scrollEdgeAppearance = tabAppearance
        }
    }
}

struct ThemeGalleryView: View {
    @ObservedObject private var style = ThemeStyle.shared

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        ToolScreen(NSLocalizedString("Themes", comment: "")) {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(AppTheme.all) { theme in
                    SwiftUI.Button {
                        withAnimation(.easeInOut(duration: 0.35)) { style.apply(theme) }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    } label: {
                        preview(theme)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(NSLocalizedString("A theme sets the accent color, the background glow and, for Midnight, a pure black dark mode that saves battery on OLED screens. You can still fine-tune the accent in Settings.", comment: ""))
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)
        }
    }

    private func preview(_ theme: AppTheme) -> some View {
        let selected = style.themeID == theme.id
        return VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.backdrop == .midnight ? Color.black : Color(UIColor.secondarySystemBackground))
                Circle().fill(theme.accent.opacity(0.7)).frame(width: 70).blur(radius: 22).offset(x: 30, y: -20)
                Circle().fill(theme.secondary.opacity(0.6)).frame(width: 60).blur(radius: 22).offset(x: -30, y: 22)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(theme.accent).frame(width: 46, height: 10)
                    Capsule().fill(Color.primary.opacity(0.25)).frame(width: 70, height: 8)
                    Capsule().fill(Color.primary.opacity(0.15)).frame(width: 54, height: 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .environment(\.colorScheme, theme.forceDark ? .dark : .light)

            HStack {
                Text(theme.name).font(.callout.weight(.semibold)).foregroundColor(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill").foregroundColor(theme.accent) }
            }
        }
        .padding(10)
        .glassCard(cornerRadius: 24, tint: selected ? theme.accent : nil)
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(selected ? theme.accent : .clear, lineWidth: 2)
        )
    }
}
#endif

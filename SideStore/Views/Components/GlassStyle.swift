//
//  GlassStyle.swift
//  SideStore
//

import SwiftUI
import UIKit

extension Color {
    static var sideStorePrimary: Color { Color(UIColor.altPrimary) }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, tvOS 26.0, *) {
            content.glassEffect(tint.map { Glass.regular.tint($0.opacity(0.25)) } ?? .regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
    }
}

struct GlassButtonModifier: ViewModifier {
    var prominent: Bool = false
    var tint: Color = .sideStorePrimary

    func body(content: Content) -> some View {
        if #available(iOS 26.0, tvOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent).tint(tint)
            } else {
                content.buttonStyle(.glass).tint(tint)
            }
        } else {
            content
                .buttonStyle(.plain)
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
                .background(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(.ultraThinMaterial),
                            in: Capsule(style: .continuous))
                .foregroundColor(prominent ? .white : tint)
        }
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 22, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func glassButton(prominent: Bool = false, tint: Color = .sideStorePrimary) -> some View {
        modifier(GlassButtonModifier(prominent: prominent, tint: tint))
    }
}

struct SideStoreBackground: View {
    #if os(iOS)
    @ObservedObject private var style = ThemeStyle.shared
    #endif

    var body: some View {
        #if os(iOS)
        switch style.backdrop {
        case .midnight:
            ZStack {
                Color.black
                Circle()
                    .fill(Color.sideStorePrimary.opacity(0.18))
                    .frame(width: 360, height: 360)
                    .blur(radius: 120)
                    .offset(x: 150, y: -300)
            }
            .ignoresSafeArea()
        case .mono:
            Color(UIColor.systemGroupedBackground).ignoresSafeArea()
        case .aurora:
            aurora(secondary: style.themeID == "custom" ? .sideStorePrimary : style.secondary)
        }
        #else
        aurora(secondary: .sideStorePrimary)
        #endif
    }

    private func aurora(secondary: Color) -> some View {
        ZStack {
            Color(UIColor.systemBackground)
            LinearGradient(colors: [Color.sideStorePrimary.opacity(0.35), Color.sideStorePrimary.opacity(0.05), .clear],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(Color.sideStorePrimary.opacity(0.25))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: 140, y: -260)
            Circle()
                .fill(secondary.opacity(0.18))
                .frame(width: 280, height: 280)
                .blur(radius: 100)
                .offset(x: -150, y: 320)
        }
        .ignoresSafeArea()
    }
}

enum UIGlass {
    static func apply(to effectView: UIVisualEffectView?, cornerRadius: CGFloat? = nil) {
        guard let effectView else { return }
        if #available(iOS 26.0, tvOS 26.0, *) {
            effectView.effect = UIGlassEffect()
            if let cornerRadius {
                effectView.layer.cornerRadius = cornerRadius
                effectView.layer.cornerCurve = .continuous
                effectView.clipsToBounds = true
            }
        }
    }

    @MainActor
    static func topViewController() -> UIViewController? {
        var top = UIApplication.shared.alt_keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    @MainActor
    static func prompt(title: String, message: String? = nil, text: String = "", placeholder: String? = nil,
                       action: String = NSLocalizedString("OK", comment: ""), completion: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = text
            field.placeholder = placeholder
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: .default) { _ in
            let value = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !value.isEmpty { completion(value) }
        })
        topViewController()?.present(alert, animated: true)
    }

    #if os(iOS)
    @MainActor
    static func share(_ items: [Any]) {
        guard let top = topViewController() else { return }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        top.present(controller, animated: true)
    }
    #endif
}

//
//  SetupPage.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

struct SetupAction {
    let title: String
    var enabled = true
    var busy = false
    let action: () -> Void
}

struct SetupPage<Content: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let primary: SetupAction?
    let secondary: SetupAction?
    let content: Content

    init(icon: String, tint: Color, title: String, subtitle: String,
         primary: SetupAction? = nil, secondary: SetupAction? = nil,
         @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.primary = primary
        self.secondary = secondary
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 22) {
                    SetupIcon(symbol: icon, tint: tint)
                        .padding(.top, 36)
                    VStack(spacing: 10) {
                        Text(title)
                            .font(.system(size: 32, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text(subtitle)
                            .font(.body)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 28)
                    content
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
            }
            VStack(spacing: 14) {
                if let primary {
                    SwiftUI.Button(action: primary.action) {
                        HStack(spacing: 8) {
                            if primary.busy { ProgressView().tint(.white) }
                            Text(primary.title)
                        }
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(primary.enabled ? tint : Color.gray.opacity(0.45),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .disabled(!primary.enabled || primary.busy)
                }
                if let secondary {
                    SwiftUI.Button(action: secondary.action) {
                        Text(secondary.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tint)
                    }
                    .disabled(!secondary.enabled)
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }
}

struct SetupIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 108, height: 108)
                .shadow(color: tint.opacity(0.35), radius: 18, y: 8)
            Image(systemName: symbol)
                .font(.system(size: 50, weight: .semibold))
                .foregroundColor(.white)
        }
    }
}

struct SetupBullet: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct SetupCheckRow: View {
    enum Status { case done, waiting, failed, idle }

    let title: String
    let detail: String
    let state: Status

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                switch state {
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                case .waiting:
                    ProgressView()
                case .failed:
                    Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                case .idle:
                    Image(systemName: "circle").foregroundColor(.secondary)
                }
            }
            .font(.title3)
            .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .animation(.easeInOut, value: state)
    }
}

struct SetupProgressDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Color.accentColor : Color.primary.opacity(0.18))
                    .frame(width: index == current ? 18 : 7, height: 7)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: current)
    }
}
#endif

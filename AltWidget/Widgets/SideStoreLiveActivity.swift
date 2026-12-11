//
//  SideStoreLiveActivity.swift
//  AltWidgetExtension
//

import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit

@available(iOSApplicationExtension 16.1, *)
struct SideStoreLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SideStoreActivityAttributes.self) { context in
            LiveActivityLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let accent = Color(UIColor(hexString: context.attributes.accentHex) ?? .systemTeal)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveActivitySymbol(kind: context.attributes.kind, state: context.state, accent: accent)
                        .frame(width: 44, height: 44)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveActivityTrailing(state: context.state, accent: accent)
                        .font(.title3.weight(.bold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.title).font(.headline).lineLimit(1)
                        Text(context.state.detail).font(.caption).foregroundColor(.secondary).lineLimit(1)
                        if context.state.code == nil {
                            ProgressView(value: min(max(context.state.progress, 0), 1))
                                .tint(context.state.failed ? .red : accent)
                        }
                    }
                }
            } compactLeading: {
                LiveActivitySymbol(kind: context.attributes.kind, state: context.state, accent: accent)
            } compactTrailing: {
                LiveActivityTrailing(state: context.state, accent: accent)
                    .font(.caption.weight(.bold))
            } minimal: {
                LiveActivityRing(progress: context.state.finished ? 1 : context.state.progress, accent: context.state.failed ? .red : accent)
            }
            .widgetURL(URL(string: "sidestore://"))
            .keylineTint(accent)
        }
    }
}

@available(iOSApplicationExtension 16.1, *)
private struct LiveActivityLockScreenView: View {
    let attributes: SideStoreActivityAttributes
    let state: SideStoreActivityAttributes.ContentState

    private var accent: Color { Color(UIColor(hexString: attributes.accentHex) ?? .systemTeal) }

    var body: some View {
        HStack(spacing: 14) {
            LiveActivitySymbol(kind: attributes.kind, state: state, accent: accent)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title)
                    .font(.headline)
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(state.detail)
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
                if let code = state.code {
                    Text(spaced(code))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                } else {
                    ProgressView(value: min(max(state.progress, 0), 1))
                        .tint(state.failed ? .red : accent)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private func spaced(_ code: String) -> String {
        code.map(String.init).joined(separator: " ")
    }
}

@available(iOSApplicationExtension 16.1, *)
private struct LiveActivitySymbol: View {
    let kind: SideStoreActivityAttributes.Kind
    let state: SideStoreActivityAttributes.ContentState
    let accent: Color

    private var name: String {
        if state.failed { return "exclamationmark.triangle.fill" }
        if state.finished { return "checkmark.circle.fill" }
        switch kind {
        case .refresh: return "arrow.triangle.2.circlepath"
        case .install: return "square.and.arrow.down.fill"
        case .pairing: return "lock.iphone"
        case .jit: return "bolt.fill"
        }
    }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .bold))
            .foregroundColor(state.failed ? .red : accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Circle().fill(accent.opacity(0.18)))
    }
}

@available(iOSApplicationExtension 16.1, *)
private struct LiveActivityTrailing: View {
    let state: SideStoreActivityAttributes.ContentState
    let accent: Color

    var body: some View {
        if let code = state.code {
            Text(code).monospacedDigit().foregroundColor(accent)
        } else if state.finished {
            Image(systemName: state.failed ? "xmark" : "checkmark").foregroundColor(state.failed ? .red : accent)
        } else {
            Text("\(Int((min(max(state.progress, 0), 1)) * 100))%").monospacedDigit().foregroundColor(accent)
        }
    }
}

private struct LiveActivityRing: View {
    let progress: Double
    let accent: Color

    var body: some View {
        ZStack {
            Circle().stroke(accent.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(2)
    }
}
#endif

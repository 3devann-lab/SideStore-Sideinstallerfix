//
//  SideloadWrappedView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import Combine

enum SideloadWrappedPresenter {
    @MainActor
    static func present(from presenter: UIViewController?) {
        guard let presenter else { return }
        if DatabaseManager.shared.isStarted {
            SideloadStats.shared.backfillIfNeeded(context: DatabaseManager.shared.viewContext)
        }
        weak var controller: UIViewController?
        let view = SideloadWrappedView(stats: SideloadStats.shared.stats()) { controller?.dismiss(animated: true) }
        let hosting = UIHostingController(rootView: view)
        hosting.modalPresentationStyle = .fullScreen
        hosting.modalTransitionStyle = .crossDissolve
        controller = hosting
        presenter.present(hosting, animated: true)
    }

    static var isWrappedSeason: Bool {
        Calendar.current.component(.month, from: Date()) == 12
    }
}

struct WrappedPersonality {
    let title: String
    let detail: String
    let icon: String
    let colors: [Color]

    init(_ stats: SideloadYearStats) {
        let hour = stats.busiestHour ?? 12
        if stats.jitLaunches >= 10 {
            title = NSLocalizedString("The Emulator Master", comment: "")
            detail = NSLocalizedString("You launched with JIT more than almost anyone.", comment: "")
            icon = "gamecontroller.fill"
            colors = [.yellow, .orange]
        } else if stats.scriptsRun >= 10 {
            title = NSLocalizedString("The Automator", comment: "")
            detail = NSLocalizedString("Why tap when a script can do it for you?", comment: "")
            icon = "curlybraces"
            colors = [.indigo, .purple]
        } else if stats.locationsSet >= 10 {
            title = NSLocalizedString("The Globetrotter", comment: "")
            detail = NSLocalizedString("Your iPhone traveled further than you did.", comment: "")
            icon = "globe.americas.fill"
            colors = [.green, .teal]
        } else if stats.installs >= 30 {
            title = NSLocalizedString("The Collector", comment: "")
            detail = NSLocalizedString("So many apps. So little home screen.", comment: "")
            icon = "square.grid.3x3.fill"
            colors = [.pink, .purple]
        } else if hour < 5 {
            title = NSLocalizedString("The Night Owl", comment: "")
            detail = NSLocalizedString("Most of your sideloading happened after midnight.", comment: "")
            icon = "moon.stars.fill"
            colors = [.indigo, .black]
        } else if stats.refreshes >= 40 {
            title = NSLocalizedString("The Keeper", comment: "")
            detail = NSLocalizedString("You never let an app expire.", comment: "")
            icon = "shield.lefthalf.filled"
            colors = [.blue, .cyan]
        } else {
            title = NSLocalizedString("The Explorer", comment: "")
            detail = NSLocalizedString("Trying new apps and seeing what sticks.", comment: "")
            icon = "safari.fill"
            colors = [.purple, .blue]
        }
    }
}

private struct WrappedPage: Identifiable {
    let id: String
    let colors: [Color]
    let view: AnyView
}

struct SideloadWrappedView: View {
    let stats: SideloadYearStats
    let dismiss: () -> Void

    @State private var index = 0
    @State private var progress: Double = 0
    @State private var paused = false
    @State private var pressStart: Date?

    private let pageDuration: Double = 6
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    private var pages: [WrappedPage] { buildPages() }

    var body: some View {
        let pages = self.pages
        let page = pages[min(index, pages.count - 1)]
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: page.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.6), value: index)

                page.view
                    .id(page.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity),
                                            removal: .opacity))
                    .padding(.horizontal, 28)
                    .frame(maxWidth: 560)

                VStack {
                    HStack(spacing: 4) {
                        ForEach(pages.indices, id: \.self) { i in
                            GeometryReader { bar in
                                Capsule().fill(Color.white.opacity(0.3))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Color.white)
                                            .frame(width: bar.size.width * fill(for: i))
                                    }
                            }
                            .frame(height: 3)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                    HStack {
                        Label("Sideload Wrapped \(String(stats.year))", systemImage: "sparkles")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(.white.opacity(0.9))
                        Spacer()
                        SwiftUI.Button(action: dismiss) {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Color.black.opacity(0.25)))
                        }
                        .accessibilityLabel(Text(NSLocalizedString("Close", comment: "")))
                    }
                    .padding(.horizontal, 14)
                    Spacer()
                    if index == pages.count - 1 {
                        SwiftUI.Button { share() } label: {
                            Label(NSLocalizedString("Share My Wrapped", comment: ""), systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .foregroundColor(.black)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 14)
                                .background(Capsule().fill(Color.white))
                        }
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if pressStart == nil { pressStart = Date() }
                        paused = true
                    }
                    .onEnded { value in
                        let held = Date().timeIntervalSince(pressStart ?? Date())
                        pressStart = nil
                        paused = false
                        if value.translation.height > 120 { dismiss(); return }
                        guard held < 0.35, abs(value.translation.width) < 30 else { return }
                        if value.location.x < geometry.size.width / 3 { back() } else { forward(count: pages.count) }
                    }
            )
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onReceive(timer) { _ in
            guard !paused else { return }
            let count = pages.count
            guard index < count - 1 else { progress = 1; return }
            progress += 0.05 / pageDuration
            if progress >= 1 { forward(count: count) }
        }
    }

    private func fill(for i: Int) -> CGFloat {
        if i < index { return 1 }
        if i > index { return 0 }
        return CGFloat(min(max(progress, 0), 1))
    }

    private func forward(count: Int) {
        guard index < count - 1 else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { index += 1 }
        progress = 0
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func back() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { index = max(0, index - 1) }
        progress = 0
    }

    private func share() {
        let card = WrappedShareCard(stats: stats)
        let image: UIImage?
        if #available(iOS 16.0, *) {
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3
            image = renderer.uiImage
        } else {
            let hosting = UIHostingController(rootView: card)
            let size = CGSize(width: 360, height: 640)
            hosting.view.frame = CGRect(origin: .zero, size: size)
            hosting.view.backgroundColor = .clear
            hosting.view.layoutIfNeeded()
            image = UIGraphicsImageRenderer(size: size).image { _ in
                hosting.view.drawHierarchy(in: hosting.view.bounds, afterScreenUpdates: true)
            }
        }
        guard let image else { return }
        UIGlass.share([image])
    }

    private func buildPages() -> [WrappedPage] {
        var pages: [WrappedPage] = []
        let year = String(stats.year)

        pages.append(WrappedPage(id: "intro", colors: [Color(red: 0.36, green: 0.16, blue: 0.85), .black], view: AnyView(
            VStack(spacing: 18) {
                Image(systemName: "sparkles").font(.system(size: 54)).foregroundColor(.white)
                Text(year).font(.system(size: 96, weight: .black, design: .rounded)).foregroundColor(.white)
                Text(NSLocalizedString("Your year in sideloading", comment: ""))
                    .font(.title2.weight(.bold)).foregroundColor(.white.opacity(0.9))
                Text(NSLocalizedString("Tap to continue", comment: "")).font(.callout).foregroundColor(.white.opacity(0.6))
            }
        )))

        if stats.installs + stats.updates + stats.refreshes == 0 {
            pages.append(WrappedPage(id: "empty", colors: [.gray, .black], view: AnyView(
                BigStat(number: "0", title: NSLocalizedString("Not much yet", comment: ""),
                        detail: NSLocalizedString("Install and refresh a few apps and your Wrapped will fill in.", comment: ""))
            )))
            return pages
        }

        pages.append(WrappedPage(id: "installs", colors: [.pink, .purple], view: AnyView(
            BigStat(number: "\(stats.installs)",
                    title: NSLocalizedString("apps installed", comment: ""),
                    detail: stats.updates > 0
                        ? String(format: NSLocalizedString("Plus %d updates. You like staying current.", comment: ""), stats.updates)
                        : NSLocalizedString("Every one of them sideloaded by you.", comment: ""))
        )))

        if stats.refreshes > 0 {
            let days = Int(stats.daysSaved.rounded())
            pages.append(WrappedPage(id: "refreshes", colors: [.blue, .teal], view: AnyView(
                BigStat(number: "\(days)",
                        title: NSLocalizedString("days of apps saved", comment: ""),
                        detail: String(format: NSLocalizedString("Across %d refreshes, that's how much time you kept your apps from expiring.", comment: ""), stats.refreshes))
            )))
        }

        if let top = stats.topApp {
            pages.append(WrappedPage(id: "topApp", colors: [.orange, .red], view: AnyView(
                VStack(spacing: 16) {
                    Text(NSLocalizedString("Your top app", comment: "")).font(.title3.weight(.semibold)).foregroundColor(.white.opacity(0.85))
                    Text(String(top.name.prefix(1)).uppercased())
                        .font(.system(size: 64, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .frame(width: 130, height: 130)
                        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color.white.opacity(0.22)))
                    Text(top.name).font(.system(size: 38, weight: .heavy, design: .rounded)).foregroundColor(.white)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.5).lineLimit(2)
                    Text(topAppDetail(top)).font(.callout).foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center)
                }
            )))
        }

        if let source = stats.topSource {
            pages.append(WrappedPage(id: "source", colors: [.green, Color(red: 0, green: 0.35, blue: 0.3)], view: AnyView(
                VStack(spacing: 14) {
                    Image(systemName: "shippingbox.fill").font(.system(size: 50)).foregroundColor(.white)
                    Text(NSLocalizedString("Favorite source", comment: "")).font(.title3.weight(.semibold)).foregroundColor(.white.opacity(0.85))
                    Text(source.name).font(.system(size: 40, weight: .heavy, design: .rounded)).foregroundColor(.white)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.5).lineLimit(2)
                    Text(String(format: NSLocalizedString("%d apps came from here.", comment: ""), source.count))
                        .font(.callout).foregroundColor(.white.opacity(0.85))
                }
            )))
        }

        let power: [(String, String, Int)] = [
            ("bolt.fill", NSLocalizedString("JIT launches", comment: ""), stats.jitLaunches),
            ("location.fill", NSLocalizedString("Locations set", comment: ""), stats.locationsSet),
            ("curlybraces", NSLocalizedString("Scripts run", comment: ""), stats.scriptsRun),
            ("signature", NSLocalizedString("Certificate signs", comment: ""), stats.certificateSigns),
            ("stethoscope", NSLocalizedString("Doctor fixes", comment: ""), stats.doctorFixes),
            ("link", NSLocalizedString("Pairings", comment: ""), stats.pairings),
        ].filter { $0.2 > 0 }
        if !power.isEmpty {
            pages.append(WrappedPage(id: "power", colors: [.indigo, .purple], view: AnyView(
                VStack(spacing: 20) {
                    Text(NSLocalizedString("Power moves", comment: "")).font(.system(size: 36, weight: .heavy, design: .rounded)).foregroundColor(.white)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(power.indices, id: \.self) { i in
                            let item = power[i]
                            VStack(spacing: 6) {
                                Image(systemName: item.0).font(.title2).foregroundColor(.white)
                                Text("\(item.2)").font(.system(size: 34, weight: .black, design: .rounded)).foregroundColor(.white)
                                Text(item.1).font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.8))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.15)))
                        }
                    }
                }
            )))
        }

        if let hour = stats.busiestHour {
            pages.append(WrappedPage(id: "hour", colors: hour < 6 || hour >= 21 ? [.indigo, .black] : [.yellow, .orange], view: AnyView(
                BigStat(number: hourText(hour),
                        title: NSLocalizedString("your sideloading hour", comment: ""),
                        detail: String(format: NSLocalizedString("You were active on %d different days this year.", comment: ""), stats.activeDays.count))
            )))
        }

        let personality = WrappedPersonality(stats)
        pages.append(WrappedPage(id: "personality", colors: personality.colors, view: AnyView(
            VStack(spacing: 18) {
                Text(NSLocalizedString("You are", comment: "")).font(.title3.weight(.semibold)).foregroundColor(.white.opacity(0.85))
                Image(systemName: personality.icon)
                    .font(.system(size: 60, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 140, height: 140)
                    .background(Circle().fill(Color.white.opacity(0.2)))
                Text(personality.title).font(.system(size: 40, weight: .heavy, design: .rounded)).foregroundColor(.white)
                    .multilineTextAlignment(.center)
                Text(personality.detail).font(.callout).foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center)
            }
        )))

        pages.append(WrappedPage(id: "summary", colors: [Color(red: 0.2, green: 0.1, blue: 0.45), .black], view: AnyView(
            WrappedShareCard(stats: stats).scaleEffect(0.85)
        )))
        return pages
    }

    private func topAppDetail(_ top: SideloadAppStat) -> String {
        var parts: [String] = []
        if top.refreshes > 0 { parts.append(String(format: NSLocalizedString("refreshed %d times", comment: ""), top.refreshes)) }
        if top.jit > 0 { parts.append(String(format: NSLocalizedString("launched with JIT %d times", comment: ""), top.jit)) }
        if top.installs > 1 { parts.append(String(format: NSLocalizedString("installed or updated %d times", comment: ""), top.installs)) }
        return parts.isEmpty ? NSLocalizedString("The app you kept coming back to.", comment: "") : parts.joined(separator: ", ").capitalizedFirst
    }

    private func hourText(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        let date = Calendar.current.date(from: components) ?? Date()
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter.string(from: date)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

private struct BigStat: View {
    let number: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            Text(number)
                .font(.system(size: 110, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .minimumScaleFactor(0.4)
                .lineLimit(1)
            Text(title).font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundColor(.white)
                .multilineTextAlignment(.center)
            Text(detail).font(.body).foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center)
        }
    }
}

struct WrappedShareCard: View {
    let stats: SideloadYearStats

    var body: some View {
        let personality = WrappedPersonality(stats)
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("SideStore", systemImage: "sparkles").font(.headline).foregroundColor(.white)
                Spacer()
                Text("Wrapped \(String(stats.year))").font(.subheadline.weight(.semibold)).foregroundColor(.white.opacity(0.8))
            }
            HStack(spacing: 14) {
                Image(systemName: personality.icon)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(LinearGradient(colors: personality.colors, startPoint: .top, endPoint: .bottom)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("I'm", comment: "")).font(.caption).foregroundColor(.white.opacity(0.7))
                    Text(personality.title).font(.title2.weight(.heavy)).foregroundColor(.white)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                cell("\(stats.installs)", NSLocalizedString("Apps installed", comment: ""))
                cell("\(stats.refreshes)", NSLocalizedString("Refreshes", comment: ""))
                cell("\(Int(stats.daysSaved.rounded()))", NSLocalizedString("Days saved", comment: ""))
                cell("\(stats.activeDays.count)", NSLocalizedString("Active days", comment: ""))
            }
            if let top = stats.topApp {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("Top app", comment: "")).font(.caption).foregroundColor(.white.opacity(0.7))
                    Text(top.name).font(.headline).foregroundColor(.white).lineLimit(1)
                }
            }
        }
        .padding(24)
        .frame(width: 360)
        .background(
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.4, green: 0.2, blue: 0.9), Color(red: 0.1, green: 0.05, blue: 0.25)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 30, weight: .black, design: .rounded)).foregroundColor(.white)
            Text(label).font(.caption.weight(.semibold)).foregroundColor(.white.opacity(0.75))
        }
    }
}
#endif

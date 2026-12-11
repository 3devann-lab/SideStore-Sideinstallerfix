//
//  Celebration.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UIKit

@MainActor
enum Celebration {
    static func show(title: String, message: String, from presenter: UIViewController? = nil) {
        guard let presenter = presenter ?? UIGlass.topViewController() else { return }
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(CelebrationView(title: title, message: message) { [weak host] in
            host?.dismiss(animated: true)
        })
        host.modalPresentationStyle = .overFullScreen
        host.modalTransitionStyle = .crossDissolve
        host.view.backgroundColor = .clear
        presenter.present(host, animated: true)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

struct CelebrationView: View {
    let title: String
    let message: String
    var buttonTitle = NSLocalizedString("Done", comment: "")
    let onDone: () -> Void

    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            ConfettiView().ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [.green, .mint], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 96, height: 96)
                    Image(systemName: "checkmark")
                        .font(.system(size: 46, weight: .heavy))
                        .foregroundColor(.white)
                }
                .scaleEffect(appeared ? 1 : 0.3)
                .animation(.spring(response: 0.45, dampingFraction: 0.55), value: appeared)

                Text(title)
                    .font(.system(.title, design: .rounded).weight(.heavy))
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                SwiftUI.Button(action: onDone) {
                    Text(buttonTitle)
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: 380)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .padding(24)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 40)
            .animation(.easeOut(duration: 0.35), value: appeared)
        }
        .onAppear { appeared = true }
    }
}

struct ConfettiView: UIViewRepresentable {
    var duration: TimeInterval = 2.5

    func makeUIView(context: Context) -> ConfettiHost {
        ConfettiHost(duration: duration)
    }

    func updateUIView(_ uiView: ConfettiHost, context: Context) {}

    final class ConfettiHost: UIView {
        private let emitter = CAEmitterLayer()
        private let duration: TimeInterval
        private var started = false

        init(duration: TimeInterval) {
            self.duration = duration
            super.init(frame: .zero)
            backgroundColor = .clear
            layer.addSublayer(emitter)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            emitter.frame = bounds
            emitter.emitterPosition = CGPoint(x: bounds.midX, y: -10)
            emitter.emitterSize = CGSize(width: bounds.width, height: 1)
            emitter.emitterShape = .line
            guard !started, bounds.width > 0 else { return }
            started = true
            emitter.emitterCells = Self.cells()
            emitter.beginTime = CACurrentMediaTime()
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                self?.emitter.birthRate = 0
            }
        }

        private static func cells() -> [CAEmitterCell] {
            let colors: [UIColor] = [.systemPink, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .systemOrange]
            let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 7)).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 12, height: 7))
            }.cgImage
            return colors.map { color in
                let cell = CAEmitterCell()
                cell.contents = image
                cell.color = color.cgColor
                cell.birthRate = 9
                cell.lifetime = 7
                cell.velocity = 180
                cell.velocityRange = 80
                cell.emissionLongitude = .pi
                cell.emissionRange = .pi / 5
                cell.spin = 3.5
                cell.spinRange = 4
                cell.scale = 0.9
                cell.scaleRange = 0.4
                cell.yAcceleration = 120
                return cell
            }
        }
    }
}
#endif

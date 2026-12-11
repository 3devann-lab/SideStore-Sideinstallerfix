//
//  ExpiryRingView.swift
//  SideStore
//

import UIKit

final class ExpiryRingView: UIView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()

    var lineWidth: CGFloat = 3.5 {
        didSet { setNeedsLayout() }
    }

    private(set) var fraction: CGFloat = 0
    private(set) var ringColor: UIColor = .systemGreen

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        isUserInteractionEnabled = false
        backgroundColor = .clear
        trackLayer.fillColor = UIColor.clear.cgColor
        trackLayer.lineCap = .round
        progressLayer.fillColor = UIColor.clear.cgColor
        progressLayer.lineCap = .round
        progressLayer.strokeEnd = 0
        layer.addSublayer(trackLayer)
        layer.addSublayer(progressLayer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = lineWidth / 2
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let radius = min(rect.width, rect.height) * 0.2237 + inset
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
        trackLayer.path = path
        progressLayer.path = path
        trackLayer.lineWidth = lineWidth
        progressLayer.lineWidth = lineWidth
        applyColors()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColors()
    }

    func configure(refreshedDate: Date?, expirationDate: Date?, isRevoked: Bool = false, animated: Bool = true) {
        guard let expirationDate else {
            isHidden = true
            return
        }
        isHidden = false

        let now = Date()
        let remaining = expirationDate.timeIntervalSince(now)
        let start = refreshedDate ?? expirationDate.addingTimeInterval(-7 * 24 * 60 * 60)
        let total = max(expirationDate.timeIntervalSince(start), 1)
        let value = isRevoked ? 0 : CGFloat(min(max(remaining / total, 0), 1))

        ringColor = Self.color(forRemaining: isRevoked ? 0 : remaining)
        applyColors()

        let oldValue = progressLayer.presentation()?.strokeEnd ?? progressLayer.strokeEnd
        fraction = value
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        progressLayer.strokeEnd = value
        CATransaction.commit()

        if animated && abs(oldValue - value) > 0.001 {
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = oldValue
            animation.toValue = value
            animation.duration = 0.6
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            progressLayer.add(animation, forKey: "progress")
        }
    }

    private func applyColors() {
        trackLayer.strokeColor = ringColor.withAlphaComponent(0.2).resolvedColor(with: traitCollection).cgColor
        progressLayer.strokeColor = ringColor.resolvedColor(with: traitCollection).cgColor
    }

    static func color(forRemaining remaining: TimeInterval) -> UIColor {
        let day: TimeInterval = 24 * 60 * 60
        if remaining > 3 * day { return .systemGreen }
        if remaining > 1 * day { return .systemOrange }
        return .systemRed
    }
}

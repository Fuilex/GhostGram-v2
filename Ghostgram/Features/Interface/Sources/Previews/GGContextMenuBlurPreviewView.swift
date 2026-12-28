import Foundation
import UIKit
import Display
import SwiftSignalKit
import GGCore

/// Live preview of the context menu backdrop blur intensity inside Ghostgram settings.
final class GGContextMenuBlurPreviewView: UIView {
    static let height: CGFloat = 196.0

    private let backdropContainer = UIView()
    private let bgBubble1 = UIView()
    private let bgBubble2 = UIView()
    private let bgBubble3 = UIView()
    private let bgAvatar = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let dimView = UIView()

    private let reactionPill = UIView()
    private let reactionLabel = UILabel()
    private let activeBubble = UIView()
    private let activeBubbleLabel = UILabel()
    private let menuCard = UIView()
    private var menuRows: [(UIImageView, UILabel)] = []

    private var disposable: Disposable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
        self.layer.cornerRadius = 18.0
        self.layer.cornerCurve = .continuous

        self.backdropContainer.backgroundColor = UIColor(rgb: 0x0C1118)
        self.addSubview(self.backdropContainer)

        self.bgAvatar.backgroundColor = UIColor(rgb: 0x3390EC)
        self.bgAvatar.layer.cornerRadius = 15.0
        self.backdropContainer.addSubview(self.bgAvatar)

        self.bgBubble1.backgroundColor = UIColor(rgb: 0x223044)
        self.bgBubble1.layer.cornerRadius = 12.0
        self.backdropContainer.addSubview(self.bgBubble1)

        self.bgBubble2.backgroundColor = UIColor(rgb: 0x1D5D9B)
        self.bgBubble2.layer.cornerRadius = 12.0
        self.backdropContainer.addSubview(self.bgBubble2)

        self.bgBubble3.backgroundColor = UIColor(rgb: 0x262C38)
        self.bgBubble3.layer.cornerRadius = 12.0
        self.backdropContainer.addSubview(self.bgBubble3)

        self.addSubview(self.blurView)

        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.28)
        self.addSubview(self.dimView)

        self.reactionPill.backgroundColor = UIColor(white: 0.14, alpha: 0.90)
        self.reactionPill.layer.cornerRadius = 13.0
        self.reactionPill.layer.borderWidth = 0.5
        self.reactionPill.layer.borderColor = UIColor(white: 1.0, alpha: 0.14).cgColor
        self.addSubview(self.reactionPill)

        self.reactionLabel.text = "❤️  👍  🔥  😁"
        self.reactionLabel.font = UIFont.systemFont(ofSize: 13.0)
        self.reactionLabel.textAlignment = .center
        self.reactionPill.addSubview(self.reactionLabel)

        self.activeBubble.backgroundColor = UIColor(rgb: 0x2AABEE)
        self.activeBubble.layer.cornerRadius = 14.0
        self.addSubview(self.activeBubble)

        let isCyrillic = GGStrings.Interface.Menu.compactList.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        self.activeBubbleLabel.text = isCyrillic ? "когда тестировал GhostGram" : "testing GhostGram v2"
        self.activeBubbleLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .medium)
        self.activeBubbleLabel.textColor = .white
        self.activeBubbleLabel.textAlignment = .center
        self.activeBubble.addSubview(self.activeBubbleLabel)

        self.menuCard.backgroundColor = UIColor(white: 0.14, alpha: 0.88)
        self.menuCard.layer.cornerRadius = 14.0
        self.menuCard.layer.cornerCurve = .continuous
        self.menuCard.layer.borderWidth = 0.5
        self.menuCard.layer.borderColor = UIColor(white: 1.0, alpha: 0.14).cgColor
        self.addSubview(self.menuCard)

        let items: [(String, String, UIColor)] = [
            ("arrowshape.turn.up.left", isCyrillic ? "Ответить" : "Reply", .white),
            ("doc.on.doc", isCyrillic ? "Копировать" : "Copy", .white),
            ("trash", isCyrillic ? "Удалить" : "Delete", UIColor(rgb: 0xFF453A))
        ]
        let symCfg = UIImage.SymbolConfiguration(pointSize: 12.0, weight: .medium)
        for (sym, title, color) in items {
            let iv = UIImageView(image: UIImage(systemName: sym, withConfiguration: symCfg))
            iv.tintColor = color
            iv.contentMode = .scaleAspectFit
            let lbl = UILabel()
            lbl.text = title
            lbl.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
            lbl.textColor = color
            self.menuCard.addSubview(iv)
            self.menuCard.addSubview(lbl)
            self.menuRows.append((iv, lbl))
        }

        self.applyBlur()
        self.disposable = (GGSettingsStore.shared.revision
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.applyBlur()
        })
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.disposable?.dispose()
    }

    private func applyBlur() {
        let alpha = CGFloat(max(0.0, min(100.0, InterfaceSettings.contextMenuBlur.value)) / 100.0)
        UIView.animate(withDuration: 0.12) {
            self.blurView.alpha = alpha
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = self.bounds.width
        self.backdropContainer.frame = self.bounds
        self.blurView.frame = self.bounds
        self.dimView.frame = self.bounds

        // Simulated chat background elements that blur in/out live
        self.bgAvatar.frame = CGRect(x: 16.0, y: 20.0, width: 30.0, height: 30.0)
        self.bgBubble1.frame = CGRect(x: 54.0, y: 18.0, width: min(170.0, w * 0.48), height: 32.0)
        self.bgBubble2.frame = CGRect(x: w - min(180.0, w * 0.50) - 16.0, y: 66.0, width: min(180.0, w * 0.50), height: 34.0)
        self.bgBubble3.frame = CGRect(x: 20.0, y: 120.0, width: min(195.0, w * 0.55), height: 48.0)

        // Foreground context menu elements
        let rightEdge = w - 20.0
        let pillW: CGFloat = 148.0
        self.reactionPill.frame = CGRect(x: rightEdge - pillW, y: 16.0, width: pillW, height: 26.0)
        self.reactionLabel.frame = self.reactionPill.bounds

        let bubbleW = min(206.0, w - 40.0)
        self.activeBubble.frame = CGRect(x: rightEdge - bubbleW, y: 48.0, width: bubbleW, height: 30.0)
        self.activeBubbleLabel.frame = self.activeBubble.bounds.insetBy(dx: 10.0, dy: 0.0)

        let cardW: CGFloat = 156.0
        let rowH: CGFloat = 30.0
        let cardH = CGFloat(self.menuRows.count) * rowH + 8.0
        self.menuCard.frame = CGRect(x: rightEdge - cardW, y: 84.0, width: cardW, height: cardH)
        for (idx, (iv, lbl)) in self.menuRows.enumerated() {
            let y = 4.0 + CGFloat(idx) * rowH
            iv.frame = CGRect(x: 12.0, y: y + 7.0, width: 16.0, height: 16.0)
            lbl.frame = CGRect(x: 36.0, y: y, width: cardW - 46.0, height: rowH)
        }
    }
}

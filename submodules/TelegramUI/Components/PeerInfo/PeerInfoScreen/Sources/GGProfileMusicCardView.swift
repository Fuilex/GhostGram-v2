import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import GlassBackgroundComponent
import PhotoResources
import MusicAlbumArtResources

/// Large profile track card (Telegram style with subtle paper-plane pattern, or Liquid Glass)
/// with album cover artwork loaded through Telegram's `playerAlbumArt`.
final class GGProfileMusicCardView: UIView {
    enum Style: Equatable {
        case telegram
        case glass
    }

    private let solidBackgroundView = UIView()
    private let patternImageView = UIImageView()
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()

    private let artworkContainer = UIView()
    private let artworkPlaceholderIcon = UIImageView()
    private let artworkNode = TransformImageNode()

    private let titleLabel = UILabel()
    private let artistLabel = UILabel()

    private var currentFileId: EngineMedia.Id?
    private var currentStyle: Style?
    private var currentIsDark: Bool?
    private var currentPatternSize: CGSize = .zero

    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = false

        self.solidBackgroundView.layer.cornerRadius = 20.0
        self.solidBackgroundView.layer.borderWidth = 0.5
        self.solidBackgroundView.clipsToBounds = true
        self.addSubview(self.solidBackgroundView)

        self.patternImageView.contentMode = .scaleAspectFill
        self.patternImageView.clipsToBounds = true
        self.solidBackgroundView.addSubview(self.patternImageView)

        self.glassContainer.isUserInteractionEnabled = false
        self.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.artworkContainer.layer.cornerRadius = 11.0
        self.artworkContainer.clipsToBounds = true
        self.addSubview(self.artworkContainer)

        self.artworkPlaceholderIcon.contentMode = .center
        self.artworkContainer.addSubview(self.artworkPlaceholderIcon)

        self.artworkNode.clipsToBounds = true
        self.artworkNode.cornerRadius = 11.0
        self.artworkContainer.addSubview(self.artworkNode.view)

        self.titleLabel.font = Font.semibold(16.0)
        self.titleLabel.numberOfLines = 1
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.addSubview(self.titleLabel)

        self.artistLabel.font = Font.regular(14.0)
        self.artistLabel.numberOfLines = 1
        self.artistLabel.lineBreakMode = .byTruncatingTail
        self.addSubview(self.artistLabel)

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.handleTap))
        self.addGestureRecognizer(tap)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleTap() {
        UIView.animate(withDuration: 0.1, animations: {
            self.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
        }, completion: { _ in
            UIView.animate(withDuration: 0.18, delay: 0.0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0.4, options: [], animations: {
                self.transform = .identity
            })
        })
        self.onTap?()
    }

    func update(
        context: AccountContext,
        peer: EnginePeer?,
        file: TelegramMediaFile,
        title: String,
        artist: String,
        style: Style,
        theme: PresentationTheme,
        size: CGSize
    ) {
        let isDark = theme.overallDarkAppearance
        let cardBounds = CGRect(origin: .zero, size: size)

        self.titleLabel.text = title
        self.artistLabel.text = artist
        self.accessibilityLabel = "\(title) — \(artist)"

        let primaryTextColor: UIColor = isDark ? .white : theme.list.itemPrimaryTextColor
        let secondaryTextColor: UIColor = isDark ? UIColor(white: 1.0, alpha: 0.62) : theme.list.itemSecondaryTextColor
        self.titleLabel.textColor = primaryTextColor
        self.artistLabel.textColor = secondaryTextColor

        switch style {
        case .telegram:
            self.solidBackgroundView.isHidden = false
            self.glassContainer.isHidden = true
            self.solidBackgroundView.frame = cardBounds
            self.solidBackgroundView.backgroundColor = isDark
                ? UIColor(rgb: 0x242528).withAlphaComponent(0.95)
                : theme.list.itemBlocksBackgroundColor.withAlphaComponent(0.96)
            self.solidBackgroundView.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.06)).cgColor
            self.patternImageView.frame = cardBounds
            if self.currentStyle != style || self.currentIsDark != isDark || self.currentPatternSize != size {
                self.patternImageView.image = GGProfileMusicCardView.makeTelegramPattern(size: size, isDark: isDark)
                self.currentPatternSize = size
            }

        case .glass:
            self.solidBackgroundView.isHidden = true
            self.glassContainer.isHidden = false
            self.glassContainer.frame = cardBounds
            self.glassContainer.update(size: size, isDark: isDark, transition: .immediate)
            self.glassView.frame = cardBounds
            self.glassView.update(size: size, cornerRadius: 20.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: true, transition: .immediate)
        }

        self.currentStyle = style
        self.currentIsDark = isDark

        let artworkSide: CGFloat = 52.0
        let artworkOrigin = CGPoint(x: 10.0, y: floor((size.height - artworkSide) * 0.5))
        let artworkFrame = CGRect(origin: artworkOrigin, size: CGSize(width: artworkSide, height: artworkSide))
        self.artworkContainer.frame = artworkFrame
        self.artworkContainer.backgroundColor = isDark ? UIColor(white: 1.0, alpha: 0.08) : UIColor(white: 0.0, alpha: 0.06)
        self.artworkPlaceholderIcon.frame = CGRect(origin: .zero, size: artworkFrame.size)
        let noteConfig = UIImage.SymbolConfiguration(pointSize: 20.0, weight: .semibold)
        self.artworkPlaceholderIcon.image = UIImage(systemName: "music.note", withConfiguration: noteConfig)?.withTintColor(secondaryTextColor, renderingMode: .alwaysOriginal)

        let artworkBounds = CGRect(origin: .zero, size: artworkFrame.size)
        self.artworkNode.frame = artworkBounds
        let makeLayout = self.artworkNode.asyncLayout()
        let applyLayout = makeLayout(TransformImageArguments(
            corners: ImageCorners(radius: 11.0),
            imageSize: artworkFrame.size,
            boundingSize: artworkFrame.size,
            intrinsicInsets: .zero
        ))
        applyLayout()

        if self.currentFileId != file.fileId {
            self.currentFileId = file.fileId
            let fileReference: FileMediaReference
            if let peer, let peerReference = PeerReference(peer._asPeer()) {
                fileReference = .savedMusic(peer: peerReference, media: file)
            } else {
                fileReference = .standalone(media: file)
            }
            var rawTitle = ""
            var rawPerformer = ""
            for attribute in file.attributes {
                if case let .Audio(_, _, audioTitle, performer, _) = attribute {
                    rawTitle = audioTitle ?? ""
                    rawPerformer = performer ?? ""
                    break
                }
            }
            let albumArt = SharedMediaPlaybackAlbumArt(
                thumbnailResource: ExternalMusicAlbumArtResource(file: fileReference, title: rawTitle, performer: rawPerformer, isThumbnail: true),
                fullSizeResource: ExternalMusicAlbumArtResource(file: fileReference, title: rawTitle, performer: rawPerformer, isThumbnail: false)
            )
            self.artworkNode.setSignal(playerAlbumArt(
                engine: context.engine,
                fileReference: fileReference,
                albumArt: albumArt,
                thumbnail: false,
                emptyColor: .clear,
                drawPlaceholderWhenEmpty: false
            ))
        }

        let textX = artworkFrame.maxX + 12.0
        let textWidth = max(1.0, size.width - textX - 16.0)
        let titleHeight = ceil(self.titleLabel.font.lineHeight)
        let artistHeight = ceil(self.artistLabel.font.lineHeight)
        let gap: CGFloat = 2.0
        let totalTextHeight = titleHeight + gap + artistHeight
        let textStartY = floor((size.height - totalTextHeight) * 0.5)

        self.titleLabel.frame = CGRect(x: textX, y: textStartY, width: textWidth, height: titleHeight)
        self.artistLabel.frame = CGRect(x: textX, y: textStartY + titleHeight + gap, width: textWidth, height: artistHeight)
    }

    private static func makeTelegramPattern(size: CGSize, isDark: Bool) -> UIImage? {
        guard size.width > 1.0, size.height > 1.0 else {
            return nil
        }
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 15.0, weight: .regular)
            guard let plane = UIImage(systemName: "paperplane.fill", withConfiguration: symbolConfig) else {
                return
            }
            let startX = size.width * 0.48
            let stepX: CGFloat = 34.0
            let stepY: CGFloat = 28.0
            var row = 0
            var y: CGFloat = -6.0
            while y < size.height + 16.0 {
                let rowOffset: CGFloat = (row % 2 == 0) ? 0.0 : stepX * 0.5
                var x = startX + rowOffset
                while x < size.width + 16.0 {
                    let progress = max(0.0, min(1.0, (x - startX) / max(1.0, size.width - startX)))
                    let alpha = (isDark ? 0.085 : 0.065) * progress
                    let color = (isDark ? UIColor.white : UIColor.black).withAlphaComponent(alpha)
                    if let tinted = plane.withTintColor(color, renderingMode: .alwaysOriginal).cgImage {
                        cg.saveGState()
                        cg.translateBy(x: x, y: y)
                        cg.rotate(by: -0.25)
                        let drawRect = CGRect(x: -8.0, y: -8.0, width: 16.0, height: 16.0)
                        cg.draw(tinted, in: drawRect)
                        cg.restoreGState()
                    }
                    x += stepX
                }
                y += stepY
                row += 1
            }
        }
    }
}

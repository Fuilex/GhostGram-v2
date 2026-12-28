import Foundation
import UIKit
import SwiftSignalKit
import TelegramPresentationData
import ComponentFlow
import GlassBackgroundComponent
import GGCore
import GGSettingsUI

/// Live preview inside "Player & Playlist" showing how the Apple Music full-screen playlist redesign
/// (hero avatar, Liquid Glass controls, Play/Shuffle/Download buttons, track rows, and bottom mini-player) looks.
final class GGPlaylistRedesignPreviewView: UIView, GGMenuPreviewView {
    static let height: CGFloat = 256.0

    private let phoneCanvas = UIView()
    private let heroGradient = CAGradientLayer()
    private let heroFade = CAGradientLayer()
    private let avatarCircle = UIView()
    private let avatarGlyph = UIImageView()

    private let backGlass = GlassBackgroundView()
    private let backIcon = UIImageView()
    private let moreGlass = GlassBackgroundView()
    private let moreIcon = UIImageView()

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private let shuffleBtn = UIView()
    private let shuffleIcon = UIImageView()
    private let downloadBtn = UIView()
    private let downloadIcon = UIImageView()
    private let playPill = UIView()
    private let playIcon = UIImageView()
    private let playLabel = UILabel()

    private var trackRows: [(cover: UIView, title: UILabel, artist: UILabel, dots: UIImageView)] = []

    private let miniGlassContainer = GlassBackgroundContainerView()
    private let miniGlassView = GlassBackgroundView()
    private let miniArt = UIView()
    private let miniTitle = UILabel()
    private let miniPlay = UIImageView()

    private var lastContext: GGMenuContext?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
        self.layer.cornerRadius = 20.0
        self.layer.cornerCurve = .continuous

        self.phoneCanvas.clipsToBounds = true
        self.addSubview(self.phoneCanvas)

        self.heroGradient.startPoint = CGPoint(x: 0.15, y: 0.0)
        self.heroGradient.endPoint = CGPoint(x: 0.85, y: 1.0)
        self.heroGradient.colors = [
            UIColor(rgb: 0x3A2E5C).cgColor,
            UIColor(rgb: 0x6E3355).cgColor,
            UIColor(rgb: 0x1F2538).cgColor
        ]
        self.phoneCanvas.layer.addSublayer(self.heroGradient)

        self.avatarCircle.backgroundColor = UIColor(white: 1.0, alpha: 0.14)
        self.avatarCircle.layer.cornerRadius = 22.0
        self.phoneCanvas.addSubview(self.avatarCircle)

        let personCfg = UIImage.SymbolConfiguration(pointSize: 18.0, weight: .semibold)
        self.avatarGlyph.image = UIImage(systemName: "person.fill", withConfiguration: personCfg)
        self.avatarGlyph.tintColor = UIColor(white: 1.0, alpha: 0.82)
        self.avatarGlyph.contentMode = .center
        self.avatarCircle.addSubview(self.avatarGlyph)

        self.heroFade.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.heroFade.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.phoneCanvas.layer.addSublayer(self.heroFade)

        self.phoneCanvas.addSubview(self.backGlass)
        let navCfg = UIImage.SymbolConfiguration(pointSize: 11.0, weight: .bold)
        self.backIcon.image = UIImage(systemName: "chevron.left", withConfiguration: navCfg)
        self.backIcon.contentMode = .center
        self.phoneCanvas.addSubview(self.backIcon)

        self.phoneCanvas.addSubview(self.moreGlass)
        self.moreIcon.image = UIImage(systemName: "ellipsis", withConfiguration: navCfg)
        self.moreIcon.contentMode = .center
        self.phoneCanvas.addSubview(self.moreIcon)

        let isCyrillic = GGStrings.Appearance.Profile.musicDisplay.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        self.titleLabel.text = isCyrillic ? "Плейлист Fuilex" : "Fuilex's Playlist"
        self.titleLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .bold)
        self.titleLabel.textAlignment = .center
        self.phoneCanvas.addSubview(self.titleLabel)

        self.subtitleLabel.text = isCyrillic ? "24 трека, 1 ч 18 мин" : "24 songs, 1h 18m"
        self.subtitleLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        self.subtitleLabel.textAlignment = .center
        self.phoneCanvas.addSubview(self.subtitleLabel)

        let actionCfg = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        self.shuffleBtn.layer.cornerRadius = 13.0
        self.phoneCanvas.addSubview(self.shuffleBtn)
        self.shuffleIcon.image = UIImage(systemName: "shuffle", withConfiguration: actionCfg)
        self.shuffleIcon.contentMode = .center
        self.shuffleBtn.addSubview(self.shuffleIcon)

        self.downloadBtn.layer.cornerRadius = 13.0
        self.phoneCanvas.addSubview(self.downloadBtn)
        self.downloadIcon.image = UIImage(systemName: "arrow.down", withConfiguration: actionCfg)
        self.downloadIcon.contentMode = .center
        self.downloadBtn.addSubview(self.downloadIcon)

        self.playPill.layer.cornerRadius = 13.0
        self.phoneCanvas.addSubview(self.playPill)
        self.playIcon.image = UIImage(systemName: "play.fill", withConfiguration: actionCfg)
        self.playIcon.contentMode = .scaleAspectFit
        self.playPill.addSubview(self.playIcon)
        self.playLabel.text = isCyrillic ? "Слушать" : "Play"
        self.playLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        self.playPill.addSubview(self.playLabel)

        let sampleTracks: [(String, String, UInt32)] = [
            ("Your Face", "Wisp", 0x5B7AA6),
            ("Breathe", "Overgrown", 0x3D4652),
            ("Three Seed", "Silversun Pickups", 0x8C4A32)
        ]
        let dotsCfg = UIImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold)
        for (t, a, hex) in sampleTracks {
            let cover = UIView()
            cover.backgroundColor = UIColor(rgb: hex)
            cover.layer.cornerRadius = 6.0
            cover.layer.cornerCurve = .continuous
            let tl = UILabel()
            tl.text = t
            tl.font = UIFont.systemFont(ofSize: 12.0, weight: .semibold)
            let al = UILabel()
            al.text = a
            al.font = UIFont.systemFont(ofSize: 10.0, weight: .regular)
            let dots = UIImageView(image: UIImage(systemName: "ellipsis", withConfiguration: dotsCfg))
            dots.contentMode = .center
            self.phoneCanvas.addSubview(cover)
            self.phoneCanvas.addSubview(tl)
            self.phoneCanvas.addSubview(al)
            self.phoneCanvas.addSubview(dots)
            self.trackRows.append((cover, tl, al, dots))
        }

        self.miniGlassContainer.isUserInteractionEnabled = false
        self.phoneCanvas.addSubview(self.miniGlassContainer)
        self.miniGlassContainer.contentView.addSubview(self.miniGlassView)

        self.miniArt.backgroundColor = UIColor(rgb: 0xFA2D48)
        self.miniArt.layer.cornerRadius = 5.0
        self.phoneCanvas.addSubview(self.miniArt)

        self.miniTitle.text = "All Over Now"
        self.miniTitle.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        self.phoneCanvas.addSubview(self.miniTitle)

        self.miniPlay.image = UIImage(systemName: "play.fill", withConfiguration: actionCfg)
        self.miniPlay.contentMode = .center
        self.phoneCanvas.addSubview(self.miniPlay)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let ctx = self.lastContext {
            self.render(context: ctx)
        }
    }

    func update(context: GGMenuContext) {
        self.lastContext = context
        self.render(context: context)
    }

    private func render(context: GGMenuContext) {
        let size = self.bounds.size
        guard size.width > 0.0, size.height > 0.0 else {
            return
        }
        let theme = context.presentationData.theme
        let isDark = theme.overallDarkAppearance
        let bg = isDark ? UIColor(rgb: 0x0E0E12) : UIColor(rgb: 0xF7F7FA)
        let primary = isDark ? UIColor.white : UIColor(rgb: 0x111318)
        let secondary = isDark ? UIColor(white: 1.0, alpha: 0.60) : UIColor(white: 0.0, alpha: 0.54)
        let surface = isDark ? UIColor(white: 1.0, alpha: 0.14) : UIColor(white: 0.0, alpha: 0.08)
        let appleAccent = UIColor(rgb: 0xFA2D48)

        self.phoneCanvas.frame = self.bounds
        self.phoneCanvas.backgroundColor = bg

        let heroH: CGFloat = 112.0
        self.heroGradient.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: heroH)
        self.heroFade.frame = CGRect(x: 0.0, y: 38.0, width: size.width, height: heroH - 36.0)
        self.heroFade.colors = [
            bg.withAlphaComponent(0.0).cgColor,
            bg.withAlphaComponent(0.75).cgColor,
            bg.cgColor
        ]

        self.avatarCircle.frame = CGRect(x: floor((size.width - 44.0) * 0.5), y: 14.0, width: 44.0, height: 44.0)
        self.avatarGlyph.frame = self.avatarCircle.bounds

        let navBtnSide: CGFloat = 26.0
        self.backGlass.frame = CGRect(x: 12.0, y: 12.0, width: navBtnSide, height: navBtnSide)
        self.backGlass.update(size: self.backGlass.bounds.size, cornerRadius: navBtnSide * 0.5, isDark: true, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
        self.backIcon.frame = self.backGlass.frame
        self.backIcon.tintColor = .white

        self.moreGlass.frame = CGRect(x: size.width - 12.0 - navBtnSide, y: 12.0, width: navBtnSide, height: navBtnSide)
        self.moreGlass.update(size: self.moreGlass.bounds.size, cornerRadius: navBtnSide * 0.5, isDark: true, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
        self.moreIcon.frame = self.moreGlass.frame
        self.moreIcon.tintColor = .white

        self.titleLabel.textColor = primary
        self.titleLabel.frame = CGRect(x: 16.0, y: 64.0, width: size.width - 32.0, height: 19.0)

        self.subtitleLabel.textColor = secondary
        self.subtitleLabel.frame = CGRect(x: 16.0, y: self.titleLabel.frame.maxY + 2.0, width: size.width - 32.0, height: 13.0)

        let actionY = self.subtitleLabel.frame.maxY + 10.0
        let btnH: CGFloat = 26.0
        let playW: CGFloat = 104.0
        let groupW = btnH + 8.0 + btnH + 10.0 + playW
        let startX = floor((size.width - groupW) * 0.5)

        self.shuffleBtn.backgroundColor = surface
        self.shuffleBtn.frame = CGRect(x: startX, y: actionY, width: btnH, height: btnH)
        self.shuffleIcon.tintColor = appleAccent
        self.shuffleIcon.frame = self.shuffleBtn.bounds

        self.downloadBtn.backgroundColor = surface
        self.downloadBtn.frame = CGRect(x: self.shuffleBtn.frame.maxX + 8.0, y: actionY, width: btnH, height: btnH)
        self.downloadIcon.tintColor = primary
        self.downloadIcon.frame = self.downloadBtn.bounds

        self.playPill.backgroundColor = appleAccent
        self.playPill.frame = CGRect(x: self.downloadBtn.frame.maxX + 10.0, y: actionY, width: playW, height: btnH)
        self.playIcon.tintColor = .white
        self.playLabel.textColor = .white
        let labelFit = self.playLabel.sizeThatFits(CGSize(width: playW - 24.0, height: btnH))
        let totalInner = 11.0 + 5.0 + ceil(labelFit.width)
        let innerX = floor((playW - totalInner) * 0.5)
        self.playIcon.frame = CGRect(x: innerX, y: floor((btnH - 11.0) * 0.5), width: 11.0, height: 11.0)
        self.playLabel.frame = CGRect(x: self.playIcon.frame.maxX + 5.0, y: 0.0, width: ceil(labelFit.width), height: btnH)

        var rowY = self.playPill.frame.maxY + 12.0
        for row in self.trackRows {
            row.cover.frame = CGRect(x: 16.0, y: rowY, width: 26.0, height: 26.0)
            row.dots.tintColor = secondary
            row.dots.frame = CGRect(x: size.width - 34.0, y: rowY, width: 20.0, height: 26.0)
            let tx = row.cover.frame.maxX + 10.0
            let tw = max(40.0, row.dots.frame.minX - tx - 6.0)
            row.title.textColor = primary
            row.title.frame = CGRect(x: tx, y: rowY + 1.0, width: tw, height: 13.0)
            row.artist.textColor = secondary
            row.artist.frame = CGRect(x: tx, y: row.title.frame.maxY + 1.0, width: tw, height: 11.0)
            rowY += 32.0
        }

        // Bottom floating Liquid Glass mini-player preview pill
        let miniH: CGFloat = 28.0
        let miniW = min(size.width - 28.0, 260.0)
        let miniFrame = CGRect(x: floor((size.width - miniW) * 0.5), y: size.height - miniH - 10.0, width: miniW, height: miniH)
        self.miniGlassContainer.frame = miniFrame
        self.miniGlassContainer.update(size: miniFrame.size, isDark: isDark, transition: .immediate)
        self.miniGlassView.frame = CGRect(origin: .zero, size: miniFrame.size)
        self.miniGlassView.update(size: miniFrame.size, cornerRadius: miniH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        self.miniArt.frame = CGRect(x: miniFrame.minX + 6.0, y: miniFrame.minY + 5.0, width: 18.0, height: 18.0)
        self.miniPlay.tintColor = primary
        self.miniPlay.frame = CGRect(x: miniFrame.maxX - 26.0, y: miniFrame.minY + 5.0, width: 18.0, height: 18.0)
        self.miniTitle.textColor = primary
        self.miniTitle.frame = CGRect(x: self.miniArt.frame.maxX + 8.0, y: miniFrame.minY, width: max(20.0, self.miniPlay.frame.minX - self.miniArt.frame.maxX - 12.0), height: miniH)
    }
}

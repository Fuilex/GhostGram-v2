import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AppBundle
import ComponentFlow
import GlassBackgroundComponent
import GGCore
import GGSettingsUI

/// Real Telegram chat preview behind a genuine NavigationBackgroundNode Gaussian blur backdrop
/// and Liquid Glass context menu. Uses the user's actual wallpaper, theme, real message bubbles
/// (`GGFullChatPreviewNode`) and the exact same `gaussianBlur` radius math as `ContextSourceContainer`.
final class GGContextMenuBlurPreviewView: UIView, GGMenuPreviewView {
    static let height: CGFloat = 292.0

    private var chatNode: GGFullChatPreviewNode?
    private var blurNode: NavigationBackgroundNode?
    private var currentBlurPercent: Int?
    private var currentThemeId: ObjectIdentifier?

    private let reactionGlassContainer = GlassBackgroundContainerView()
    private let reactionGlassView = GlassBackgroundView()
    private let reactionLabel = UILabel()

    private let extractedBubble = UIView()
    private let extractedTextLabel = UILabel()
    private let extractedTimeLabel = UILabel()

    private let menuGlassContainer = GlassBackgroundContainerView()
    private let menuGlassView = GlassBackgroundView()
    private var menuRows: [(UIImageView, UILabel, Bool)] = []
    private let separatorLine = UIView()

    private var lastContext: GGMenuContext?
    private var revisionDisposable: Disposable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
        self.layer.cornerRadius = 20.0
        self.layer.cornerCurve = .continuous

        self.reactionGlassContainer.isUserInteractionEnabled = false
        self.addSubview(self.reactionGlassContainer)
        self.reactionGlassContainer.contentView.addSubview(self.reactionGlassView)

        self.reactionLabel.text = "❤️  👍  👎  😂  🔥  😁"
        self.reactionLabel.font = UIFont.systemFont(ofSize: 16.0)
        self.reactionLabel.textAlignment = .center
        self.addSubview(self.reactionLabel)

        self.extractedBubble.layer.cornerRadius = 16.0
        self.extractedBubble.layer.cornerCurve = .continuous
        self.addSubview(self.extractedBubble)

        let isCyrillic = GGStrings.Interface.Menu.compactList.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        self.extractedTextLabel.text = isCyrillic ? "Проверяю размытие меню" : "Checking menu blur"
        self.extractedTextLabel.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
        self.extractedBubble.addSubview(self.extractedTextLabel)

        self.extractedTimeLabel.text = "17:53 ✓✓"
        self.extractedTimeLabel.font = UIFont.systemFont(ofSize: 11.0, weight: .regular)
        self.extractedBubble.addSubview(self.extractedTimeLabel)

        self.menuGlassContainer.isUserInteractionEnabled = false
        self.addSubview(self.menuGlassContainer)
        self.menuGlassContainer.contentView.addSubview(self.menuGlassView)

        self.menuGlassContainer.addSubview(self.separatorLine)

        let items: [(String, String, Bool)] = [
            ("Chat/Context Menu/Reply", isCyrillic ? "Ответить" : "Reply", false),
            ("Chat/Context Menu/Copy", isCyrillic ? "Копировать" : "Copy", false),
            ("Chat/Context Menu/Pin", isCyrillic ? "Закрепить" : "Pin", false),
            ("Chat/Context Menu/Forward", isCyrillic ? "Переслать" : "Forward", false),
            ("Chat/Context Menu/Delete", isCyrillic ? "Удалить" : "Delete", true)
        ]
        for (iconName, title, isDestructive) in items {
            let iv = UIImageView(image: UIImage(bundleImageName: iconName)?.withRenderingMode(.alwaysTemplate))
            iv.contentMode = .scaleAspectFit
            let lbl = UILabel()
            lbl.text = title
            lbl.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
            self.addSubview(iv)
            self.addSubview(lbl)
            self.menuRows.append((iv, lbl, isDestructive))
        }

        self.revisionDisposable = (GGSettingsStore.shared.revision
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self, let ctx = self.lastContext, self.bounds.width > 0.0 else {
                return
            }
            self.applyBlur(theme: ctx.presentationData.theme, size: self.bounds.size)
        })
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.revisionDisposable?.dispose()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let ctx = self.lastContext, self.bounds.width > 0.0, self.bounds.height > 0.0 {
            self.render(context: ctx, size: self.bounds.size)
        }
    }

    func update(context: GGMenuContext) {
        self.lastContext = context
        guard self.bounds.width > 0.0, self.bounds.height > 0.0 else {
            return
        }
        self.render(context: context, size: self.bounds.size)
    }

    private func render(context: GGMenuContext, size: CGSize) {
        let presentationData = context.presentationData
        let theme = presentationData.theme
        let isDark = theme.overallDarkAppearance

        // 1. Real Telegram chat with user's actual wallpaper, glass header, and real bubbles.
        let chat: GGFullChatPreviewNode
        if let current = self.chatNode {
            chat = current
        } else {
            chat = GGFullChatPreviewNode(context: context.context)
            chat.isUserInteractionEnabled = false
            self.insertSubview(chat.view, at: 0)
            self.chatNode = chat
        }
        let fullChatHeight = max(size.height + 160.0, 440.0)
        chat.frame = CGRect(x: 0.0, y: -56.0, width: size.width, height: fullChatHeight)
        let isCyrillic = GGStrings.Interface.Menu.compactList.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) })
        let content = GGMiniChatContent(
            header: GGMiniChatHeader(
                peer: .demo(name: isCyrillic ? "Чат Ghostgram" : "Ghostgram Chat"),
                status: isCyrillic ? "в сети" : "online",
                statusIsAccent: true,
                hidesAvatar: false,
                hidesTitle: false
            ),
            messages: [
                GGPreviewMessage(id: 1, isOutgoing: false, text: isCyrillic ? "Как тебе новое оформление?" : "How is the new design?", ageSeconds: 180),
                GGPreviewMessage(id: 2, isOutgoing: true, text: isCyrillic ? "Выглядит очень плавно и чисто" : "Looks super clean and smooth", ageSeconds: 120),
                GGPreviewMessage(id: 3, isOutgoing: false, text: isCyrillic ? "Можно настроить блюр за меню под себя" : "You can tune the menu blur yourself", ageSeconds: 90),
                GGPreviewMessage(id: 4, isOutgoing: true, text: isCyrillic ? "Проверяю размытие меню" : "Checking menu blur", ageSeconds: 60)
            ]
        )
        let _ = chat.update(
            presentationData: presentationData,
            content: content,
            accountPeer: context.accountPeer,
            size: CGSize(width: size.width, height: fullChatHeight),
            safeInsets: .zero,
            statusBarHeight: 0.0
        )

        // 2. Real NavigationBackgroundNode blur layer (identical to ContextSourceContainer).
        self.applyBlur(theme: theme, size: size)

        // 3. Foreground extracted message bubble + Liquid Glass reactions + Liquid Glass context menu.
        let outgoingColors = theme.chat.message.outgoing
        let bubbleFill = outgoingColors.bubble.withWallpaper.fill.first ?? theme.list.itemAccentColor
        self.extractedBubble.backgroundColor = bubbleFill
        self.extractedTextLabel.textColor = outgoingColors.primaryTextColor
        self.extractedTimeLabel.textColor = outgoingColors.secondaryTextColor

        let primaryMenuColor = theme.contextMenu.primaryColor
        let destructiveMenuColor = theme.contextMenu.destructiveColor
        self.separatorLine.backgroundColor = theme.contextMenu.itemSeparatorColor
        for (iv, lbl, isDestructive) in self.menuRows {
            let color = isDestructive ? destructiveMenuColor : primaryMenuColor
            iv.tintColor = color
            lbl.textColor = color
        }

        let rightEdge = size.width - 16.0

        // Reactions pill
        let reactW: CGFloat = min(214.0, size.width - 32.0)
        let reactH: CGFloat = 34.0
        let reactFrame = CGRect(x: rightEdge - reactW, y: 12.0, width: reactW, height: reactH)
        self.reactionGlassContainer.frame = reactFrame
        self.reactionGlassContainer.update(size: reactFrame.size, isDark: isDark, transition: .immediate)
        self.reactionGlassView.frame = CGRect(origin: .zero, size: reactFrame.size)
        self.reactionGlassView.update(size: reactFrame.size, cornerRadius: reactH * 0.5, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
        self.reactionLabel.frame = reactFrame

        // Extracted real-colored outgoing bubble
        let textFit = self.extractedTextLabel.sizeThatFits(CGSize(width: size.width - 110.0, height: 24.0))
        let timeFit = self.extractedTimeLabel.sizeThatFits(CGSize(width: 70.0, height: 18.0))
        let bubbleW = min(size.width - 32.0, ceil(textFit.width) + ceil(timeFit.width) + 34.0)
        let bubbleH: CGFloat = 36.0
        let bubbleFrame = CGRect(x: rightEdge - bubbleW, y: reactFrame.maxY + 6.0, width: bubbleW, height: bubbleH)
        self.extractedBubble.frame = bubbleFrame
        self.extractedTextLabel.frame = CGRect(x: 12.0, y: floor((bubbleH - ceil(textFit.height)) * 0.5), width: ceil(textFit.width), height: ceil(textFit.height))
        self.extractedTimeLabel.frame = CGRect(x: bubbleW - ceil(timeFit.width) - 10.0, y: bubbleH - ceil(timeFit.height) - 7.0, width: ceil(timeFit.width), height: ceil(timeFit.height))

        // Liquid Glass Context Menu card
        let menuW: CGFloat = min(204.0, size.width - 32.0)
        let rowH: CGFloat = 34.0
        let menuH = CGFloat(self.menuRows.count) * rowH + 12.0
        let menuFrame = CGRect(x: rightEdge - menuW, y: bubbleFrame.maxY + 8.0, width: menuW, height: menuH)
        self.menuGlassContainer.frame = menuFrame
        self.menuGlassContainer.update(size: menuFrame.size, isDark: isDark, transition: .immediate)
        self.menuGlassView.frame = CGRect(origin: .zero, size: menuFrame.size)
        self.menuGlassView.update(size: menuFrame.size, cornerRadius: 20.0, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)

        let sepY = 6.0 + CGFloat(self.menuRows.count - 1) * rowH
        self.separatorLine.frame = CGRect(x: 14.0, y: sepY, width: menuW - 28.0, height: UIScreenPixel)

        for (idx, (iv, lbl, _)) in self.menuRows.enumerated() {
            let y = menuFrame.minY + 6.0 + CGFloat(idx) * rowH
            iv.frame = CGRect(x: menuFrame.minX + 14.0, y: y + floor((rowH - 19.0) * 0.5), width: 19.0, height: 19.0)
            lbl.frame = CGRect(x: menuFrame.minX + 42.0, y: y, width: menuW - 56.0, height: rowH)
        }
    }

    private func applyBlur(theme: PresentationTheme, size: CGSize) {
        let blurPercent = Int(max(0.0, min(150.0, InterfaceSettings.contextMenuBlur.value)).rounded())
        let blurEnabled = blurPercent > 0
        let targetRadius: CGFloat = CGFloat(blurPercent) / 100.0 * 30.0
        let customRadius: CGFloat? = blurPercent == 100 ? nil : targetRadius

        let themeId = ObjectIdentifier(theme)
        let needsRecreate = self.blurNode == nil || self.currentBlurPercent != blurPercent || self.currentThemeId != themeId
        if needsRecreate {
            self.blurNode?.removeFromSupernode()
            let node = NavigationBackgroundNode(color: .clear, enableBlur: false, customBlurRadius: customRadius)
            node.isUserInteractionEnabled = false
            if let chatView = self.chatNode?.view {
                self.insertSubview(node.view, aboveSubview: chatView)
            } else {
                self.insertSubview(node.view, at: 0)
            }
            node.frame = CGRect(origin: .zero, size: size)
            node.updateColor(color: theme.contextMenu.dimColor, enableBlur: blurEnabled, forceKeepBlur: blurEnabled, transition: .immediate)
            node.update(size: size, transition: .immediate)
            self.blurNode = node
            self.currentBlurPercent = blurPercent
            self.currentThemeId = themeId
        } else if let node = self.blurNode {
            node.frame = CGRect(origin: .zero, size: size)
            node.update(size: size, transition: .immediate)
        }
    }
}

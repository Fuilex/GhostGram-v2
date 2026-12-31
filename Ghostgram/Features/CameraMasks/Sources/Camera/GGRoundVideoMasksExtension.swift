import Foundation
import UIKit
import SwiftSignalKit
import ComponentFlow
import GlassBackgroundComponent
import GGCore
import GGCameraPipeline

/// The masks part of the round-video camera screen: the frame processor, the live preview of the
/// processed frames inside the circle, a live Liquid Glass button aligned with Flip and Flash,
/// and the Liquid Glass panel of masks. The panel is built only on the first tap of the button;
/// until then nothing reads the disk or the network.
final class GGRoundVideoMasksExtension: GGRoundVideoCameraExtension {
    private let accountId: GGAccountID
    private let processor: GGMaskFrameProcessor
    private let overlay = GGProcessedFrameView()
    private let controls = GGPassThroughView()
    private let buttonContainer = UIView()
    private let buttonGlassContainer = GlassBackgroundContainerView()
    private let buttonGlassView = GlassBackgroundView()
    private let button = UIButton(type: .custom)
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var panel: GGMaskChipsPanel?
    private var isPanelVisible = false
    private var lastLayout: GGRoundVideoCameraLayout?
    private var lastGlassDark: Bool?
    private var lastGlassSize: CGSize = .zero
    private var maskChangeDisposable: Disposable?
    private var isInvalidated = false

    init(accountId: GGAccountID) {
        self.accountId = accountId
        self.processor = GGMaskFrameProcessor(maskProvider: {
            return GGMaskEngine.shared.mask(for: GGMaskEngine.selection(for: accountId))
        })
        let overlay = self.overlay
        self.processor.previewSink = { buffer, info in
            overlay.enqueue(buffer, orientation: info.orientation)
        }
        // Prepare the current mask before the first frame.
        let _ = GGMaskEngine.shared.mask(for: GGMaskEngine.selection(for: accountId))

        self.buttonContainer.backgroundColor = .clear
        self.buttonContainer.clipsToBounds = false
        self.controls.addSubview(self.buttonContainer)

        self.buttonGlassContainer.isUserInteractionEnabled = false
        self.buttonContainer.addSubview(self.buttonGlassContainer)
        self.buttonGlassContainer.contentView.addSubview(self.buttonGlassView)

        self.button.backgroundColor = .clear
        self.button.tintColor = .white
        self.button.adjustsImageWhenHighlighted = false
        self.button.accessibilityLabel = GGStrings.CameraMasks.Masks.title
        self.button.addTarget(self, action: #selector(self.buttonTouchDown), for: [.touchDown, .touchDragEnter])
        self.button.addTarget(self, action: #selector(self.buttonTouchUp), for: [.touchCancel, .touchDragExit, .touchUpOutside])
        self.button.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
        self.buttonContainer.addSubview(self.button)

        self.updateButtonIcon(tintColor: .white, animated: false)
        self.maskChangeDisposable = (GGMaskEngine.shared.changes.get() |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            let tint = self.lastLayout?.iconTintColor ?? .white
            self.updateButtonIcon(tintColor: tint, animated: true)
        })
    }

    var frameProcessor: GGCameraFrameProcessor? {
        return self.processor
    }

    var previewOverlayView: UIView? {
        return self.overlay
    }

    var controlsView: UIView? {
        return self.controls
    }

    var occupiedFrame: CGRect? {
        if self.isPanelVisible, let panel = self.panel {
            return panel.frame
        }
        return nil
    }

    private func updateButtonIcon(tintColor: UIColor, animated: Bool) {
        let hasActiveMask = GGMaskEngine.selection(for: self.accountId) != .none
        let isHighlighted = self.isPanelVisible || hasActiveMask
        let symbolName = isHighlighted ? "theatermasks.fill" : "theatermasks"
        let config = UIImage.SymbolConfiguration(pointSize: 17.5, weight: .medium)
        let image = UIImage(systemName: symbolName, withConfiguration: config)?.withRenderingMode(.alwaysTemplate)
        let resolvedTint: UIColor = isHighlighted ? UIColor(red: 0.25, green: 0.65, blue: 1.0, alpha: 1.0) : tintColor
        if animated {
            UIView.transition(with: self.button, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction], animations: {
                self.button.setImage(image, for: .normal)
                self.button.tintColor = resolvedTint
            })
        } else {
            self.button.setImage(image, for: .normal)
            self.button.tintColor = resolvedTint
        }
    }

    @objc private func buttonTouchDown() {
        UIView.animate(withDuration: 0.11, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut], animations: {
            self.buttonContainer.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        })
    }

    @objc private func buttonTouchUp() {
        UIView.animate(withDuration: 0.36, delay: 0.0, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.6, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.buttonContainer.transform = .identity
        })
    }

    @objc private func buttonPressed() {
        self.haptic.impactOccurred()
        UIView.animate(withDuration: 0.42, delay: 0.0, usingSpringWithDamping: 0.56, initialSpringVelocity: 0.9, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.buttonContainer.transform = .identity
        })
        if self.panel == nil {
            let panel = GGMaskChipsPanel(accountId: self.accountId)
            panel.alpha = 0.0
            panel.transform = CGAffineTransform(translationX: 0.0, y: 10.0).scaledBy(x: 0.94, y: 0.94)
            self.controls.addSubview(panel)
            self.panel = panel
        }
        self.isPanelVisible = !self.isPanelVisible
        let tint = self.lastLayout?.iconTintColor ?? .white
        self.updateButtonIcon(tintColor: tint, animated: true)
        if let layout = self.lastLayout {
            self.update(layout: layout, animated: true)
        }
    }

    func update(layout: GGRoundVideoCameraLayout, animated: Bool) {
        self.lastLayout = layout
        self.controls.frame = CGRect(origin: .zero, size: layout.containerSize)
        if let superview = self.overlay.superview {
            self.overlay.frame = superview.bounds
        }

        let buttonFrame: CGRect
        if layout.masksButtonFrame.width > 1.0 && layout.masksButtonFrame.height > 1.0 {
            buttonFrame = layout.masksButtonFrame
        } else {
            let buttonSize: CGFloat = 40.0
            let sideInset: CGFloat = layout.safeInsets.bottom <= 32.0 ? 26.0 : 8.0
            buttonFrame = CGRect(
                x: sideInset + (buttonSize + 11.0) * 2.0,
                y: layout.containerSize.height - 8.0 - buttonSize,
                width: buttonSize,
                height: buttonSize
            )
        }

        let savedTransform = self.buttonContainer.transform
        self.buttonContainer.transform = .identity
        self.buttonContainer.frame = buttonFrame
        let localBounds = CGRect(origin: .zero, size: buttonFrame.size)
        self.buttonGlassContainer.frame = localBounds
        self.buttonGlassView.frame = localBounds
        self.button.frame = localBounds
        self.buttonContainer.transform = savedTransform

        if self.lastGlassSize != buttonFrame.size || self.lastGlassDark != layout.isDarkTheme {
            self.lastGlassSize = buttonFrame.size
            self.lastGlassDark = layout.isDarkTheme
            self.buttonGlassContainer.update(size: buttonFrame.size, isDark: layout.isDarkTheme, transition: .immediate)
            self.buttonGlassView.update(
                size: buttonFrame.size,
                cornerRadius: buttonFrame.height * 0.5,
                isDark: layout.isDarkTheme,
                tintColor: .init(kind: .panel),
                isInteractive: true,
                transition: .immediate
            )
        }
        self.updateButtonIcon(tintColor: layout.iconTintColor, animated: false)

        let showsControls = !layout.isShowingResult
        if !showsControls {
            self.isPanelVisible = false
        }
        let panelAlpha: CGFloat = self.isPanelVisible ? 1.0 : 0.0
        if let panel = self.panel {
            let panelHeight = GGMaskChipsPanel.height
            let idealY = min(buttonFrame.minY - panelHeight - 12.0, layout.previewFrame.maxY + 12.0)
            let panelY = max(layout.safeInsets.top + 8.0, min(buttonFrame.minY - panelHeight - 10.0, idealY))
            let targetPanelFrame = CGRect(x: 16.0, y: panelY, width: max(120.0, layout.containerSize.width - 32.0), height: panelHeight)
            let savedPanelTransform = panel.transform
            panel.transform = .identity
            panel.frame = targetPanelFrame
            panel.updateAppearance(isDark: layout.isDarkTheme)
            panel.transform = savedPanelTransform
            panel.isUserInteractionEnabled = self.isPanelVisible
            if self.isPanelVisible {
                panel.activate()
            }
        }
        let apply = {
            self.buttonContainer.alpha = showsControls ? 1.0 : 0.0
            self.panel?.alpha = panelAlpha
            self.panel?.transform = self.isPanelVisible
                ? .identity
                : CGAffineTransform(translationX: 0.0, y: 10.0).scaledBy(x: 0.94, y: 0.94)
        }
        if animated {
            UIView.animate(withDuration: 0.34, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
        } else {
            apply()
        }
        self.buttonContainer.isUserInteractionEnabled = showsControls
    }

    func invalidate() {
        if self.isInvalidated {
            return
        }
        self.isInvalidated = true
        self.maskChangeDisposable?.dispose()
        self.maskChangeDisposable = nil
        self.panel?.invalidate()
    }
}

/// A view whose empty areas let touches through to the screen below.
final class GGPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }
}

/// The horizontal strip of masks in the camera: «none», built-in masks, own masks, catalog masks.
final class GGMaskChipsPanel: UIView {
    static let height: CGFloat = 80.0

    private struct Chip {
        let selection: GGMaskSelection
        let view: UIButton
    }

    private let accountId: GGAccountID
    private let glassContainer = GlassBackgroundContainerView()
    private let glassView = GlassBackgroundView()
    private let scrollView = UIScrollView()
    private var chips: [Chip] = []
    private var isActive = false
    private let disposables = DisposableSet()
    private var userEntries: [GGMaskStoreEntry] = []
    private var catalogEntries: [GGMaskCatalogEntry] = []
    private var thumbnails: [String: UIImage] = [:]
    private var isDark = true
    private var lastGlassSize: CGSize = .zero

    init(accountId: GGAccountID) {
        self.accountId = accountId
        super.init(frame: .zero)
        self.backgroundColor = .clear
        self.layer.cornerRadius = 22.0
        self.layer.cornerCurve = .continuous
        self.clipsToBounds = true

        self.glassContainer.isUserInteractionEnabled = false
        self.addSubview(self.glassContainer)
        self.glassContainer.contentView.addSubview(self.glassView)

        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.alwaysBounceHorizontal = true
        self.addSubview(self.scrollView)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func updateAppearance(isDark: Bool) {
        guard self.isDark != isDark || self.lastGlassSize != self.bounds.size else {
            return
        }
        self.isDark = isDark
        self.updateGlass()
    }

    private func updateGlass() {
        guard self.bounds.width > 1.0 && self.bounds.height > 1.0 else {
            return
        }
        self.lastGlassSize = self.bounds.size
        self.glassContainer.frame = self.bounds
        self.glassView.frame = self.bounds
        self.glassContainer.update(size: self.bounds.size, isDark: self.isDark, transition: .immediate)
        self.glassView.update(
            size: self.bounds.size,
            cornerRadius: 22.0,
            isDark: self.isDark,
            tintColor: .init(kind: .panel),
            isInteractive: false,
            transition: .immediate
        )
    }

    /// First open: load own masks and the catalog (only now, not when the camera opens).
    func activate() {
        if self.isActive {
            return
        }
        self.isActive = true
        self.disposables.add((GGMaskStore.shared.entries |> deliverOnMainQueue).start(next: { [weak self] entries in
            self?.userEntries = entries
            self?.rebuild()
        }))
        self.disposables.add((GGMaskCatalog.shared.entries |> deliverOnMainQueue).start(next: { [weak self] entries in
            self?.catalogEntries = entries
            self?.rebuild()
        }))
        self.disposables.add((GGMaskEngine.shared.changes.get() |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.updateSelection()
        }))
        GGMaskCatalog.shared.refreshIfNeeded()
        self.rebuild()
    }

    func invalidate() {
        self.disposables.dispose()
    }

    private func rebuild() {
        for chip in self.chips {
            chip.view.removeFromSuperview()
        }
        self.chips = []
        var items: [(GGMaskSelection, String?, UIImage?)] = [(.none, "✕", nil)]
        for id in GGBuiltInMasks.ids {
            items.append((.builtIn(id), GGBuiltInMasks.glyph(id: id), nil))
        }
        let languageCode = GGLocalization.shared.languageCode
        for entry in self.userEntries {
            let initial = String(entry.manifest.displayName(languageCode: languageCode).prefix(1)).uppercased()
            items.append((.user(entry.id), initial, GGMaskStore.shared.thumbnail(id: entry.id)))
        }
        for entry in self.catalogEntries {
            items.append((.catalog(entry.id), nil, self.thumbnails[entry.id]))
            if self.thumbnails[entry.id] == nil {
                self.loadThumbnail(entry)
            }
        }
        for (selection, glyph, image) in items {
            let button = UIButton(type: .custom)
            button.backgroundColor = UIColor(white: 1.0, alpha: 0.14)
            button.clipsToBounds = true
            if let image {
                button.setImage(image, for: .normal)
                button.imageView?.contentMode = .scaleAspectFill
            } else if let glyph {
                button.setTitle(glyph, for: .normal)
                button.titleLabel?.font = UIFont.systemFont(ofSize: 26.0)
            }
            button.addTarget(self, action: #selector(self.chipPressed(_:)), for: .touchUpInside)
            self.scrollView.addSubview(button)
            self.chips.append(Chip(selection: selection, view: button))
        }
        self.setNeedsLayout()
        self.updateSelection()
    }

    private func loadThumbnail(_ entry: GGMaskCatalogEntry) {
        self.disposables.add((GGMaskCatalog.shared.thumbnail(entry: entry) |> deliverOnMainQueue).start(next: { [weak self] image in
            guard let self, let image else {
                return
            }
            self.thumbnails[entry.id] = image
            if let chip = self.chips.first(where: { $0.selection == .catalog(entry.id) }) {
                chip.view.setImage(image, for: .normal)
                chip.view.imageView?.contentMode = .scaleAspectFill
            }
        }))
    }

    private func updateSelection() {
        let current = GGMaskEngine.selection(for: self.accountId)
        for chip in self.chips {
            let isSelected = chip.selection == current
            chip.view.layer.borderWidth = isSelected ? 2.5 : 0.0
            chip.view.layer.borderColor = UIColor.systemBlue.cgColor
        }
    }

    @objc private func chipPressed(_ sender: UIButton) {
        guard let chip = self.chips.first(where: { $0.view === sender }) else {
            return
        }
        GGMaskEngine.shared.select(chip.selection, account: self.accountId)
        self.updateSelection()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.updateGlass()
        self.scrollView.frame = self.bounds
        let side = self.bounds.height - 16.0
        var x: CGFloat = 12.0
        for chip in self.chips {
            chip.view.frame = CGRect(x: x, y: 8.0, width: side, height: side)
            chip.view.layer.cornerRadius = side / 2.0
            x += side + 8.0
        }
        self.scrollView.contentSize = CGSize(width: x + 4.0, height: self.bounds.height)
    }
}

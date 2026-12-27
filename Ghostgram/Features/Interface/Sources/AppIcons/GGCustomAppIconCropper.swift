import Foundation
import UIKit
import TelegramPresentationData
import GGCore

/// Interactive square/squircle icon cropper for custom Gallery app icons:
/// pinch-to-zoom, pan, double-tap zoom, 90-degree rotate, live Home Screen preview, and editable icon title.
final class GGCustomAppIconCropController: UIViewController, UIScrollViewDelegate, UITextFieldDelegate {
    private var workingImage: UIImage
    private let initialLabel: String
    private let accentColor: UIColor
    private let cancelTitle: String
    private let onComplete: (Data, String, Bool) -> Void

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let overlayView = GGCropApertureOverlayView()

    private let bottomPanel = UIView()
    private let previewIconView = UIImageView()
    private let previewTitleLabel = UILabel()
    private let rotateButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)
    private let nameField = UITextField()
    private let installButton = UIButton(type: .system)

    private var cropRect: CGRect = .zero
    private var lastLayoutSize: CGSize = .zero
    private var keyboardHeight: CGFloat = 0.0

    init(
        image: UIImage,
        initialLabel: String,
        theme: PresentationTheme,
        strings: PresentationStrings,
        onComplete: @escaping (Data, String, Bool) -> Void
    ) {
        self.workingImage = image
        self.initialLabel = initialLabel
        self.accentColor = theme.list.itemAccentColor
        self.cancelTitle = strings.Common_Cancel
        self.onComplete = onComplete
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .black

        self.title = GGStrings.Interface.AppIcon.cropTitle
        if let navBar = self.navigationController?.navigationBar {
            let appearance = UINavigationBarAppearance()
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = UIColor(white: 0.07, alpha: 1.0)
            appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
            navBar.standardAppearance = appearance
            navBar.scrollEdgeAppearance = appearance
            navBar.tintColor = .white
        }

        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: self.cancelTitle,
            style: .plain,
            target: self,
            action: #selector(self.cancelTapped)
        )
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "square.and.arrow.up"),
            style: .plain,
            target: self,
            action: #selector(self.shareProfileTapped)
        )

        self.scrollView.delegate = self
        self.scrollView.minimumZoomScale = 1.0
        self.scrollView.maximumZoomScale = 6.0
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.showsVerticalScrollIndicator = false
        self.scrollView.bouncesZoom = true
        self.scrollView.alwaysBounceHorizontal = true
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.scrollView.backgroundColor = .black
        self.view.addSubview(self.scrollView)

        self.imageView.image = self.workingImage
        self.imageView.contentMode = .scaleToFill
        self.scrollView.addSubview(self.imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(self.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        self.scrollView.addGestureRecognizer(doubleTap)

        self.overlayView.isUserInteractionEnabled = false
        self.view.addSubview(self.overlayView)

        self.bottomPanel.backgroundColor = UIColor(white: 0.09, alpha: 0.96)
        self.bottomPanel.layer.cornerRadius = 22.0
        self.bottomPanel.layer.cornerCurve = .continuous
        self.bottomPanel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        self.view.addSubview(self.bottomPanel)

        self.previewIconView.contentMode = .scaleAspectFill
        self.previewIconView.clipsToBounds = true
        self.previewIconView.layer.cornerRadius = 11.0
        self.previewIconView.layer.cornerCurve = .continuous
        self.previewIconView.layer.borderWidth = 0.5
        self.previewIconView.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
        self.bottomPanel.addSubview(self.previewIconView)

        self.previewTitleLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        self.previewTitleLabel.textColor = UIColor(white: 0.92, alpha: 1.0)
        self.previewTitleLabel.textAlignment = .center
        self.previewTitleLabel.lineBreakMode = .byTruncatingTail
        self.previewTitleLabel.text = self.initialLabel
        self.bottomPanel.addSubview(self.previewTitleLabel)

        let toolConfig = UIImage.SymbolConfiguration(pointSize: 16.0, weight: .medium)
        self.configureToolButton(self.rotateButton, symbol: "rotate.right", config: toolConfig, action: #selector(self.rotateTapped))
        self.configureToolButton(self.resetButton, symbol: "arrow.counterclockwise", config: toolConfig, action: #selector(self.resetTapped))

        self.nameField.delegate = self
        self.nameField.text = self.initialLabel
        self.nameField.placeholder = GGStrings.Interface.AppIcon.namePlaceholder
        self.nameField.textColor = .white
        self.nameField.tintColor = self.accentColor
        self.nameField.font = UIFont.systemFont(ofSize: 15.0, weight: .regular)
        self.nameField.backgroundColor = UIColor(white: 1.0, alpha: 0.11)
        self.nameField.layer.cornerRadius = 12.0
        self.nameField.layer.cornerCurve = .continuous
        self.nameField.clearButtonMode = .whileEditing
        self.nameField.returnKeyType = .done
        self.nameField.attributedPlaceholder = NSAttributedString(
            string: GGStrings.Interface.AppIcon.namePlaceholder,
            attributes: [.foregroundColor: UIColor(white: 1.0, alpha: 0.4)]
        )
        let leftPad = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 12.0, height: 40.0))
        self.nameField.leftView = leftPad
        self.nameField.leftViewMode = .always
        self.nameField.addTarget(self, action: #selector(self.nameChanged), for: .editingChanged)
        self.bottomPanel.addSubview(self.nameField)

        self.installButton.backgroundColor = self.accentColor
        self.installButton.setTitle(GGStrings.Interface.AppIcon.installAction, for: .normal)
        self.installButton.setTitleColor(.white, for: .normal)
        self.installButton.titleLabel?.font = UIFont.systemFont(ofSize: 16.0, weight: .semibold)
        self.installButton.layer.cornerRadius = 14.0
        self.installButton.layer.cornerCurve = .continuous
        self.installButton.addTarget(self, action: #selector(self.installTapped), for: .touchUpInside)
        self.bottomPanel.addSubview(self.installButton)

        let dismissKeyboardTap = UITapGestureRecognizer(target: self, action: #selector(self.dismissKeyboard))
        dismissKeyboardTap.cancelsTouchesInView = false
        self.view.addGestureRecognizer(dismissKeyboardTap)

        NotificationCenter.default.addObserver(self, selector: #selector(self.keyboardWillChange(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    private func configureToolButton(_ button: UIButton, symbol: String, config: UIImage.SymbolConfiguration, action: Selector) {
        button.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor(white: 1.0, alpha: 0.12)
        button.layer.cornerRadius = 12.0
        button.layer.cornerCurve = .continuous
        button.addTarget(self, action: action, for: .touchUpInside)
        self.bottomPanel.addSubview(button)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = self.view.bounds
        let safeTop = self.view.safeAreaInsets.top
        let safeBottom = self.view.safeAreaInsets.bottom

        let panelContentHeight: CGFloat = 142.0
        let panelHeight = panelContentHeight + (self.keyboardHeight > 0.0 ? 12.0 : max(16.0, safeBottom))
        let panelY = bounds.height - panelHeight - self.keyboardHeight
        self.bottomPanel.frame = CGRect(x: 0.0, y: panelY, width: bounds.width, height: panelHeight)

        let topRowY: CGFloat = 14.0
        let previewSide: CGFloat = 46.0
        self.previewIconView.frame = CGRect(x: 16.0, y: topRowY, width: previewSide, height: previewSide)
        self.previewTitleLabel.frame = CGRect(x: 6.0, y: self.previewIconView.frame.maxY + 3.0, width: previewSide + 20.0, height: 14.0)

        let toolSide: CGFloat = 40.0
        let resetX = bounds.width - 16.0 - toolSide
        let rotateX = resetX - 8.0 - toolSide
        self.resetButton.frame = CGRect(x: resetX, y: topRowY + 3.0, width: toolSide, height: toolSide)
        self.rotateButton.frame = CGRect(x: rotateX, y: topRowY + 3.0, width: toolSide, height: toolSide)

        let fieldX = self.previewIconView.frame.maxX + 12.0
        let fieldWidth = max(80.0, rotateX - 10.0 - fieldX)
        self.nameField.frame = CGRect(x: fieldX, y: topRowY + 3.0, width: fieldWidth, height: 40.0)

        self.installButton.frame = CGRect(x: 16.0, y: self.previewTitleLabel.frame.maxY + 14.0, width: bounds.width - 32.0, height: 48.0)

        let cropAreaTop = safeTop
        let cropAreaHeight = max(140.0, (bounds.height - (panelContentHeight + max(16.0, safeBottom))) - cropAreaTop)
        let cropSide = floor(min(bounds.width - 48.0, cropAreaHeight - 36.0, 320.0))
        let cropX = floor((bounds.width - cropSide) * 0.5)
        let cropY = floor(cropAreaTop + (cropAreaHeight - cropSide) * 0.5)
        self.cropRect = CGRect(x: cropX, y: cropY, width: cropSide, height: cropSide)

        self.scrollView.frame = bounds
        self.overlayView.frame = bounds
        self.overlayView.updateCropRect(self.cropRect)

        if self.lastLayoutSize != bounds.size {
            self.lastLayoutSize = bounds.size
            self.resetZoomAndCenter(animated: false)
            self.refreshPreviewThumbnail()
        }
    }

    private func resetZoomAndCenter(animated: Bool) {
        guard self.cropRect.width > 10.0 else { return }
        let imageSize = self.workingImage.size
        guard imageSize.width > 0.0, imageSize.height > 0.0 else { return }

        let fillScale = max(self.cropRect.width / imageSize.width, self.cropRect.height / imageSize.height)
        let baseWidth = ceil(imageSize.width * fillScale)
        let baseHeight = ceil(imageSize.height * fillScale)

        let apply = {
            self.scrollView.zoomScale = 1.0
            self.imageView.transform = .identity
            self.imageView.frame = CGRect(x: 0.0, y: 0.0, width: baseWidth, height: baseHeight)
            self.scrollView.contentSize = CGSize(width: baseWidth, height: baseHeight)

            let topInset = self.cropRect.minY
            let bottomInset = max(0.0, self.view.bounds.height - self.cropRect.maxY)
            let leftInset = self.cropRect.minX
            let rightInset = max(0.0, self.view.bounds.width - self.cropRect.maxX)
            self.scrollView.contentInset = UIEdgeInsets(top: topInset, left: leftInset, bottom: bottomInset, right: rightInset)

            let offsetX = (baseWidth - self.cropRect.width) * 0.5 - leftInset
            let offsetY = (baseHeight - self.cropRect.height) * 0.5 - topInset
            self.scrollView.contentOffset = CGPoint(x: offsetX, y: offsetY)
        }

        if animated {
            UIView.animate(withDuration: 0.28, delay: 0.0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2, options: [.beginFromCurrentState]) {
                apply()
            } completion: { _ in
                self.refreshPreviewThumbnail()
            }
        } else {
            apply()
        }
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return self.imageView
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        self.overlayView.setGridActive(true)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        self.overlayView.setGridActive(true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            self.overlayView.setGridActive(false)
            self.refreshPreviewThumbnail()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        self.overlayView.setGridActive(false)
        self.refreshPreviewThumbnail()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        self.overlayView.setGridActive(false)
        self.refreshPreviewThumbnail()
    }

    // MARK: - Actions

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if self.scrollView.zoomScale > 1.05 {
            self.resetZoomAndCenter(animated: true)
        } else {
            let point = gesture.location(in: self.imageView)
            let targetScale: CGFloat = 2.4
            let width = self.cropRect.width / targetScale
            let height = self.cropRect.height / targetScale
            let rect = CGRect(x: point.x - width * 0.5, y: point.y - height * 0.5, width: width, height: height)
            self.scrollView.zoom(to: rect, animated: true)
        }
    }

    @objc private func rotateTapped() {
        guard let rotated = self.rotated90Clockwise(self.workingImage) else {
            return
        }
        self.workingImage = rotated
        self.imageView.image = rotated
        self.resetZoomAndCenter(animated: false)
        self.refreshPreviewThumbnail()
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
    }

    @objc private func resetTapped() {
        self.resetZoomAndCenter(animated: true)
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
    }

    @objc private func nameChanged() {
        let text = self.nameField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.previewTitleLabel.text = text.isEmpty ? "Ghostgram" : text
    }

    @objc private func dismissKeyboard() {
        self.nameField.resignFirstResponder()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func keyboardWillChange(_ notification: Notification) {
        guard let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
            return
        }
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        let overlap = max(0.0, self.view.bounds.height - frame.origin.y)
        self.keyboardHeight = overlap
        UIView.animate(withDuration: duration) {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        self.keyboardHeight = 0.0
        UIView.animate(withDuration: duration) {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    @objc private func cancelTapped() {
        self.dismiss(animated: true)
    }

    @objc private func installTapped() {
        self.exportCropped(shareOnly: false)
    }

    @objc private func shareProfileTapped() {
        self.exportCropped(shareOnly: true)
    }

    private func exportCropped(shareOnly: Bool) {
        self.nameField.resignFirstResponder()
        guard let rendered = self.renderCroppedIcon(side: 512.0),
              let pngData = rendered.pngData() else {
            return
        }
        let rawLabel = self.nameField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = rawLabel.isEmpty ? "Ghostgram" : String(rawLabel.prefix(24))
        let completion = self.onComplete
        self.dismiss(animated: true) {
            completion(pngData, label, shareOnly)
        }
    }

    // MARK: - Rendering

    private func refreshPreviewThumbnail() {
        if let thumb = self.renderCroppedIcon(side: 138.0) {
            self.previewIconView.image = thumb
        }
    }

    private func renderCroppedIcon(side: CGFloat) -> UIImage? {
        guard self.cropRect.width > 10.0,
              self.imageView.bounds.width > 1.0,
              self.imageView.bounds.height > 1.0,
              self.workingImage.size.width > 1.0,
              self.workingImage.size.height > 1.0 else {
            return nil
        }
        let cropInImage = self.imageView.convert(self.cropRect, from: self.view)
        let scaleX = self.workingImage.size.width / self.imageView.bounds.width
        let scaleY = self.workingImage.size.height / self.imageView.bounds.height
        let sourceRect = CGRect(
            x: cropInImage.origin.x * scaleX,
            y: cropInImage.origin.y * scaleY,
            width: max(1.0, cropInImage.size.width * scaleX),
            height: max(1.0, cropInImage.size.height * scaleY)
        )

        let drawScaleX = side / sourceRect.width
        let drawScaleY = side / sourceRect.height
        let drawRect = CGRect(
            x: -sourceRect.origin.x * drawScaleX,
            y: -sourceRect.origin.y * drawScaleY,
            width: self.workingImage.size.width * drawScaleX,
            height: self.workingImage.size.height * drawScaleY
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0.0, y: 0.0, width: side, height: side))
            self.workingImage.draw(in: drawRect)
        }
    }

    private func rotated90Clockwise(_ image: UIImage) -> UIImage? {
        let size = image.size
        guard size.width > 0.0, size.height > 0.0 else { return nil }
        let newSize = CGSize(width: size.height, height: size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { ctx in
            ctx.cgContext.translateBy(x: newSize.width * 0.5, y: newSize.height * 0.5)
            ctx.cgContext.rotate(by: CGFloat.pi * 0.5)
            image.draw(in: CGRect(x: -size.width * 0.5, y: -size.height * 0.5, width: size.width, height: size.height))
        }
    }
}

private final class GGCropApertureOverlayView: UIView {
    private let scrimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let gridLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.backgroundColor = .clear

        self.scrimLayer.fillRule = .evenOdd
        self.scrimLayer.fillColor = UIColor.black.withAlphaComponent(0.68).cgColor
        self.layer.addSublayer(self.scrimLayer)

        self.gridLayer.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        self.gridLayer.lineWidth = 0.75
        self.gridLayer.fillColor = UIColor.clear.cgColor
        self.gridLayer.opacity = 0.22
        self.layer.addSublayer(self.gridLayer)

        self.borderLayer.strokeColor = UIColor.white.withAlphaComponent(0.88).cgColor
        self.borderLayer.lineWidth = 1.5
        self.borderLayer.fillColor = UIColor.clear.cgColor
        self.layer.addSublayer(self.borderLayer)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func updateCropRect(_ rect: CGRect) {
        let cornerRadius = floor(rect.width * 0.225)
        let fullPath = UIBezierPath(rect: self.bounds)
        let cutoutPath = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        fullPath.append(cutoutPath)
        fullPath.usesEvenOddFillRule = true

        self.scrimLayer.frame = self.bounds
        self.scrimLayer.path = fullPath.cgPath

        self.borderLayer.frame = self.bounds
        self.borderLayer.path = cutoutPath.cgPath

        let grid = UIBezierPath()
        let thirdW = rect.width / 3.0
        let thirdH = rect.height / 3.0
        for step in 1 ... 2 {
            let x = rect.minX + thirdW * CGFloat(step)
            grid.move(to: CGPoint(x: x, y: rect.minY))
            grid.addLine(to: CGPoint(x: x, y: rect.maxY))
            let y = rect.minY + thirdH * CGFloat(step)
            grid.move(to: CGPoint(x: rect.minX, y: y))
            grid.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        let gridMask = CAShapeLayer()
        gridMask.path = cutoutPath.cgPath
        self.gridLayer.frame = self.bounds
        self.gridLayer.path = grid.cgPath
        self.gridLayer.mask = gridMask
    }

    func setGridActive(_ active: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        self.gridLayer.opacity = active ? 0.65 : 0.22
        CATransaction.commit()
    }
}

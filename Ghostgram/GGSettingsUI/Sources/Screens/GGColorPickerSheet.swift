import Foundation
import UIKit
import Display
import TelegramPresentationData

/// 100% in-process UIKit color picker sheet with 2D saturation/brightness spectrum, hue bar,
/// quick swatches, editable `#RRGGBB` hex input, and explicit Cancel / Done buttons.
/// Replaces `UIColorPickerViewController` (whose XPC sheet drops callbacks on sideloaded iOS 26 builds).
public enum GGColorPickerSheet {
    public static func srgbComponents(of color: UIColor) -> (r: UInt32, g: UInt32, b: UInt32)? {
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = color.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let comps = converted.components, comps.count >= 3 {
            let r = UInt32(round(max(0.0, min(1.0, comps[0])) * 255.0))
            let g = UInt32(round(max(0.0, min(1.0, comps[1])) * 255.0))
            let b = UInt32(round(max(0.0, min(1.0, comps[2])) * 255.0))
            return (r, g, b)
        }
        var red: CGFloat = 0.0
        var green: CGFloat = 0.0
        var blue: CGFloat = 0.0
        var alpha: CGFloat = 0.0
        if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            return (
                UInt32(round(max(0.0, min(1.0, red)) * 255.0)),
                UInt32(round(max(0.0, min(1.0, green)) * 255.0)),
                UInt32(round(max(0.0, min(1.0, blue)) * 255.0))
            )
        }
        var white: CGFloat = 0.0
        if color.getWhite(&white, alpha: &alpha) {
            let v = UInt32(round(max(0.0, min(1.0, white)) * 255.0))
            return (v, v, v)
        }
        return nil
    }

    public static func hexString(of color: UIColor) -> String {
        guard let c = GGColorPickerSheet.srgbComponents(of: color) else {
            return "FFFFFF"
        }
        return String(format: "%02X%02X%02X", c.r, c.g, c.b)
    }

    public static func makeController(
        initialColor: UIColor,
        theme: PresentationTheme,
        strings: PresentationStrings,
        onApply: @escaping (UIColor) -> Void
    ) -> UIViewController {
        let picker = GGColorPickerViewController(initialColor: initialColor, theme: theme, strings: strings, onApply: onApply)
        let nav = UINavigationController(rootViewController: picker)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.selectedDetentIdentifier = .large
        }
        return nav
    }
}

private final class GGColorPickerViewController: UIViewController, UITextFieldDelegate {
    private let theme: PresentationTheme
    private let strings: PresentationStrings
    private let onApply: (UIColor) -> Void

    private var hue: CGFloat = 0.6
    private var saturation: CGFloat = 0.8
    private var brightness: CGFloat = 0.9

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let previewBanner = UIView()
    private let hexField = UITextField()
    private let spectrumView = GGSpectrumSquareView()
    private let hueSlider = GGHueBarView()
    private let swatchesGrid = UIStackView()
    private var isUpdatingFields = false

    private static let presetColors: [UInt32] = [
        0x000000, 0x1C1C1E, 0x48484A, 0x8E8E93, 0xD1D1D6, 0xFFFFFF,
        0xFF3B30, 0xFF6B6B, 0xFF9500, 0xFFCC00, 0x34C759, 0x00C7BE,
        0x32ADE6, 0x007AFF, 0x5856D6, 0xAF52DE, 0xFF2D55, 0xA2845E
    ]

    init(initialColor: UIColor, theme: PresentationTheme, strings: PresentationStrings, onApply: @escaping (UIColor) -> Void) {
        self.theme = theme
        self.strings = strings
        self.onApply = onApply
        super.init(nibName: nil, bundle: nil)

        let normalized: UIColor
        if let c = GGColorPickerSheet.srgbComponents(of: initialColor) {
            normalized = UIColor(red: CGFloat(c.r) / 255.0, green: CGFloat(c.g) / 255.0, blue: CGFloat(c.b) / 255.0, alpha: 1.0)
        } else {
            normalized = initialColor
        }
        var h: CGFloat = 0.0
        var s: CGFloat = 0.0
        var b: CGFloat = 0.0
        var a: CGFloat = 0.0
        if normalized.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            self.hue = h
            self.saturation = s
            self.brightness = b
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var currentColor: UIColor {
        return UIColor(hue: self.hue, saturation: self.saturation, brightness: self.brightness, alpha: 1.0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let isDark = self.theme.overallDarkAppearance
        self.overrideUserInterfaceStyle = isDark ? .dark : .light
        self.view.backgroundColor = self.theme.list.blocksBackgroundColor
        self.title = self.strings.Paint_ColorTitle

        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: self.strings.Common_Cancel,
            style: .plain,
            target: self,
            action: #selector(self.cancelTapped)
        )
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: self.strings.Common_Done,
            style: .done,
            target: self,
            action: #selector(self.doneTapped)
        )

        self.scrollView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.keyboardDismissMode = .onDrag
        self.view.addSubview(self.scrollView)

        self.contentStack.axis = .vertical
        self.contentStack.spacing = 16.0
        self.contentStack.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.addSubview(self.contentStack)

        NSLayoutConstraint.activate([
            self.scrollView.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            self.scrollView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.scrollView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.scrollView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),

            self.contentStack.topAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.topAnchor, constant: 16.0),
            self.contentStack.leadingAnchor.constraint(equalTo: self.scrollView.frameLayoutGuide.leadingAnchor, constant: 16.0),
            self.contentStack.trailingAnchor.constraint(equalTo: self.scrollView.frameLayoutGuide.trailingAnchor, constant: -16.0),
            self.contentStack.bottomAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.bottomAnchor, constant: -24.0)
        ])

        // Top row: live swatch + editable HEX field
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.spacing = 12.0
        headerRow.alignment = .center

        self.previewBanner.layer.cornerRadius = 12.0
        self.previewBanner.layer.borderWidth = 1.0
        self.previewBanner.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.18) : UIColor(white: 0.0, alpha: 0.12)).cgColor
        self.previewBanner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            self.previewBanner.widthAnchor.constraint(equalToConstant: 72.0),
            self.previewBanner.heightAnchor.constraint(equalToConstant: 44.0)
        ])
        headerRow.addArrangedSubview(self.previewBanner)

        self.hexField.borderStyle = .none
        self.hexField.backgroundColor = self.theme.list.itemBlocksBackgroundColor
        self.hexField.textColor = self.theme.list.itemPrimaryTextColor
        self.hexField.font = UIFont.monospacedSystemFont(ofSize: 16.0, weight: .semibold)
        self.hexField.autocapitalizationType = .allCharacters
        self.hexField.autocorrectionType = .no
        self.hexField.returnKeyType = .done
        self.hexField.layer.cornerRadius = 12.0
        self.hexField.leftView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 12.0, height: 44.0))
        self.hexField.leftViewMode = .always
        self.hexField.delegate = self
        self.hexField.addTarget(self, action: #selector(self.hexFieldChanged), for: .editingChanged)
        self.hexField.translatesAutoresizingMaskIntoConstraints = false
        self.hexField.heightAnchor.constraint(equalToConstant: 44.0).isActive = true
        headerRow.addArrangedSubview(self.hexField)
        self.contentStack.addArrangedSubview(headerRow)

        // 2D Saturation/Brightness spectrum
        self.spectrumView.translatesAutoresizingMaskIntoConstraints = false
        self.spectrumView.heightAnchor.constraint(equalToConstant: 210.0).isActive = true
        self.spectrumView.onChange = { [weak self] sat, bri in
            guard let self else { return }
            self.saturation = sat
            self.brightness = bri
            self.syncUI(updateHex: true)
        }
        self.contentStack.addArrangedSubview(self.spectrumView)

        // Rainbow Hue slider
        self.hueSlider.translatesAutoresizingMaskIntoConstraints = false
        self.hueSlider.heightAnchor.constraint(equalToConstant: 32.0).isActive = true
        self.hueSlider.onChange = { [weak self] h in
            guard let self else { return }
            self.hue = h
            self.syncUI(updateHex: true)
        }
        self.contentStack.addArrangedSubview(self.hueSlider)

        // Swatches grid (3 rows x 6)
        self.swatchesGrid.axis = .vertical
        self.swatchesGrid.spacing = 10.0
        for rowIdx in 0 ..< 3 {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10.0
            row.distribution = .fillEqually
            for colIdx in 0 ..< 6 {
                let rgb = GGColorPickerViewController.presetColors[rowIdx * 6 + colIdx]
                let button = UIButton(type: .custom)
                button.backgroundColor = UIColor(rgb: rgb)
                button.layer.cornerRadius = 12.0
                button.layer.borderWidth = 1.0
                button.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.16) : UIColor(white: 0.0, alpha: 0.12)).cgColor
                button.heightAnchor.constraint(equalToConstant: 38.0).isActive = true
                button.addAction(UIAction(handler: { [weak self] _ in
                    self?.applyPresetRGB(rgb)
                }), for: .touchUpInside)
                row.addArrangedSubview(button)
            }
            self.swatchesGrid.addArrangedSubview(row)
        }
        self.contentStack.addArrangedSubview(self.swatchesGrid)

        // Full-width Apply button for instant clarity
        var applyConfig = UIButton.Configuration.filled()
        applyConfig.title = self.strings.Common_Done
        applyConfig.baseBackgroundColor = self.theme.list.itemAccentColor
        applyConfig.baseForegroundColor = .white
        applyConfig.cornerStyle = .large
        applyConfig.contentInsets = NSDirectionalEdgeInsets(top: 13.0, leading: 16.0, bottom: 13.0, trailing: 16.0)
        let applyButton = UIButton(configuration: applyConfig)
        applyButton.addTarget(self, action: #selector(self.doneTapped), for: .touchUpInside)
        self.contentStack.addArrangedSubview(applyButton)

        self.syncUI(updateHex: true)
    }

    private func applyPresetRGB(_ rgb: UInt32) {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        let color = UIColor(red: r, green: g, blue: b, alpha: 1.0)
        var h: CGFloat = 0.0
        var s: CGFloat = 0.0
        var br: CGFloat = 0.0
        var a: CGFloat = 0.0
        if color.getHue(&h, saturation: &s, brightness: &br, alpha: &a) {
            self.hue = h
            self.saturation = s
            self.brightness = br
            self.syncUI(updateHex: true)
        }
    }

    private func syncUI(updateHex: Bool) {
        let color = self.currentColor
        self.previewBanner.backgroundColor = color
        self.spectrumView.update(hue: self.hue, saturation: self.saturation, brightness: self.brightness)
        self.hueSlider.update(hue: self.hue)
        if updateHex {
            self.isUpdatingFields = true
            self.hexField.text = "#" + GGColorPickerSheet.hexString(of: color)
            self.isUpdatingFields = false
        }
    }

    @objc private func hexFieldChanged() {
        guard !self.isUpdatingFields else { return }
        var raw = (self.hexField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") {
            raw.removeFirst()
        }
        guard raw.count == 6, let rgb = UInt32(raw, radix: 16) else {
            return
        }
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        let color = UIColor(red: r, green: g, blue: b, alpha: 1.0)
        var h: CGFloat = 0.0
        var s: CGFloat = 0.0
        var br: CGFloat = 0.0
        var a: CGFloat = 0.0
        if color.getHue(&h, saturation: &s, brightness: &br, alpha: &a) {
            self.hue = h
            self.saturation = s
            self.brightness = br
            self.syncUI(updateHex: false)
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func cancelTapped() {
        self.dismiss(animated: true)
    }

    @objc private func doneTapped() {
        let picked = self.currentColor
        self.onApply(picked)
        self.dismiss(animated: true)
    }
}

private final class GGSpectrumSquareView: UIView {
    var onChange: ((CGFloat, CGFloat) -> Void)?

    private let baseLayer = CALayer()
    private let satLayer = CAGradientLayer()
    private let valLayer = CAGradientLayer()
    private let thumb = UIView()
    private var saturation: CGFloat = 0.8
    private var brightness: CGFloat = 0.9

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.cornerRadius = 14.0
        self.clipsToBounds = true
        self.isMultipleTouchEnabled = false

        self.layer.addSublayer(self.baseLayer)

        self.satLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.satLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.satLayer.colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0.0).cgColor]
        self.layer.addSublayer(self.satLayer)

        self.valLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.valLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.valLayer.colors = [UIColor.black.withAlphaComponent(0.0).cgColor, UIColor.black.cgColor]
        self.layer.addSublayer(self.valLayer)

        self.thumb.bounds = CGRect(x: 0.0, y: 0.0, width: 24.0, height: 24.0)
        self.thumb.layer.cornerRadius = 12.0
        self.thumb.layer.borderWidth = 3.0
        self.thumb.layer.borderColor = UIColor.white.cgColor
        self.thumb.layer.shadowColor = UIColor.black.cgColor
        self.thumb.layer.shadowOpacity = 0.4
        self.thumb.layer.shadowRadius = 3.0
        self.thumb.layer.shadowOffset = .zero
        self.thumb.isUserInteractionEnabled = false
        self.addSubview(self.thumb)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        self.saturation = saturation
        self.brightness = brightness
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.baseLayer.backgroundColor = UIColor(hue: hue, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor
        self.thumb.backgroundColor = UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1.0)
        self.layoutThumb()
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.baseLayer.frame = self.bounds
        self.satLayer.frame = self.bounds
        self.valLayer.frame = self.bounds
        self.layoutThumb()
        CATransaction.commit()
    }

    private func layoutThumb() {
        guard self.bounds.width > 1.0, self.bounds.height > 1.0 else { return }
        self.thumb.center = CGPoint(
            x: max(0.0, min(self.bounds.width, self.saturation * self.bounds.width)),
            y: max(0.0, min(self.bounds.height, (1.0 - self.brightness) * self.bounds.height))
        )
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.handleTouches(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.handleTouches(touches)
    }

    private func handleTouches(_ touches: Set<UITouch>) {
        guard let touch = touches.first, self.bounds.width > 1.0, self.bounds.height > 1.0 else { return }
        let pt = touch.location(in: self)
        let sat = max(0.0, min(1.0, pt.x / self.bounds.width))
        let bri = max(0.0, min(1.0, 1.0 - pt.y / self.bounds.height))
        self.onChange?(sat, bri)
    }
}

private final class GGHueBarView: UIView {
    var onChange: ((CGFloat) -> Void)?

    private let gradientLayer = CAGradientLayer()
    private let thumb = UIView()
    private var hue: CGFloat = 0.6

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.cornerRadius = 16.0
        self.clipsToBounds = false
        self.isMultipleTouchEnabled = false

        self.gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.gradientLayer.colors = [
            UIColor(hue: 0.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor,
            UIColor(hue: 1.0 / 6.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor,
            UIColor(hue: 2.0 / 6.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor,
            UIColor(hue: 3.0 / 6.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor,
            UIColor(hue: 4.0 / 6.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor,
            UIColor(hue: 5.0 / 6.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor,
            UIColor(hue: 1.0, saturation: 1.0, brightness: 1.0, alpha: 1.0).cgColor
        ]
        self.gradientLayer.cornerRadius = 12.0
        self.layer.addSublayer(self.gradientLayer)

        self.thumb.bounds = CGRect(x: 0.0, y: 0.0, width: 28.0, height: 28.0)
        self.thumb.layer.cornerRadius = 14.0
        self.thumb.layer.borderWidth = 3.0
        self.thumb.layer.borderColor = UIColor.white.cgColor
        self.thumb.layer.shadowColor = UIColor.black.cgColor
        self.thumb.layer.shadowOpacity = 0.35
        self.thumb.layer.shadowRadius = 3.0
        self.thumb.layer.shadowOffset = .zero
        self.thumb.isUserInteractionEnabled = false
        self.addSubview(self.thumb)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(hue: CGFloat) {
        self.hue = hue
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.thumb.backgroundColor = UIColor(hue: hue, saturation: 1.0, brightness: 1.0, alpha: 1.0)
        self.layoutThumb()
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.gradientLayer.frame = CGRect(x: 0.0, y: floor((self.bounds.height - 24.0) * 0.5), width: self.bounds.width, height: 24.0)
        self.layoutThumb()
        CATransaction.commit()
    }

    private func layoutThumb() {
        guard self.bounds.width > 1.0 else { return }
        let usable = max(1.0, self.bounds.width - 28.0)
        self.thumb.center = CGPoint(x: 14.0 + max(0.0, min(1.0, self.hue)) * usable, y: self.bounds.midY)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.handleTouches(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.handleTouches(touches)
    }

    private func handleTouches(_ touches: Set<UITouch>) {
        guard let touch = touches.first, self.bounds.width > 1.0 else { return }
        let pt = touch.location(in: self)
        let usable = max(1.0, self.bounds.width - 28.0)
        let h = max(0.0, min(0.9999, (pt.x - 14.0) / usable))
        self.onChange?(h)
    }
}

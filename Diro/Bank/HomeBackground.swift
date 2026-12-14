import UIKit
import PhotosUI

/// The picture behind the top of Home: one of Diro's colour themes, or the person's own photo.
/// The photo is kept only on this iPhone (in the app's own folder, encrypted while the phone is locked).
/// It is never uploaded, and it is removed when the person picks a colour again or removes it.
final class HomeBackground {
    static let shared = HomeBackground()
    static let didChange = Notification.Name("HomeBackground.didChange")

    struct Theme: Equatable {
        let id: String
        let name: String
        /// Top to bottom. The top is dark enough for white text; the bottom is light, under the glass buttons.
        let colors: [UIColor]
    }

    static let themes: [Theme] = [
        Theme(id: "blue", name: "Diraco blue", colors: [UIColor(hex: 0x1F4E96), UIColor(hex: 0x2B6CB8), UIColor(hex: 0x6295D1), UIColor(hex: 0xB9D4EC)]),
        Theme(id: "night", name: "Night", colors: [UIColor(hex: 0x0B1424), UIColor(hex: 0x1B2A4A), UIColor(hex: 0x3A4E7A), UIColor(hex: 0x8FA3C8)]),
        Theme(id: "sunset", name: "Sunset", colors: [UIColor(hex: 0x6E2843), UIColor(hex: 0xA8405A), UIColor(hex: 0xD9735C), UIColor(hex: 0xF6C7A1)]),
        Theme(id: "oasis", name: "Oasis", colors: [UIColor(hex: 0x0F4C45), UIColor(hex: 0x1E7A6B), UIColor(hex: 0x4FAE96), UIColor(hex: 0xBFE6D8)]),
        Theme(id: "desert", name: "Desert", colors: [UIColor(hex: 0x5A3B1F), UIColor(hex: 0x8C5A2B), UIColor(hex: 0xC48A4E), UIColor(hex: 0xEBD3AE)]),
        Theme(id: "graphite", name: "Graphite", colors: [UIColor(hex: 0x1C1C1E), UIColor(hex: 0x3A3A3C), UIColor(hex: 0x6E6E73), UIColor(hex: 0xC7C7CC)]),
    ]

    private let key = "DiroHomeBackground"
    private let defaults = UserDefaults.standard
    private var cachedPhoto: UIImage?
    private var photoLoaded = false

    /// The chosen colour theme. With a photo, it still colours what shows when Home is pulled down.
    var theme: Theme {
        let id = defaults.string(forKey: key) ?? "blue"
        return Self.themes.first { $0.id == id } ?? Self.themes[0]
    }

    var photo: UIImage? {
        if !photoLoaded {
            photoLoaded = true
            if let data = try? Data(contentsOf: Self.photoURL) { cachedPhoto = UIImage(data: data) }
        }
        return cachedPhoto
    }

    /// Behind the status bar and when Home is pulled down.
    var topColor: UIColor { photo == nil ? theme.colors[0] : .black }

    func choose(_ theme: Theme) {
        defaults.set(theme.id, forKey: key)
        removePhoto(notify: false)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Makes the photo smaller (Home never needs more than about 1,600 px) and keeps it in the app's folder.
    func setPhoto(_ image: UIImage) throws {
        let small = Self.resized(image, maxSide: 1600)
        guard let data = small.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        let folder = Self.photoURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: Self.photoURL, options: [.atomic, .completeFileProtection])
        cachedPhoto = small
        photoLoaded = true
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func removePhoto(notify: Bool = true) {
        try? FileManager.default.removeItem(at: Self.photoURL)
        cachedPhoto = nil
        photoLoaded = true
        if notify { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }

    private static var photoURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Diro", isDirectory: true).appendingPathComponent("home-background.jpg")
    }

    private static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// The top of Home: the colour theme, or the photo with a soft dark shade so the white text stays readable.
final class HomeBackgroundView: UIView {
    private let gradient = CAGradientLayer()
    private let photoView = UIImageView()
    private let shade = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.addSublayer(gradient)
        photoView.contentMode = .scaleAspectFill
        photoView.clipsToBounds = true
        photoView.isAccessibilityElement = false
        addSubview(photoView)
        // Darker at the top (greeting and balance), lighter in the middle, a little darker under the buttons.
        shade.colors = [UIColor.black.withAlphaComponent(0.5).cgColor, UIColor.black.withAlphaComponent(0.2).cgColor,
                        UIColor.black.withAlphaComponent(0.3).cgColor]
        shade.locations = [0, 0.55, 1]
        photoView.layer.addSublayer(shade)
        apply()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(_ store: HomeBackground = .shared) {
        gradient.colors = store.theme.colors.map(\.cgColor)
        gradient.locations = [0, 0.3, 0.7, 1]
        photoView.image = store.photo
        photoView.isHidden = store.photo == nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        photoView.frame = bounds
        shade.frame = photoView.bounds
        CATransaction.commit()
    }
}

/// Settings → Home background: colour themes, or a photo from the person's library.
final class HomeBackgroundViewController: AccountScreen, PHPickerViewControllerDelegate {
    private let preview = HomeBackgroundView()
    private let swatches = UIStackView()
    private let removeButton = BankButton("Remove photo", icon: "trash", style: .outline, size: 15)

    init() { super.init(title: "Home background") }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never

        // A small Home, to see the choice before going back.
        preview.layer.cornerRadius = 24
        preview.layer.cornerCurve = .continuous
        preview.heightAnchor.constraint(equalToConstant: 190).isActive = true
        preview.isAccessibilityElement = true
        preview.accessibilityLabel = "Preview of the top of Home"
        let hello = Bank.label("Good afternoon", .semibold, 13, color: UIColor.white.withAlphaComponent(0.85))
        let amount = Bank.label("AED 250.00", .heavy, 34, color: .white)
        let sample = Bank.vstack([hello, amount], spacing: 4, alignment: .leading)
        sample.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(sample)
        NSLayoutConstraint.activate([
            sample.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 20),
            sample.topAnchor.constraint(equalTo: preview.topAnchor, constant: 28),
        ])

        swatches.axis = .vertical
        swatches.spacing = 16

        let choose = BankButton("Choose a photo", icon: "photo", style: .filled, size: 15)
        choose.addTarget(self, action: #selector(pickPhoto), for: .touchUpInside)
        removeButton.addTarget(self, action: #selector(removePhoto), for: .touchUpInside)
        let note = Bank.label("Your photo stays on this iPhone. Diro never uploads it.", .regular, 13,
                              color: Bank.muted, style: .footnote, lines: 0)

        for (v, space) in [(preview, 28), (Bank.label("Colours", .bold, 20, color: Bank.ink, style: .title3), 14),
                           (swatches, 32), (Bank.label("Your own photo", .bold, 20, color: Bank.ink, style: .title3), 14),
                           (choose, 10), (removeButton, 12), (note, 0)] as [(UIView, CGFloat)] {
            content.addArrangedSubview(v)
            content.setCustomSpacing(space, after: v)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: HomeBackground.didChange, object: nil)
        update()
    }

    @objc private func update() {
        let store = HomeBackground.shared
        preview.apply(store)
        removeButton.isHidden = store.photo == nil
        swatches.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let themes = HomeBackground.themes
        for start in stride(from: 0, to: themes.count, by: 3) {
            let row = Bank.hstack([], spacing: 12, alignment: .top)
            row.distribution = .fillEqually
            for theme in themes[start..<min(start + 3, themes.count)] {
                let on = store.photo == nil && theme == store.theme
                let swatch = ThemeSwatch(theme: theme, selected: on)
                swatch.addAction(UIAction { _ in HomeBackground.shared.choose(theme) }, for: .touchUpInside)
                row.addArrangedSubview(swatch)
            }
            swatches.addArrangedSubview(row)
        }
    }

    @objc private func pickPhoto() {
        var config = PHPickerConfiguration()   // No photo library permission is needed: iOS shows the picker itself.
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            DispatchQueue.main.async {
                guard let image = object as? UIImage else { self?.failed(); return }
                do { try HomeBackground.shared.setPhoto(image) } catch { self?.failed() }
            }
        }
    }

    @objc private func removePhoto() { HomeBackground.shared.removePhoto() }

    private func failed() {
        let alert = UIAlertController(title: "Couldn't use this photo", message: "Try another photo.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

/// A colour theme: a rounded gradient with its name, and a tick when chosen.
private final class ThemeSwatch: UIControl {
    private final class Tile: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
    }

    init(theme: HomeBackground.Theme, selected: Bool) {
        super.init(frame: .zero)
        let tile = Tile()
        (tile.layer as? CAGradientLayer)?.colors = theme.colors.map(\.cgColor)
        tile.isUserInteractionEnabled = false
        tile.layer.cornerRadius = 18
        tile.layer.cornerCurve = .continuous
        tile.heightAnchor.constraint(equalToConstant: 84).isActive = true
        if selected {
            let tick = UIImageView(image: UIImage(systemName: "checkmark.circle.fill",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)))
            tick.tintColor = .white
            tick.translatesAutoresizingMaskIntoConstraints = false
            tile.addSubview(tick)
            NSLayoutConstraint.activate([
                tick.topAnchor.constraint(equalTo: tile.topAnchor, constant: 8),
                tick.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -8),
            ])
        }
        let name = Bank.label(theme.name, selected ? .bold : .semibold, 13, color: selected ? Bank.ink : Bank.muted, style: .footnote)
        name.textAlignment = .center
        let stack = Bank.vstack([tile, name], spacing: 6)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = theme.name
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }
}

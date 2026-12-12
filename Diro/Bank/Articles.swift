import UIKit

/// Short reads shown under Savings accounts on Home. They explain Diro itself; they are not
/// financial advice.
struct Article {
    let id: String
    let title: String
    let minutes: Int
    /// Icon drawn on the cover art (see `DiroIcons`).
    let icon: String
    /// Cover gradient, top-left to bottom-right.
    let colors: (UIColor, UIColor)
    let paragraphs: [String]

    /// A photo for the cover, if the app has one: an image named "article-<id>" in the asset
    /// catalog. Without it the cover is drawn in code.
    var photo: UIImage? { UIImage(named: "article-\(id)") }

    static let all: [Article] = [
        Article(
            id: "pay-a-link", title: "How do you pay a payment link?", minutes: 2, icon: "qrcode.viewfinder",
            colors: (UIColor(hex: 0x75A5DE), UIColor(hex: 0x1688D6)),
            paragraphs: [
                "A Diraco Pay payment link is a request to pay a fixed amount to a shop or a person. It can reach you as a link in a message or as a QR code.",
                "On Home, tap Pay a link. Point your camera at the QR code, or paste the link or its code, and tap Pay this link.",
                "The Diro checkout opens. Check who you are paying and the amount before you go on, then pay by card or crypto. You get a receipt when it is done.",
                "Only pay links you expect. If a link asks for more than you agreed, or comes from someone you do not know, close it and ask the sender.",
            ]),
        Article(
            id: "family-savings", title: "Saving together as a family", minutes: 2, icon: "icon-family",
            colors: (UIColor(hex: 0x9BD3B0), UIColor(hex: 0x059669)),
            paragraphs: [
                "Family savings is one savings account that several people add to, for something you want together: a trip, a car, school costs.",
                "Agree on the goal first: how much you need and by when. Then agree who adds what and how often, so nobody is surprised.",
                "Everyone in the family sees the same total under Savings accounts on Home.",
                "In this version of Diro the savings accounts are samples: no money moves. Real savings accounts open once Diraco Pay offers them.",
            ]),
        Article(
            id: "card-safety", title: "Keep your card safe", minutes: 2, icon: "lock",
            colors: (UIColor(hex: 0xC1B9D5), UIColor(hex: 0x0E2A3F)),
            paragraphs: [
                "Lost your card, or not sure where it is? Tap Lock card on Home, or use Lock on the Cards tab. You can unlock it again when you find it.",
                "Never share your full card number, your PIN or a one-time code. Diraco will never ask for them by phone, by message or by email.",
                "Look at Activity now and then. If you see a payment you do not know, lock the card and contact Diraco support.",
            ]),
    ]
}

// MARK: - Cover art

/// The cover of an article: its photo if there is one, otherwise a gradient in the logo colours
/// with two soft circles and the article's icon.
final class ArticleCoverView: UIView {
    private let gradient = CAGradientLayer()
    private let circles = CAShapeLayer()
    private let photoView = UIImageView()

    init(_ article: Article, iconSize: CGFloat = 44) {
        super.init(frame: .zero)
        clipsToBounds = true
        gradient.colors = [article.colors.0.cgColor, article.colors.1.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient)
        circles.fillColor = UIColor.white.withAlphaComponent(0.12).cgColor
        layer.addSublayer(circles)

        let icon = UIImageView(image: Bank.symbol(article.icon, iconSize))
        icon.tintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)

        photoView.image = article.photo
        photoView.isHidden = article.photo == nil
        photoView.contentMode = .scaleAspectFill
        photoView.clipsToBounds = true
        photoView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(photoView)

        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            photoView.topAnchor.constraint(equalTo: topAnchor),
            photoView.bottomAnchor.constraint(equalTo: bottomAnchor),
            photoView.leadingAnchor.constraint(equalTo: leadingAnchor),
            photoView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        let w = bounds.width, h = bounds.height
        let path = UIBezierPath(ovalIn: CGRect(x: w * 0.62, y: -h * 0.35, width: h * 1.1, height: h * 1.1))
        path.append(UIBezierPath(ovalIn: CGRect(x: -h * 0.3, y: h * 0.55, width: h * 0.8, height: h * 0.8)))
        circles.frame = bounds
        circles.path = path.cgPath
        CATransaction.commit()
    }
}

// MARK: - Card on Home

/// A card in the carousel: cover on top, the title, then "Reading time: 2 min." and an arrow.
final class ArticleCardView: UIControl {
    let article: Article

    init(_ article: Article) {
        self.article = article
        super.init(frame: .zero)
        backgroundColor = .white
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Bank.line.cgColor
        clipsToBounds = true

        let cover = ArticleCoverView(article)
        let title = Bank.label(article.title, .bold, 17, color: Bank.text, style: .headline, lines: 2)
        let doc = UIImageView(image: Bank.symbol("icon-doc", 14))
        doc.tintColor = Bank.blue
        doc.setContentHuggingPriority(.required, for: .horizontal)
        let time = Bank.label("Reading time: \(article.minutes) min.", .regular, 14, color: Bank.muted)
        let chevron = UIImageView(image: Bank.symbol("icon-chevron-right", 13))
        chevron.tintColor = Bank.text
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let footer = Bank.hstack([doc, time, UIView(), chevron], spacing: 8)

        let body = Bank.vstack([title, UIView(), footer], spacing: 12)
        for v in [cover, body] as [UIView] {
            v.isUserInteractionEnabled = false
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 280),
            heightAnchor.constraint(equalToConstant: 300),
            cover.topAnchor.constraint(equalTo: topAnchor),
            cover.leadingAnchor.constraint(equalTo: leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: trailingAnchor),
            cover.heightAnchor.constraint(equalToConstant: 156),
            body.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 18),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(article.title). Reading time \(article.minutes) minutes."
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }
}

// MARK: - Reading an article

/// One article: cover, title, reading time and the text. Shown in a sheet with Close.
final class ArticleViewController: UIViewController {
    private let article: Article

    init(_ article: Article) {
        self.article = article
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The article in a navigation controller, ready to present as a sheet.
    static func inSheet(_ article: Article) -> UIViewController {
        let nav = UINavigationController(rootViewController: ArticleViewController(article))
        nav.navigationBar.tintColor = Bank.ink
        return nav
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Close", primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })

        let cover = ArticleCoverView(article, iconSize: 64)
        cover.layer.cornerRadius = 20
        cover.layer.cornerCurve = .continuous
        let title = Bank.label(article.title, .heavy, 26, color: Bank.text, style: .title1, lines: 0)
        title.accessibilityTraits = .header
        let doc = UIImageView(image: Bank.symbol("icon-doc", 14))
        doc.tintColor = Bank.blue
        doc.setContentHuggingPriority(.required, for: .horizontal)
        let time = Bank.hstack([doc, Bank.label("Reading time: \(article.minutes) min.", .regular, 14, color: Bank.muted), UIView()], spacing: 8)

        var views: [UIView] = [cover, title, time]
        for p in article.paragraphs {
            views.append(Bank.label(p, .regular, 16, color: Bank.text, lines: 0))
        }
        let content = Bank.vstack(views, spacing: 16)
        content.setCustomSpacing(22, after: cover)
        content.setCustomSpacing(24, after: time)

        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            cover.heightAnchor.constraint(equalToConstant: 200),
        ])
    }
}

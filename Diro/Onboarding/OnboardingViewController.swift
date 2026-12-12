import AVFoundation
import UIKit

/// First screen of the app: a white landing page with a looping, muted full-screen background
/// video (see `Resources/Video/README.md`), the Arabic Diraco logo, three short pages and a round
/// button that goes to the next page.
final class OnboardingViewController: UIViewController {

    struct Page {
        let lead: String
        let emphasis: String
        let body: String
    }

    static let pages = [
        Page(lead: "Quick and safe", emphasis: "link payments.",
             body: "Pay Diraco Pay links and QR codes by card or crypto, in a few taps."),
        Page(lead: "No account", emphasis: "needed to pay.",
             body: "Type your name, and an email if you want the receipt sent to you."),
        Page(lead: "A receipt", emphasis: "every time.",
             body: "Keep your receipts in one place and see them again any time."),
    ]

    /// Called when the person taps the button on the last page.
    var onFinish: (() -> Void)?

    private var index = 0
    private let background = VideoBackgroundView()
    private let logo = UIImageView(image: UIImage(named: "DiracoLogo"))
    private let headline = UILabel()
    private let body = UILabel()
    private let indicator = PageIndicatorView(count: OnboardingViewController.pages.count)
    private let nextButton = UIButton(type: .system)
    private let text = UIStackView()

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }   // the screen is white

    override func viewDidLoad() {
        super.viewDidLoad()
        BrandFonts.register()
        view.backgroundColor = Palette.page

        background.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(background)

        logo.contentMode = .scaleAspectFit
        logo.accessibilityLabel = "Arabic Diraco"
        logo.isAccessibilityElement = true

        headline.numberOfLines = 0
        headline.adjustsFontForContentSizeCategory = true
        headline.accessibilityTraits = .header

        body.numberOfLines = 0
        body.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: BrandFonts.semiBold(15))
        body.adjustsFontForContentSizeCategory = true
        body.textColor = Palette.muted

        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: "arrow.right",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        config.baseBackgroundColor = Palette.ink
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        nextButton.configuration = config
        nextButton.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)

        text.addArrangedSubview(headline)
        text.addArrangedSubview(body)
        text.axis = .vertical
        text.spacing = 16

        for v in [logo, text, indicator, nextButton] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: view.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            nextButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            nextButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -24),
            nextButton.widthAnchor.constraint(equalToConstant: 60),
            nextButton.heightAnchor.constraint(equalToConstant: 60),

            indicator.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            indicator.centerYAnchor.constraint(equalTo: nextButton.centerYAnchor),

            text.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            text.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            text.bottomAnchor.constraint(equalTo: nextButton.topAnchor, constant: -40),

            logo.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            logo.bottomAnchor.constraint(equalTo: text.topAnchor, constant: -56),
            logo.widthAnchor.constraint(equalToConstant: 180),
            logo.heightAnchor.constraint(equalTo: logo.widthAnchor, multiplier: 320.0 / 1218.0),
        ])

        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }

        show(page: 0, animated: false)
    }

    // MARK: Pages

    private func show(page: Int, animated: Bool) {
        index = page
        let p = Self.pages[page]
        let isLast = page == Self.pages.count - 1

        let update = {
            self.headline.attributedText = Self.headlineText(p)
            self.body.text = p.body
        }
        if animated {
            UIView.transition(with: text, duration: 0.25, options: .transitionCrossDissolve, animations: update)
        } else {
            update()
        }
        indicator.setCurrent(page, animated: animated)
        nextButton.accessibilityLabel = isLast ? "Get started" : "Next"
        UIAccessibility.post(notification: .layoutChanged, argument: headline)
    }

    private static func headlineText(_ p: Page) -> NSAttributedString {
        let metrics = UIFontMetrics(forTextStyle: .largeTitle)
        let s = NSMutableAttributedString(string: p.lead + "\n", attributes: [
            .font: metrics.scaledFont(for: BrandFonts.semiBold(34)),
            .foregroundColor: Palette.lead,
        ])
        s.append(NSAttributedString(string: p.emphasis, attributes: [
            .font: metrics.scaledFont(for: BrandFonts.extraBold(34)),
            .foregroundColor: Palette.ink,
        ]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.05
        s.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: s.length))
        return s
    }

    @objc private func nextTapped() {
        if index < Self.pages.count - 1 {
            show(page: index + 1, animated: true)
        } else {
            onFinish?()
        }
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        if gesture.direction == .left, index < Self.pages.count - 1 {
            show(page: index + 1, animated: true)
        } else if gesture.direction == .right, index > 0 {
            show(page: index - 1, animated: true)
        }
    }
}

// MARK: - Colours

/// White page with near-black type, as in the house style.
enum Palette {
    static let page = UIColor.white
    /// Near-black for the bold line of the headline, the button and the current page.
    static let ink = UIColor(red: 0.102, green: 0.102, blue: 0.102, alpha: 1)       // #1A1A1A
    /// Softer grey for the first line of the headline.
    static let lead = UIColor(red: 0.294, green: 0.333, blue: 0.388, alpha: 1)      // #4B5563
    /// Grey for the body text.
    static let muted = UIColor(red: 0.420, green: 0.447, blue: 0.502, alpha: 1)     // #6B7280
}

// MARK: - Background

/// A muted video that loops behind the whole screen, under a soft white veil at the bottom so
/// the text stays readable. It plays `Video/onboarding-background.mp4` from the app bundle; with
/// no such file the view is plain white. When Reduce Motion is on, the first frame stays still.
final class VideoBackgroundView: UIView {
    static let videoName = "onboarding-background"

    private let playerLayer = AVPlayerLayer()
    private let fade = CAGradientLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = Palette.page

        playerLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(playerLayer)

        // The video fills the whole screen. A light veil at the very top for the status bar, the
        // video clear in the middle, then a soft white that rises behind the logo and text but
        // never goes fully solid, so the video still shows through at the bottom.
        let white = Palette.page
        fade.colors = [
            white.withAlphaComponent(0.35).cgColor,
            white.withAlphaComponent(0).cgColor,
            white.withAlphaComponent(0).cgColor,
            white.withAlphaComponent(0.7).cgColor,
            white.withAlphaComponent(0.85).cgColor,
            white.withAlphaComponent(0.9).cgColor,
        ]
        fade.locations = [0, 0.1, 0.38, 0.55, 0.7, 1]
        layer.addSublayer(fade)

        loadVideo()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(updatePlayback),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(updatePlayback),
                           name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(pause),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        player?.pause()
    }

    private func loadVideo() {
        let bundle = Bundle.main
        guard let url = bundle.url(forResource: Self.videoName, withExtension: "mp4", subdirectory: "Video")
                ?? bundle.url(forResource: Self.videoName, withExtension: "mp4") else { return }

        // Ambient and mixed, so a silent background video never stops the person's music.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])

        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        playerLayer.player = queue
        player = queue
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        fade.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updatePlayback()
    }

    @objc private func updatePlayback() {
        guard let player = player else { return }
        if window != nil, !UIAccessibility.isReduceMotionEnabled {
            player.play()
        } else {
            player.pause()
        }
    }

    @objc private func pause() {
        player?.pause()
    }
}

// MARK: - Page indicator

/// A long pill for the current page and small dots for the others.
final class PageIndicatorView: UIView {
    private var bars: [UIView] = []
    private var widths: [NSLayoutConstraint] = []

    init(count: Int) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for _ in 0..<count {
            let bar = UIView()
            bar.layer.cornerRadius = 3
            bar.translatesAutoresizingMaskIntoConstraints = false
            let width = bar.widthAnchor.constraint(equalToConstant: 6)
            NSLayoutConstraint.activate([width, bar.heightAnchor.constraint(equalToConstant: 6)])
            stack.addArrangedSubview(bar)
            bars.append(bar)
            widths.append(width)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setCurrent(_ current: Int, animated: Bool) {
        accessibilityValue = "Page \(current + 1) of \(bars.count)"
        let apply = {
            for (i, bar) in self.bars.enumerated() {
                self.widths[i].constant = i == current ? 40 : 6
                bar.backgroundColor = i == current ? Palette.ink : Palette.ink.withAlphaComponent(0.18)
            }
            self.layoutIfNeeded()
        }
        animated ? UIView.animate(withDuration: 0.3, animations: apply) : apply()
    }
}

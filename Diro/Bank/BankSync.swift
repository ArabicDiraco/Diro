import DiroBanking
import Network
import UIKit

/// Keeps accounts, beneficiaries and transfers in step with Diraco Pay, and knows when the phone is offline.
///
/// Refreshes when the app starts, when it comes back to the front, on pull-to-refresh, every 60 seconds while open,
/// and right after money moves. A failed refresh is retried after 2, 4, 8… seconds (at most a minute). What's on
/// screen stays until new data arrives, so going offline never empties a page; it only says how old the data is.
///
/// In the sandbox (no backend connected) there is nothing to load: the state is `.sandbox`, or `.offline` when the
/// phone has no network, which still blocks sending money so the app behaves as it will for real.
@MainActor
final class BankSync {
    static let shared = BankSync()
    static let didChange = Notification.Name("BankSyncDidChange")

    private(set) var state: LoadState = .sandbox { didSet { if state != oldValue { changed() } } }
    private(set) var isOnline = true
    private(set) var lastLoaded: Date?

    private let monitor = NWPathMonitor()
    private var timer: Timer?
    private var attempt = 0
    private var retry: DispatchWorkItem?
    private var running = false

    /// Called once from the bank tabs.
    func start() {
        guard !running else { return }
        running = true
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.setOnline(online) }
        }
        monitor.start(queue: DispatchQueue(label: "diro.network"))
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        // Logging in with AUTHENTIC found (or lost) the Diraco Pay customer: load the real bank, or go back to the sandbox.
        NotificationCenter.default.addObserver(forName: BankConnection.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh(quiet: true) }
        }
        Task { await refresh() }
    }

    /// Loads everything. `quiet`: the 60-second refresh doesn't show "Updating…".
    func refresh(quiet: Bool = false) async {
        retry?.cancel()
        guard isOnline else {
            state = .offline(since: lastLoaded)
            return
        }
        guard BankingAPI.isConnected else {
            state = .sandbox
            MoneyStore.shared.runDueOrders()
            return
        }
        if state.isBusy { return }
        if !quiet { state = .loading }
        do {
            try await MoneyStore.shared.sync()
            try await PaymentEngine.shared.sync()
            lastLoaded = Date()
            attempt = 0
            state = .loaded(Date())
        } catch {
            attempt += 1
            state = .failed(ErrorText.message(for: error))
            let work = DispatchWorkItem { [weak self] in Task { @MainActor in await self?.refresh(quiet: true) } }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Backoff.delay(attempt: attempt), execute: work)
        }
    }

    /// Money can only leave while the phone is online: no queued payments that go out later by surprise.
    func requireOnline() throws {
        if !isOnline { throw ErrorText.Offline() }
    }

    private func setOnline(_ online: Bool) {
        guard online != isOnline else { return }
        isOnline = online
        if online {
            Task { await refresh() }
        } else {
            state = .offline(since: lastLoaded)
        }
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

/// One place for the words shown when something goes wrong.
enum ErrorText {
    struct Offline: LocalizedError {
        var errorDescription: String? { "You're offline. Nothing was sent. Connect to the internet and try again." }
    }

    static func message(for error: Error) -> String {
        if let e = error as? LocalizedError, let text = e.errorDescription { return text }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return "No internet connection."
            case .timedOut: return "Diraco Pay took too long to answer."
            default: return "Diraco Pay can't be reached."
            }
        }
        if let e = error as? BankingAPI.Failure {
            switch e {
            case .notConnected: return "Banking isn't connected yet."
            case .signedOut: return "Please sign in again."
            case .refused(let message): return message
            case .http(let code): return code >= 500 ? "Diraco Pay has a problem. Try again in a few minutes." : "The request was refused (\(code))."
            }
        }
        return "Something went wrong. Try again."
    }
}

/// A thin bar at the bottom of a page: "You're offline · last updated 10:42", "Couldn't update: …", "Updating…".
/// Hidden when everything is fine and in the sandbox. Tap to try again.
final class SyncStatusBar: UIControl {
    private let label = Bank.label("", .semibold, 13, color: Bank.text, style: .footnote, lines: 2)
    private let icon = UIImageView()

    init() {
        super.init(frame: .zero)
        layer.cornerRadius = 14
        icon.tintColor = Bank.text
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let row = Bank.hstack([icon, label], spacing: 8)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
        addAction(UIAction { _ in Task { @MainActor in await BankSync.shared.refresh() } }, for: .touchUpInside)
        accessibilityTraits = .button
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: BankSync.didChange, object: nil)
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func update() {
        let state = BankSync.shared.state
        switch state {
        case .offline:
            backgroundColor = Bank.amber
            label.textColor = Bank.amberText
            icon.tintColor = Bank.amberText
            icon.image = Bank.symbol("wifi.slash", 13)
        case .failed:
            backgroundColor = Bank.amber
            label.textColor = Bank.amberText
            icon.tintColor = Bank.amberText
            icon.image = Bank.symbol("exclamationmark.triangle", 13)
        default:
            backgroundColor = Bank.panel
            label.textColor = Bank.text
            icon.tintColor = Bank.text
            icon.image = Bank.symbol("arrow.clockwise", 13)
        }
        let show: Bool
        switch state {
        case .offline, .failed, .loading: show = true
        default: show = false
        }
        label.text = state.caption()
        accessibilityLabel = label.text
        isHidden = !show
    }
}

/// What a page shows when a list is empty: an icon, a line saying why, and what to do next.
final class EmptyStateView: UIView {
    init(icon: String, title: String, message: String, action: String? = nil, onAction: (() -> Void)? = nil) {
        super.init(frame: .zero)
        let image = UIImageView(image: Bank.symbol(icon, 22))
        image.tintColor = Bank.muted
        image.contentMode = .scaleAspectFit
        image.heightAnchor.constraint(equalToConstant: 28).isActive = true
        var views: [UIView] = [
            image,
            Bank.label(title, .bold, 16, color: Bank.text, style: .headline, lines: 0),
            Bank.label(message, .regular, 14, color: Bank.muted, lines: 0),
        ]
        if let action = action, let onAction = onAction {
            let button = SmallButton(action) { _ in onAction() }
            views.append(button)
        }
        let stack = Bank.vstack(views, spacing: 8, alignment: .center)
        stack.arrangedSubviews.compactMap { $0 as? UILabel }.forEach { $0.textAlignment = .center }
        let panel = PanelView(stack, padding: 24, color: Bank.panel, radius: 16)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

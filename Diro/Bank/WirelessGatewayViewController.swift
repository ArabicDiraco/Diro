import DiracoPay
import DiracoWave
import DiracoWaveRTC
import UIKit
import UniformTypeIdentifiers

// Wireless Gateway (DIRACO WAVE): this iPhone lets a computer open the bank on pay.diraco.com/gateway and move files
// straight between the two over the same Wi-Fi or the iPhone's Personal Hotspot.
//
// 1. The person turns the gateway on here. Diro checks every layer first: Local Network permission, Wi-Fi or
//    Personal Hotspot, internet, Diraco Pay, AUTHENTIC and the bank.
// 2. On the computer they scan the code shown there with the AUTHENTIC app and approve the computer.
// 3. Diraco Pay passes on one WebRTC offer and answer; both ends prove they hold the same keys (DWP/1) and show the
//    same six-digit code. The computer then sees the bank, read only, while this iPhone stays online and Diro open.
//
// When the network goes, everything stops and this screen says so; the person turns the gateway on again and every
// check runs afresh. Wrong keys and "This wasn't me" count as failed attempts: one locks Wireless for an hour, a
// second blocks it and pauses sending money until the fraud team has spoken with the person.

/// The one gateway on this iPhone, made the first time it is needed.
enum WirelessGatewayService {
    private static var made: WirelessGateway?
    /// Files received from the computer: Application Support/Wireless Inbox (not backed up).
    static let inbox = WaveInbox.standard()

    static var shared: WirelessGateway {
        if let made { return made }
        let api = GatewayAPI(baseURL: DiracoServices.pay.siteURL) { DiracoServices.paySessionStore.load()?.token }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let gateway = WirelessGateway(backend: api, transport: WaveRTCTransport(), network: SystemNetworkObserver(),
                                      localNetwork: SystemLocalNetworkAuthorizer(), inbox: inbox,
                                      deviceName: UIDevice.current.name, appVersion: version,
                                      hasSession: { DiracoServices.paySessionStore.load() != nil })
        made = gateway
        return gateway
    }

    /// iOS suspends Diro in the background, and a suspended app can't serve a computer: stop now, while Diraco Pay
    /// can still be told.
    static func appDidEnterBackground() {
        made?.appDidEnterBackground()
    }
}

final class WirelessGatewayViewController: AccountScreen, UIDocumentPickerDelegate {
    private let gateway = WirelessGatewayService.shared
    private var snapshot: WirelessGateway.Snapshot
    private var renderPending = false

    init() {
        snapshot = WirelessGatewayService.shared.snapshot()
        super.init(title: "Wireless Gateway")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        gateway.onChange = { [weak self] next in
            DispatchQueue.main.async { self?.receive(next) }
        }
        receive(gateway.snapshot())
    }

    /// State changes show at once; progress and heartbeats at most a few times a second.
    private func receive(_ next: WirelessGateway.Snapshot) {
        let changed = next.state != snapshot.state || next.problem != snapshot.problem || next.pairing != snapshot.pairing
        snapshot = next
        if changed { return rebuild() }
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.renderPending = false
            self?.rebuild()
        }
    }

    private func rebuild() {
        guard isViewLoaded else { return }
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        render()
    }

    // MARK: Screen

    override func render() {
        let s = snapshot
        add(MoneyUI.footnote("Use your bank on a computer through this iPhone, and move files straight between the two over Wi-Fi or Personal Hotspot."), 20)
        add(statusPanel(s), 12)
        add(mainButton(s), 28)

        if let pairing = s.pairing {
            add(caption("COMPUTER"), 8)
            add(pairingCard(pairing), 28)
        }
        if s.pairing?.active == true {
            add(caption("FILES"), 8)
            let send = BankButton("Send a file to the computer", icon: "square.and.arrow.up", style: .outline)
            send.addAction(UIAction { [weak self] _ in self?.pickFile() }, for: .touchUpInside)
            add(send, 8)
            add(MoneyUI.footnote("PDF, PNG, JPEG, HEIC and CSV, up to 100 MB. Files go straight to your computer, not through the internet."), 28)
        }
        if !s.transfers.isEmpty {
            add(caption("TRANSFERS"), 8)
            add(SoftGroup(s.transfers.prefix(12).map(transferRow)), 28)
        }
        let received = gateway.inboxFiles
        if !received.isEmpty {
            add(caption("RECEIVED ON THIS IPHONE"), 8)
            add(SoftGroup(received.prefix(20).map(receivedRow)), 8)
            add(MoneyUI.footnote("Kept only in Diro on this iPhone, not in backups. Delete them when you no longer need them."), 28)
        }
        if s.pairing == nil {
            add(caption("HOW IT WORKS"), 8)
            add(SoftGroup([
                stepRow(1, "Turn on the gateway here and keep Diro open."),
                stepRow(2, "On your computer, open pay.diraco.com/gateway. Scan the code it shows with the AUTHENTIC app and approve."),
                stepRow(3, "Check that both screens show the same code. Your computer then opens your bank through this iPhone."),
            ]), 28)
        }
        add(caption("CHECKS"), 8)
        add(SoftGroup(checkRows(s)), 28)
        if s.diagnostics.startedAt != nil {
            add(caption("DIAGNOSTICS"), 8)
            add(diagnosticsPanel(s), 28)
        }
        add(MoneyUI.footnote("Your computer can only view your bank. Money moves and settings change only in this app."), 8)
        add(MoneyUI.footnote("iOS pauses apps in the background, so the gateway stops when you leave Diro. Keep Diro open while you use it."), 0)
    }

    private func statusPanel(_ s: WirelessGateway.Snapshot) -> UIView {
        let text = Self.status(s)
        var rows: [UIView] = [Bank.label(text.title, .bold, 17, color: text.tone.ink, style: .headline, lines: 0)]
        if !text.detail.isEmpty {
            rows.append(Bank.label(text.detail, .regular, 14, color: text.tone.ink, style: .subheadline, lines: 0))
        }
        if case .blocked(let sec)? = s.problem, let ref = sec.caseRef {
            rows.append(Bank.label("Case \(ref)", .semibold, 13, color: text.tone.ink, style: .footnote))
        }
        switch s.problem {
        case .localNetworkDenied?:
            rows.append(SmallButton("Open Settings") { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            })
        case .signInRequired?:
            rows.append(SmallButton("Sign in again") { _ in
                NotificationCenter.default.post(name: DiracoServices.signInAgain, object: nil)
            })
        case .blocked?:
            rows.append(SmallButton("Contact support") { [weak self] _ in
                self?.navigationController?.pushViewController(SupportViewController(), animated: true)
            })
        default:
            break
        }
        let stack = Bank.vstack(rows, spacing: 6, alignment: .leading)
        return PanelView(stack, padding: 16, color: text.tone.background, radius: 16)
    }

    private func mainButton(_ s: WirelessGateway.Snapshot) -> UIView {
        let on = s.state.isRunning || s.state.isBusy
        let blocked: Bool
        if case .blocked? = s.problem { blocked = true } else { blocked = false }
        let button = BankButton(on ? "Turn off" : "Turn on", icon: on ? "xmark" : "wifi", style: on ? .outline : .filled, size: 16)
        button.isEnabled = s.state != .shuttingDown && !blocked
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if on { self.gateway.turnOff() } else { AppLock.confirm("Turn on the Wireless Gateway") { self.gateway.turnOn() } }
        }, for: .touchUpInside)
        return button
    }

    private func pairingCard(_ p: WirelessGateway.Pairing) -> UIView {
        var rows: [UIView] = [
            AccountRow(icon: "desktopcomputer", title: p.browserName, detail: p.active ? "Connected · \(p.browserIP)" : "Approved in AUTHENTIC · \(p.browserIP)",
                       chevron: false),
        ]
        if let code = p.code {
            let digits = code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
            let big = Bank.label(digits, .heavy, 34, color: Bank.ink, style: .largeTitle)
            big.accessibilityLabel = code.map(String.init).joined(separator: " ")
            rows.append(PanelView(Bank.vstack([
                Bank.label("Code", .semibold, 12, color: Bank.muted, style: .caption1),
                big,
                Bank.label("Your computer must show the same code.", .regular, 13, color: Bank.muted, style: .footnote, lines: 0),
            ], spacing: 4, alignment: .leading), padding: 12, color: .white, radius: 12))
        }
        let notMe = BankButton("This wasn't me", icon: "xmark", style: .outline)
        notMe.addAction(UIAction { [weak self] _ in self?.askNotMe() }, for: .touchUpInside)
        rows.append(notMe)
        return PanelView(Bank.vstack(rows, spacing: 10), padding: 8, color: Bank.panel, radius: 16)
    }

    private func transferRow(_ t: WaveTransferInfo) -> UIView {
        let outgoing = t.direction == .outgoing
        let size = Self.bytes(t.size)
        let detail: String
        switch t.state {
        case .hashing: detail = "Preparing · \(size)"
        case .queued, .offered: detail = "Waiting for the computer · \(size)"
        case .sending: detail = "Sending · \(Int(t.progress * 100))%"
        case .receiving: detail = "Receiving · \(Int(t.progress * 100))%"
        case .verifying: detail = "Checking · \(size)"
        case .interrupted: detail = "Interrupted · resumes when the computer reconnects"
        case .done: detail = outgoing ? "Sent · checked · \(size)" : "Received · checked · \(size)"
        case .rejected: detail = "Refused by the computer"
        case .cancelled: detail = "Cancelled"
        case .failed: detail = "Failed · \(Self.reason(t.reason))"
        }
        var trailing: UIView?
        if t.state.isActive && t.state != .interrupted {
            trailing = SmallButton("Cancel") { [weak self] _ in self?.gateway.cancelTransfer(t.tid) }
        }
        return AccountRow(icon: outgoing ? "arrow.up.right" : "arrow.down.left", title: t.name, detail: detail,
                          trailing: trailing, chevron: false)
    }

    private func receivedRow(_ file: WaveInbox.File) -> UIView {
        let when = DateFormatter.localizedString(from: file.date, dateStyle: .medium, timeStyle: .short)
        let options = SmallButton("Options") { _ in }
        options.menu = UIMenu(children: [
            UIAction(title: "Share", image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak options] _ in
                guard let self, let options else { return }
                self.share([file.url], from: options)
            },
            UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                try? WirelessGatewayService.inbox.delete(file)
                self?.rebuild()
            },
        ])
        options.showsMenuAsPrimaryAction = true
        return AccountRow(icon: "doc", title: file.name, detail: "\(Self.bytes(file.size)) · \(when)", trailing: options, chevron: false)
    }

    private func stepRow(_ n: Int, _ text: String) -> UIView {
        let number = Bank.label("\(n)", .bold, 15, color: Bank.blue)
        number.textAlignment = .center
        number.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let row = Bank.hstack([number, Bank.label(text, .regular, 14, color: Bank.text, style: .subheadline, lines: 0)],
                              spacing: 8, alignment: .top)
        return PanelView(row, padding: 10, color: .clear, radius: 0)
    }

    private func checkRows(_ s: WirelessGateway.Snapshot) -> [UIView] {
        let c = s.connectivity
        let checked = c.checkedAt != nil
        let local: String
        switch c.permission {
        case .denied: local = "Not allowed in Settings"
        case .unknown: local = checked ? "Permission not confirmed" : "Not checked yet"
        case .granted:
            if let i = c.interfaces.first {
                local = i.kind == .hotspot ? "Personal Hotspot · \(i.address)" : "Wi-Fi · \(i.address)"
            } else {
                local = "No Wi-Fi or Personal Hotspot"
            }
        }
        let latency = c.latencyMs.map { "Answered in \($0) ms" } ?? "Reachable"
        return [
            checkRow("wifi", "Local network", local, ok: c.localNetwork, checked: checked || c.permission != .unknown),
            checkRow("globe", "Internet", c.internet ? "Working" : "No connection", ok: c.internet, checked: checked),
            checkRow("server.rack", "Diraco Pay", c.backend ? latency : "Not reachable", ok: c.backend, checked: checked),
            checkRow("lock", "AUTHENTIC", c.authentication ? "Signed in" : (c.signInRequired ? "Sign in again" : "Not reachable"),
                     ok: c.authentication, checked: checked),
            checkRow("building.columns", "Bank", c.banking ? "Reachable" : "Not reachable", ok: c.banking, checked: checked),
        ]
    }

    private func checkRow(_ icon: String, _ title: String, _ detail: String, ok: Bool, checked: Bool) -> UIView {
        let mark: UILabel
        if !checked {
            mark = Bank.label("Not checked", .semibold, 12, color: Bank.muted, style: .caption1)
        } else {
            mark = Bank.label(ok ? "OK" : "Not OK", .semibold, 12, color: ok ? Bank.green : Bank.red, style: .caption1)
        }
        return AccountRow(icon: icon, title: title, detail: checked ? detail : "Not checked yet", trailing: mark, chevron: false)
    }

    private func diagnosticsPanel(_ s: WirelessGateway.Snapshot) -> UIView {
        let d = s.diagnostics
        var lines: [(String, String)] = [("Status", s.state.rawValue)]
        if let started = d.startedAt {
            lines.append(("Running since", DateFormatter.localizedString(from: started, dateStyle: .none, timeStyle: .medium)))
        }
        if let ms = d.backendLatencyMs { lines.append(("Diraco Pay response", "\(ms) ms")) }
        if let ms = d.rttMs { lines.append(("Round trip to the computer", "\(ms) ms")) }
        lines.append(("Reconnections", "\(d.reconnects)"))
        lines.append(("Network changes", "\(d.networkChanges)"))
        lines.append(("Missed heartbeats", "\(d.heartbeatFailures)"))
        lines.append(("Files moved", "\(d.transfersDone)"))
        lines.append(("Failed transfers", "\(d.transfersFailed)"))
        lines.append(("Sent", Self.bytes(d.bytesSent)))
        lines.append(("Received", Self.bytes(d.bytesReceived)))
        if let speed = d.lastThroughput { lines.append(("Last speed", "\(Self.bytes(speed))/s")) }
        if let memory = d.memoryBytes { lines.append(("Memory in use", Self.bytes(Int64(memory)))) }
        let rows = lines.map { name, value -> UIView in
            let v = Bank.label(value, .semibold, 13, color: Bank.text, style: .footnote)
            v.textAlignment = Bank.trailing
            return Bank.hstack([Bank.label(name, .regular, 13, color: Bank.muted, style: .footnote), UIView(), v], spacing: 8)
        }
        return PanelView(Bank.vstack(rows, spacing: 6), padding: 14, color: Bank.panel, radius: 16)
    }

    // MARK: Actions

    private func askNotMe() {
        let a = UIAlertController(title: "Report this computer?",
                                  message: "The connection ends and counts as a failed attempt. Wireless is then locked for an hour.",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "Report", style: .destructive) { [weak self] _ in self?.gateway.reportNotMe() })
        present(a, animated: true)
    }

    private func pickFile() {
        let types = WaveFilePolicy.typeIdentifiers.compactMap { UTType($0) }
        // A copy: Diro never reads the person's other files, and the copy is deleted once it has been sent.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        for url in urls {
            gateway.sendFile(at: url, deleteWhenDone: true) { [weak self] result in
                guard case .failure(let error) = result else { return }
                DispatchQueue.main.async { self?.notice("Not sent", Self.sendError(error, name: url.lastPathComponent)) }
            }
        }
    }

    // MARK: Text

    struct Tone {
        let background: UIColor
        let ink: UIColor
        static let calm = Tone(background: Bank.panel, ink: Bank.text)
        static let info = Tone(background: Bank.blueSoft, ink: Bank.ink)
        static let good = Tone(background: Bank.greenSoft, ink: Bank.green)
        static let warning = Tone(background: Bank.amber, ink: Bank.amberText)
    }

    static func status(_ s: WirelessGateway.Snapshot) -> (title: String, detail: String, tone: Tone) {
        if let problem = s.problem, !s.state.isRunning, !s.state.isBusy {
            return problemText(problem)
        }
        switch s.state {
        case .stopped:
            return ("Off", "Turn it on, then open pay.diraco.com/gateway on your computer.", .calm)
        case .initializing, .checkingConnectivity:
            return ("Checking your network…", "Local Network permission, Wi-Fi or Personal Hotspot.", .calm)
        case .authenticating:
            return ("Checking Diraco Pay, AUTHENTIC and the bank…", "", .calm)
        case .starting:
            return ("Starting…", "", .calm)
        case .waitingForPairing:
            let ended = s.lastEnded.map { _ in "The last computer was disconnected. " } ?? ""
            return ("Waiting for your computer", ended + "On your computer, open pay.diraco.com/gateway and scan the code there with the AUTHENTIC app.", .info)
        case .pairing:
            if s.pairing?.code != nil {
                return ("Check the code", "Your computer must show the same code. If it doesn't, tap This wasn't me.", .info)
            }
            return ("Connecting to \(s.pairing?.browserName ?? "your computer")…", "Approved in AUTHENTIC. Setting up the encrypted connection.", .info)
        case .connected:
            return ("Connected to \(s.pairing?.browserName ?? "your computer")",
                    "Your computer can open your bank and exchange files while this iPhone stays online and Diro stays open.", .good)
        case .transferActive:
            return ("Moving files", "Keep Diro open until the transfer is done.", .good)
        case .shuttingDown:
            return ("Turning off…", "", .calm)
        case .suspended, .disconnected, .error:
            return ("Stopped", "Turn the gateway on again.", .warning)
        }
    }

    static func problemText(_ problem: WirelessGateway.Problem) -> (title: String, detail: String, tone: Tone) {
        switch problem {
        case .localNetworkDenied:
            return ("Allow Local Network", "Diro needs Local Network access to reach your computer: Settings › Diro › Local Network.", .warning)
        case .noLocalNetwork:
            return ("No Wi-Fi or Personal Hotspot", "Join the same Wi-Fi as your computer, or turn on Personal Hotspot and connect the computer to it.", .warning)
        case .offline, .dns, .networkLost:
            return ("Your network isn't working", "The gateway stopped for your safety. Check your internet connection, then turn it on again.", .warning)
        case .serverUnreachable:
            return ("Diraco Pay can't be reached", "The gateway stopped for your safety. Try again in a moment.", .warning)
        case .signInRequired:
            return ("Sign in again", "Your Diraco Pay session has ended. Log in with AUTHENTIC again to use the gateway.", .warning)
        case .bankUnavailable:
            return ("The bank can't be reached", "Banking through the gateway stops until the bank answers again. Try again in a moment.", .warning)
        case .authenticUnavailable:
            return ("AUTHENTIC can't be reached", "Pairing a computer needs AUTHENTIC. Try again in a moment.", .warning)
        case .locked(let sec):
            let until = sec.until.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short) }
            return ("Wireless is locked", until.map { "A pairing attempt failed. For your safety you can try again after \($0)." }
                    ?? "A pairing attempt failed. For your safety you can try again in an hour.", .warning)
        case .blocked(let sec):
            let earliest = sec.notBefore.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? "—"
            let latest = sec.endsAt.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? "—"
            return ("Wireless is blocked",
                    "After a second failed attempt, Wireless and sending money are blocked. Our fraud team will call or email you. They lift the block after speaking with you, not before \(earliest), and it ends on \(latest) at the latest.",
                    .warning)
        case .stoppedByServer:
            return ("Stopped by Diraco Pay", "Another iPhone may have taken over, or the connection was gone too long. Turn it on again.", .warning)
        case .suspended:
            return ("Paused", "Diro left the screen, so the gateway stopped. Turn it on again to continue.", .warning)
        case .failed:
            return ("Something went wrong", "Turn the gateway on again.", .warning)
        }
    }

    static func sendError(_ error: WirelessGateway.SendError, name: String) -> String {
        switch error {
        case .notConnected: return "Connect a computer first."
        case .unreadable, .refused(.readError): return "Diro couldn't read \(name)."
        case .refused(.type): return "Only PDF, PNG, JPEG, HEIC and CSV files can be sent."
        case .refused(.empty): return "\(name) is empty."
        case .refused(.tooLarge): return "Files can be up to 100 MB."
        }
    }

    static func reason(_ code: String?) -> String {
        switch code {
        case "integrity": return "the file changed on the way"
        case "type": return "not an allowed file type"
        case "quota": return "no room left on this iPhone"
        case "duplicate": return "already received"
        case "interrupted": return "the connection ended"
        case "io": return "couldn't be saved"
        default: return "try again"
        }
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

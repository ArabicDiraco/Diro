import UIKit

/// Your saved contacts, with a search field and a + to add one.
/// In `.browse` mode tapping a contact opens Send money; in `.pick` mode it hands the contact back
/// (used by the Send money sheet to change who gets paid).
final class ContactsViewController: UITableViewController, UISearchResultsUpdating {
    enum Mode {
        case browse
        case pick((WalletStore.Contact) -> Void)
    }

    private let store = WalletStore.shared
    private let mode: Mode
    private let search = UISearchController(searchResultsController: nil)
    private var shown: [WalletStore.Contact] = []
    /// Show the "New contact" form as soon as the screen appears (the "Add" bubble on Payments).
    var opensAddForm = false

    init(mode: Mode = .browse) {
        self.mode = mode
        super.init(style: .plain)
        title = "Contacts"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Bank.page
        tableView.backgroundColor = Bank.page
        tableView.separatorColor = Bank.line
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 72, bottom: 0, right: 20)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "c")
        tableView.keyboardDismissMode = .onDrag

        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Name or IBAN"
        search.searchBar.searchTextField.font = Bank.font(.regular, 15)
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        let add = UIBarButtonItem(image: Bank.symbol("plus", 17), style: .plain, target: self, action: #selector(addContact))
        add.accessibilityLabel = "Add contact"
        navigationItem.rightBarButtonItem = add
        if case .pick = mode {
            let close = UIBarButtonItem(image: Bank.symbol("xmark", 15, .bold), style: .plain, target: self, action: #selector(closeTapped))
            close.accessibilityLabel = "Close"
            navigationItem.leftBarButtonItem = close
        }

        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: WalletStore.didChange, object: nil)
        reload()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if opensAddForm {
            opensAddForm = false
            addContact()
        }
    }

    @objc private func reload() {
        let query = (search.searchBar.text ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        shown = query.isEmpty ? store.contacts : store.contacts.filter {
            $0.name.lowercased().contains(query) || $0.detail.lowercased().contains(query)
        }
        tableView.reloadData()
    }

    func updateSearchResults(for searchController: UISearchController) { reload() }

    // MARK: Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { shown.count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        shown.isEmpty ? "No contacts found" : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "c", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        cell.backgroundColor = Bank.page
        let row = ContactRow(shown[indexPath.row])
        row.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -20),
        ])
        cell.accessibilityLabel = row.accessibilityLabel
        cell.accessibilityTraits = .button
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let contact = shown[indexPath.row]
        switch mode {
        case .browse: present(SendMoneyViewController.inSheet(to: contact), animated: true)
        case .pick(let done): done(contact)
        }
    }

    // MARK: Add a contact

    @objc private func addContact() {
        let alert = UIAlertController(title: "New contact",
                                      message: "Name and IBAN. Only the last four digits are shown after you save. Sandbox: no account is checked.",
                                      preferredStyle: .alert)
        alert.addTextField { f in
            f.placeholder = "Full name"
            f.autocapitalizationType = .words
            f.textContentType = .name
        }
        alert.addTextField { f in
            f.placeholder = "IBAN, e.g. AE07 0331 2345 6789 0123 456"
            f.autocapitalizationType = .allCharacters
            f.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            let name = (alert?.textFields?[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let iban = alert?.textFields?[1].text ?? ""
            guard ContactsViewController.isValid(name: name, iban: iban) else {
                self?.notice("Check the details", "Enter a name and an IBAN: two letters, then 13 to 32 letters or digits.")
                return
            }
            self?.store.addContact(name: name, iban: iban)
        })
        present(alert, animated: true)
    }

    /// A rough IBAN shape check (country letters, check digits, 15–34 characters). The bank checks the rest.
    static func isValid(name: String, iban: String) -> Bool {
        let clean = iban.uppercased().filter { $0.isLetter || $0.isNumber }
        return !name.isEmpty
            && clean.range(of: #"^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$"#, options: .regularExpression) != nil
    }

    private func notice(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    @objc private func closeTapped() { dismiss(animated: true) }
}

/// Round initials on a soft blue disc ("OM").
final class InitialsView: UIView {
    init(_ initials: String, size: CGFloat) {
        super.init(frame: .zero)
        backgroundColor = Bank.blueSoft
        layer.cornerRadius = size / 2
        let label = Bank.label(initials, .bold, size * 0.36, color: Bank.ink)
        label.adjustsFontForContentSizeCategory = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Avatar, name and masked IBAN, and a chevron.
final class ContactRow: UIView {
    init(_ contact: WalletStore.Contact) {
        super.init(frame: .zero)
        let name = Bank.label(contact.name, .bold, 15, color: Bank.text)
        let detail = Bank.label(contact.detail, .regular, 12, color: Bank.muted, style: .caption1)
        let chevron = UIImageView(image: Bank.symbol("icon-chevron-right", 13))
        chevron.tintColor = Bank.muted
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = Bank.hstack([InitialsView(contact.initials, size: 40), Bank.vstack([name, detail], spacing: 2), UIView(), chevron], spacing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isUserInteractionEnabled = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(contact.name), \(contact.detail)"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

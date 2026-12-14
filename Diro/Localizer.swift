import UIKit
import ObjectiveC

/// Diro in English, Arabic, French, Dutch and Spanish.
///
/// The text in the code is English. The translations are in `<language>.lproj/Localizable.strings`,
/// with the English text as the key. Rather than wrap each of the ~1,100 texts in the code, Diro
/// translates text at the moment it is shown: labels (and so buttons, alerts, menus and tab names),
/// screen titles, placeholders and VoiceOver labels. Text with a value in it ("2 waiting") matches a
/// key with `%@` in its place ("%@ waiting"); the values are translated too when they are known text.
///
/// iOS picks the language: iPhone Settings → Diro → Language, or the phone's own language.
/// In English nothing is swapped. Arabic is laid out right to left by UIKit itself.
enum Localizer {
    private struct Template {
        let regex: NSRegularExpression
        let prefix: String
        let suffix: String
        let value: String
    }

    private static var table: [String: String] = [:]
    private static var templates: [Template] = []
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()
    private static var started = false

    /// The language Diro is shown in, such as "ar" or "fr".
    static var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// Loads the translations for the current language and starts translating what is shown. Call once, before any screen.
    static func start() {
        guard !started else { return }
        started = true
        guard language != "en",
              let path = Bundle.main.path(forResource: "Localizable", ofType: "strings"),
              let dict = NSDictionary(contentsOfFile: path) as? [String: String], !dict.isEmpty else { return }
        table = dict
        templates = dict.compactMap { key, value in template(key, value) }
            .sorted { ($0.prefix.count + $0.suffix.count) > ($1.prefix.count + $1.suffix.count) }
        swizzle()
    }

    /// `text` in the current language, or `text` itself when there is no translation.
    static func translate(_ text: String) -> String {
        guard !table.isEmpty, !text.isEmpty else { return text }
        lock.lock(); defer { lock.unlock() }
        return lookup(text, depth: 0)
    }

    static func translate(_ text: NSAttributedString) -> NSAttributedString {
        guard !table.isEmpty, text.length > 0 else { return text }
        let whole = text.string
        let translated = translate(whole)
        if translated != whole {
            return NSAttributedString(string: translated, attributes: text.attributes(at: 0, effectiveRange: nil))
        }
        // Text in several styles ("Quick and safe" / "link payments."): each part on its own.
        let result = NSMutableAttributedString(attributedString: text)
        var changed = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .reverse) { _, range, _ in
            let part = (whole as NSString).substring(with: range)
            let t = translate(part)
            if t != part { result.replaceCharacters(in: range, with: t); changed = true }
        }
        return changed ? result : text
    }

    // MARK: Lookup

    private static func lookup(_ text: String, depth: Int) -> String {
        if let hit = table[text] { return hit }
        if let hit = cache[text] { return hit }
        var result = text
        if depth < 2, text.rangeOfCharacter(from: .letters) != nil {
            let range = NSRange(text.startIndex..., in: text)
            for t in templates where text.hasPrefix(t.prefix) && text.hasSuffix(t.suffix) && text.count > t.prefix.count + t.suffix.count {
                guard let m = t.regex.firstMatch(in: text, range: range) else { continue }
                let args = (1..<m.numberOfRanges).map { i -> String in
                    guard let r = Range(m.range(at: i), in: text) else { return "" }
                    return lookup(String(text[r]), depth: depth + 1)
                }
                result = fill(t.value, args)
                break
            }
        }
        if cache.count > 4000 { cache.removeAll() }
        cache[text] = result
        return result
    }

    /// "%@ of %@" → a regular expression, with the literal parts as prefix and suffix for a quick check first.
    private static func template(_ key: String, _ value: String) -> Template? {
        guard key.contains("%@") else { return nil }
        let pieces = key.components(separatedBy: "%@").map { $0.replacingOccurrences(of: "%%", with: "%") }
        let literal = pieces.joined()
        guard literal.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 3 else { return nil }
        let pattern = "^" + pieces.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "(.+?)") + "$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        return Template(regex: regex, prefix: pieces.first ?? "", suffix: pieces.last ?? "", value: value)
    }

    /// Puts the values into a translation: `%@` in order, `%2$@` by number, `%%` as %.
    private static func fill(_ format: String, _ args: [String]) -> String {
        var out = "", next = 0
        var i = format.startIndex
        while i < format.endIndex {
            let c = format[i]
            guard c == "%" else { out.append(c); i = format.index(after: i); continue }
            let rest = format[format.index(after: i)...]
            if rest.hasPrefix("%") { out.append("%"); i = format.index(i, offsetBy: 2); continue }
            if rest.hasPrefix("@") {
                out += next < args.count ? args[next] : ""
                next += 1
                i = format.index(i, offsetBy: 2); continue
            }
            if let d = rest.first, let n = d.wholeNumberValue, rest.dropFirst().hasPrefix("$@") {
                out += n >= 1 && n <= args.count ? args[n - 1] : ""
                i = format.index(i, offsetBy: 4); continue
            }
            out.append(c); i = format.index(after: i)
        }
        return out
    }

    // MARK: Where text is shown

    private static func swizzle() {
        swap(UILabel.self, #selector(setter: UILabel.text), #selector(UILabel.diro_setText(_:)))
        swap(UILabel.self, #selector(setter: UILabel.attributedText), #selector(UILabel.diro_setAttributedText(_:)))
        // Buttons too, so they are measured with the translated title, not the English one.
        swap(UIButton.self, #selector(UIButton.setTitle(_:for:)), #selector(UIButton.diro_setTitle(_:for:)))
        swap(UIButton.self, #selector(UIButton.setAttributedTitle(_:for:)), #selector(UIButton.diro_setAttributedTitle(_:for:)))
        swap(UIViewController.self, #selector(setter: UIViewController.title), #selector(UIViewController.diro_setTitle(_:)))
        swap(UINavigationItem.self, #selector(setter: UINavigationItem.title), #selector(UINavigationItem.diro_setTitle(_:)))
        swap(UIBarItem.self, #selector(setter: UIBarItem.title), #selector(UIBarItem.diro_setTitle(_:)))
        swap(UITextField.self, #selector(setter: UITextField.placeholder), #selector(UITextField.diro_setPlaceholder(_:)))
        swap(UIView.self, NSSelectorFromString("setAccessibilityLabel:"), #selector(UIView.diro_setAccessibilityLabel(_:)))
        swap(UIView.self, NSSelectorFromString("setAccessibilityHint:"), #selector(UIView.diro_setAccessibilityHint(_:)))
    }

    private static func swap(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let o = class_getInstanceMethod(cls, original), let r = class_getInstanceMethod(cls, replacement) else { return }
        // Add the method to this class first, so an inherited one (accessibilityLabel on NSObject) is not changed for every class.
        if class_addMethod(cls, original, method_getImplementation(r), method_getTypeEncoding(r)) {
            class_replaceMethod(cls, replacement, method_getImplementation(o), method_getTypeEncoding(o))
        } else {
            method_exchangeImplementations(o, r)
        }
    }
}

/// `text` in the current language. For text that is not shown by a label, such as share sheets.
func L(_ text: String) -> String { Localizer.translate(text) }

// After the swap, each `diro_` method runs the original setter.
extension UILabel {
    @objc func diro_setText(_ text: String?) { diro_setText(text.map(Localizer.translate)) }
    @objc func diro_setAttributedText(_ text: NSAttributedString?) { diro_setAttributedText(text.map(Localizer.translate)) }
}

extension UIButton {
    @objc func diro_setTitle(_ title: String?, for state: UIControl.State) {
        diro_setTitle(title.map(Localizer.translate), for: state)
    }
    @objc func diro_setAttributedTitle(_ title: NSAttributedString?, for state: UIControl.State) {
        diro_setAttributedTitle(title.map(Localizer.translate), for: state)
    }
}

extension UIViewController {
    @objc func diro_setTitle(_ title: String?) { diro_setTitle(title.map(Localizer.translate)) }
}

extension UINavigationItem {
    @objc func diro_setTitle(_ title: String?) { diro_setTitle(title.map(Localizer.translate)) }
}

extension UIBarItem {
    @objc func diro_setTitle(_ title: String?) { diro_setTitle(title.map(Localizer.translate)) }
}

extension UITextField {
    @objc func diro_setPlaceholder(_ text: String?) { diro_setPlaceholder(text.map(Localizer.translate)) }
}

extension UIView {
    @objc func diro_setAccessibilityLabel(_ text: String?) { diro_setAccessibilityLabel(text.map(Localizer.translate)) }
    @objc func diro_setAccessibilityHint(_ text: String?) { diro_setAccessibilityHint(text.map(Localizer.translate)) }
}

#if os(macOS)
import AppKit

@MainActor
enum AboutPanelPresenter {
    private static let projectURLString = "https://github.com/Leon-Black/SO"

    static func show() {
        NSApp.activate()
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle
        ]
        let credits = NSMutableAttributedString(
            string: String(localized: "项目地址："),
            attributes: baseAttributes
        )
        var linkAttributes = baseAttributes
        if let projectURL = URL(string: projectURLString) {
            linkAttributes[.link] = projectURL
        }
        credits.append(NSAttributedString(string: projectURLString, attributes: linkAttributes))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
#endif

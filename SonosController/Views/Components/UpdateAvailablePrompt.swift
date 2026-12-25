#if os(macOS)
import AppKit
import SwiftUI
import WebKit

struct UpdateAvailablePresentation: Equatable, Sendable {
    let latestVersion: String
    let currentVersion: String
    let releaseNotesHTML: String?
    let releaseNotesURL: URL?
    let isDownloaded: Bool
    let allowsSkip: Bool

    var hasReleaseNotes: Bool {
        normalizedReleaseNotesHTML != nil || releaseNotesURL != nil
    }

    var normalizedReleaseNotesHTML: String? {
        guard let releaseNotesHTML else { return nil }
        let trimmed = releaseNotesHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum UpdateAvailableDecision: Equatable, Sendable {
    case install
    case skip
    case dismiss
}

private struct ReleaseNotesWebView: NSViewRepresentable {
    let html: String?
    let url: URL?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.suppressesIncrementalRendering = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        loadContent(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        loadContent(into: webView, coordinator: context.coordinator)
    }

    private func loadContent(into webView: WKWebView, coordinator: Coordinator) {
        if let html {
            guard coordinator.loadedHTML != html else { return }
            coordinator.loadedHTML = html
            coordinator.loadedURL = nil
            webView.loadHTMLString(Self.wrappedHTML(html), baseURL: nil)
        } else if let url {
            guard coordinator.loadedURL != url else { return }
            coordinator.loadedURL = url
            coordinator.loadedHTML = nil
            webView.load(URLRequest(url: url))
        }
    }

    private static func wrappedHTML(_ body: String) -> String {
        """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="light dark">
        <style>
            :root {
                color-scheme: light dark;
            }
            html, body {
                margin: 0;
                padding: 0;
                background: transparent;
                font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
                font-size: 13px;
                line-height: 1.5;
                color: -apple-system-label;
                -webkit-font-smoothing: antialiased;
            }
            body {
                padding: 10px 12px;
                word-wrap: break-word;
            }
            h1, h2, h3, h4 {
                margin: 0 0 8px 0;
                font-weight: 600;
            }
            h1 { font-size: 15px; }
            h2 { font-size: 14px; }
            h3, h4 { font-size: 13px; }
            p {
                margin: 0 0 8px 0;
            }
            ul, ol {
                margin: 0 0 8px 0;
                padding-left: 18px;
            }
            li {
                margin: 3px 0;
            }
            a {
                color: -apple-system-control-accent;
            }
            code {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-size: 12px;
            }
        </style>
        </head>
        <body>\(body)</body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedHTML: String?
        var loadedURL: URL?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let targetURL = navigationAction.request.url,
               let scheme = targetURL.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                NSWorkspace.shared.open(targetURL)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

private struct UpdateAvailablePromptView: View {
    let presentation: UpdateAvailablePresentation
    let onDecision: (UpdateAvailableDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                appIcon
                    .frame(width: 64, height: 64)

                VStack(alignment: .leading, spacing: 8) {
                    Text("有新版本可用")
                        .font(.headline)

                    Text(messageText)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if presentation.hasReleaseNotes {
                VStack(alignment: .leading, spacing: 6) {
                    Text("更新内容")
                        .font(.subheadline.weight(.medium))

                    ReleaseNotesWebView(
                        html: presentation.normalizedReleaseNotesHTML,
                        url: presentation.normalizedReleaseNotesHTML == nil ? presentation.releaseNotesURL : nil
                    )
                    .frame(height: 190)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.65))
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                    )
                }
            }

            HStack(spacing: 10) {
                if presentation.allowsSkip {
                    Button("跳过此版本") {
                        onDecision(.skip)
                    }
                }

                Spacer()

                Button("稍后") {
                    onDecision(.dismiss)
                }

                Button(installButtonTitle) {
                    onDecision(.install)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 2)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(width: 480)
    }

    private var messageText: String {
        if presentation.isDownloaded {
            return String(localized: "SO! \(presentation.latestVersion) 已准备好安装，当前版本为 \(presentation.currentVersion)。")
        }
        return String(localized: "SO! \(presentation.latestVersion) 已发布，当前版本为 \(presentation.currentVersion)。")
    }

    private var installButtonTitle: String {
        if presentation.isDownloaded {
            return String(localized: "安装并重启")
        }
        return String(localized: "安装更新")
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon = NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.tint)
        }
    }
}

@MainActor
final class UpdateAvailableWindowController: NSWindowController, NSWindowDelegate {
    private var completion: ((UpdateAvailableDecision) -> Void)?
    private var resolved = false

    init(
        presentation: UpdateAvailablePresentation,
        completion: @escaping (UpdateAvailableDecision) -> Void
    ) {
        self.completion = completion
        let window = Self.makeWindow()
        super.init(window: window)
        window.delegate = self
        let hosting = NSHostingController(rootView: UpdateAvailablePromptView(presentation: presentation) { [weak self] decision in
            self?.finish(with: decision, closeWindow: true)
        })
        window.contentViewController = hosting
        window.setContentSize(hosting.view.fittingSize)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func dismissWithoutCallback() {
        resolved = true
        completion = nil
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        finish(with: .dismiss, closeWindow: false)
    }

    override func cancelOperation(_ sender: Any?) {
        finish(with: .dismiss, closeWindow: true)
    }

    private func finish(with decision: UpdateAvailableDecision, closeWindow: Bool) {
        guard !resolved else { return }
        resolved = true
        let completion = self.completion
        self.completion = nil
        if closeWindow {
            window?.close()
        }
        completion?(decision)
    }

    private static func makeWindow() -> NSWindow {
        let window = EscapeClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "软件更新")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.standardWindowButton(.closeButton)?.isEnabled = true
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        return window
    }
}
#endif

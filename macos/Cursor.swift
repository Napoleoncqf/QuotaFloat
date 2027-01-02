import AppKit
import WebKit

@MainActor
final class CursorSession: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static let shared = CursorSession()
    private var window: NSWindow?
    private var web: WKWebView?
    private var watch: NSKeyValueObservation?
    private var completion: CheckedContinuation<[Limit], Error>?
    private var deadline: Timer?
    private var pending: DispatchWorkItem?
    private var interactive = false
    private var loading = false
    private var misses = 0

    func query(interactive: Bool) async throws -> [Limit] {
        guard interactive || UserDefaults.standard.bool(forKey: "cursor.connected") else { throw Issue.connect }
        guard completion == nil else { throw Issue.busy }
        self.interactive = interactive
        misses = 0
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            let browser = WKWebView(frame: NSRect(x: 0, y: 0, width: 880, height: 680))
            web = browser
            browser.navigationDelegate = self
            watch = browser.observe(\.url, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.schedule() }
            }
            if interactive {
                let dialog = NSWindow(contentRect: browser.bounds, styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: false)
                dialog.isReleasedWhenClosed = false
                dialog.title = "连接 Grok Build · 登录完成后自动返回"
                dialog.contentView = browser
                dialog.delegate = self
                dialog.center()
                window = dialog
                NSApp.activate(ignoringOtherApps: true)
                dialog.makeKeyAndOrderFront(nil)
            }
            deadline = Timer.scheduledTimer(withTimeInterval: interactive ? 240 : 30, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.finish(.failure(Issue.timeout)) }
            }
            browser.load(URLRequest(url: URL(string:"https://cursor.com/dashboard")!))
        }
    }

    private func finish(_ result: Result<[Limit], Error>) {
        guard let callback = completion else { return }
        completion = nil
        pending?.cancel()
        pending = nil
        deadline?.invalidate()
        watch?.invalidate()
        watch = nil
        web?.navigationDelegate = nil
        web?.stopLoading()
        web = nil
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        loading = false
        misses = 0
        if case .success = result { UserDefaults.standard.set(true, forKey: "cursor.connected") }
        callback.resume(with: result)
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.probe() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func probe() {
        guard completion != nil, let web, !loading else { return }
        guard let url = web.url, dashboardURL(url) else {
            if !interactive && web.url != nil && !web.isLoading { finish(.failure(Issue.connect)) }
            return
        }
        loading = true
        web.callAsyncJavaScript(dashboardScript(url), arguments: [:], in: nil, in: .defaultClient) { [weak self, weak web] result in
            guard let self, self.web === web, self.completion != nil else { return }
            self.loading = false
            if case .success(let value) = result, let data = value as? JSON, let parsed = try? limits(.cursor, data) {
                self.finish(.success(parsed))
                return
            }
            if web?.isLoading == true || !dashboardURL(web?.url) {
                self.schedule()
                return
            }
            self.misses += 1
            if !self.interactive && self.misses >= 2 {
                self.finish(.failure(Issue.connect))
                return
            }
            self.schedule()
        }
    }

    func windowWillClose(_ notification: Notification) { finish(.failure(Issue.connect)) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { schedule(); return }
        finish(.failure(Issue.network))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { schedule() }
}

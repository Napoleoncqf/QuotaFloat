import AppKit
import WebKit

@MainActor
final class CursorSession: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static let shared = CursorSession()
    private var window: NSWindow?
    private var web: WKWebView?
    private var completion: CheckedContinuation<[Limit], Error>?
    private var deadline: Timer?
    private var interactive = false
    private var loading = false

    func query(interactive: Bool) async throws -> [Limit] {
        guard interactive || UserDefaults.standard.bool(forKey: "cursor.connected") else { throw Issue.connect }
        guard completion == nil else { throw Issue.busy }
        self.interactive = interactive
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            let browser = WKWebView(frame: NSRect(x: 0, y: 0, width: 880, height: 680))
            web = browser
            browser.navigationDelegate = self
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
        deadline?.invalidate()
        web?.navigationDelegate = nil
        web?.stopLoading()
        web = nil
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        loading = false
        if case .success = result { UserDefaults.standard.set(true, forKey: "cursor.connected") }
        callback.resume(with: result)
    }

    func windowWillClose(_ notification: Notification) { finish(.failure(Issue.connect)) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { finish(.failure(Issue.network)) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url, url.scheme == "https", url.host == "cursor.com", url.path.contains("/dashboard") else {
            if !interactive { finish(.failure(Issue.connect)) }
            return
        }
        guard !loading else { return }
        loading = true
        let script = """
        if (location.origin !== 'https://cursor.com') return null;
        const summary = await fetch('/api/usage-summary', {redirect:'error'});
        if (!summary.ok) return null;
        const {billingCycleEnd, individualUsage, membershipType} = await summary.json();
        const plan = individualUsage?.plan;
        if (!plan?.totalPercentUsed || membershipType?.startsWith('unified_')) {
            const period = await fetch('/api/dashboard/get-current-period-usage',
                {method:'POST',headers:{'Content-Type':'application/json'},body:'{}',redirect:'error'})
                .then(r=>r.ok?r.json():null).catch(()=>null);
            if (period?.planUsage && period.billingCycleEnd)
                return {billingCycleEnd:period.billingCycleEnd,individualUsage:{plan:period.planUsage}};
        }
        return {billingCycleEnd,individualUsage:{plan,overall:individualUsage?.overall}};
        """
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .defaultClient) { [weak self, weak webView] result in
            guard let self, self.web === webView, self.completion != nil else { return }
            self.loading = false
            guard case .success(let value) = result, let data = value as? JSON else {
                if !self.interactive { self.finish(.failure(Issue.connect)) }
                return
            }
            self.finish(Result { try limits(.cursor, data) })
        }
    }
}

import WebKit

/// Keep interactive publisher threads isolated from the reader's script bridge.
@MainActor
final class PublisherDiscussion: NSObject, WKNavigationDelegate {
    private var panel: WKWebView?
    private var observation: NSKeyValueObservation?
    private var host: String?

    func stop() {
        observation = nil
        panel?.stopLoading()
        panel?.removeFromSuperview()
        panel = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        let url = action.request.url
        decisionHandler(url?.scheme == "https" && url?.host == host &&
                        action.navigationType == .other ? .allow : .cancel)
    }

    func display(_ url: URL, in reader: WKWebView) async {
        guard url.scheme == "https" else { return }
        host = url.host
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: max(280,reader.bounds.width-32), height: 480), configuration: config)
        panel = view
        view.navigationDelegate = self
        view.alpha = 0
        view.isUserInteractionEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        reader.scrollView.addSubview(view)
        _ = try? await reader.evaluateJavaScript("again.hidden=true;statusLine.textContent='Loading discussion…'")
        view.load(URLRequest(url: url, timeoutInterval: 16))
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, panel === view else { return }
            let ready: Bool = await withCheckedContinuation { continuation in
                view.evaluateJavaScript(Self.findThread, in: nil, in: .defaultClient) { result in
                    continuation.resume(returning: (try? result.get()) as? Bool == true)
                }
            }
            if ready {
                guard !Task.isCancelled else { return }
                _ = try? await reader.evaluateJavaScript("statusLine.textContent='';document.getElementById('widget').style.height='480px'")
                observation = reader.scrollView.observe(\.contentSize, options: [.initial,.new]) { [weak self, weak reader] _,_ in
                    Task { @MainActor in
                        if let reader { await self?.position(in: reader) }
                    }
                }
                return
            }
        }
        stop()
        _ = try? await reader.evaluateJavaScript("statusLine.textContent='Public comments unavailable.';again.hidden=false")
    }

    private func position(in reader: WKWebView) async {
        guard let panel, let rect = try? await reader.evaluateJavaScript("""
            (()=>{let r=document.getElementById('widget').getBoundingClientRect();
            return [r.left+scrollX,r.top+scrollY,r.width,r.height]})()
            """) as? [Double], rect.count == 4, rect[3] > 0 else { return }
        panel.frame = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
        panel.alpha = 1
        panel.isUserInteractionEnabled = true
    }

    private static let findThread = #"""
    (()=>{
      const thread=document.querySelector(
        'vf-conversations,[data-spotim-module="conversation"],.spot-im-conversation-module,#coral_thread,#disqus_thread,iframe[title*="comments" i],#comments-container,#comment-section,#comments,.comments-section,[data-testid="comments"]');
      if(!thread){window.scrollTo(0,document.body?.scrollHeight||0);return false}
      thread.scrollIntoView({block:'center'});
      if(thread.offsetHeight<50 || !thread.matches('iframe,vf-conversations') &&
        !thread.querySelector('iframe,[itemprop="comment"],.comment,.comment-body,[data-testid*="comment"],[class*="comment-body" i],vf-conversations') &&
        thread.innerText.trim().length<90)return false;
      // Preserve the widget's ancestors and its own pagination, hiding article siblings.
      for(let el=thread;el && el!==document.body;el=el.parentElement){
        el.setAttribute('data-reader-path','');
        el.parentElement.setAttribute('data-reader-parent','');
      }
      const style=document.createElement('style');
      style.textContent='[data-reader-parent]>:not([data-reader-path]):not(dialog):not([role="dialog"]){display:none!important} [data-reader-parent]{margin:0!important;padding:0!important;min-height:0!important;display:block!important} [data-reader-path]{width:100%!important;max-width:none!important}';
      document.head.append(style);
      window.scrollTo(0,0);
      return true
    })()
    """#
}

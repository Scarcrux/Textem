#if DEBUG
import OSLog

enum DownloadPageTrace {
    private static let log = Logger(subsystem: "com.scarcrux.textem", category: "download-page")

    static let script = #"""
    (() => {
      if (window.opener || location.protocol !== 'https:' || location.hostname !== 'messages.google.com') return;
      function report(stage, flags = {}) {
        window.webkit.messageHandlers.textem.postMessage({type:'downloadTrace', stage, ...flags});
      }
      function anchorFlags(anchor) {
        return {
          download: !!anchor?.hasAttribute('download'),
          blob: anchor?.protocol === 'blob:',
          data: anchor?.protocol === 'data:',
          detached: !!anchor && !anchor.isConnected
        };
      }
      window.addEventListener('click', event => {
        if (!event.isTrusted) return;
        const elements = event.composedPath().filter(node => node instanceof Element);
        const downloadLabel = elements.some(node =>
          ['aria-label', 'title', 'data-e2e-action'].some(key => /download/i.test(node.getAttribute(key) || '')));
        const anchor = elements.find(node => node instanceof HTMLAnchorElement);
        report('user-click', {downloadLabel, anchor: !!anchor, ...anchorFlags(anchor)});
      }, true);
      const originalClick = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function() {
        try { report('anchor-click', anchorFlags(this)); } catch {}
        return originalClick.apply(this, arguments);
      };
      report('installed', {savePicker: typeof window.showSaveFilePicker === 'function'});
    })();
    """#

    static func record(_ body: [String: Any]) {
        guard let stage = body["stage"] as? String,
              ["installed", "user-click", "anchor-click"].contains(stage) else { return }
        let keys = ["downloadLabel", "anchor", "download", "blob", "data", "detached", "savePicker"]
        let flags = keys.compactMap { key in (body[key] as? Bool).map { "\(key)=\($0)" } }.joined(separator: " ")
        log.notice("\(stage, privacy: .public) \(flags, privacy: .public)")
    }
}
#endif

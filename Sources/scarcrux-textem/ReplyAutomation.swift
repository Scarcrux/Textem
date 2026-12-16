import Foundation

// The script that performs a notification's inline reply inside the Google
// Messages web client.
//
// Why it is its own type: it used to be an inline string in WebViewController,
// so the only way to exercise it was a live inbound message. As a pure builder,
// the EXACT script the app injects can run against a fixture page in WebKit
// tests (ReplyAutomationWebKitTests). That proves the script's own logic —
// targeting, fail-closed ordering, outcome reporting — but NOT that Google's
// live markup still matches the selectors below; that half still needs a real
// end-to-end message.
//
// Contract (relied on by WebViewController and the tests): the script posts
// exactly one `{type: "replyResult", requestId, ok, unknown?, reason?}` to the
// named message handler. `unknown: true` means Send was pressed but the outcome
// could not be confirmed, so the user must check before resending.
enum ReplyAutomation {
    struct Timeouts: Sendable {
        var selectMilliseconds: Int
        var sendMilliseconds: Int
        var confirmMilliseconds: Int

        // 10s to land on the thread and find the composer, 4s for the text to
        // stick and Send to enable, 5s for the composer to clear after Send.
        // WebViewController's 22s watchdog sits above their 19s sum.
        static let production = Timeouts(
            selectMilliseconds: 10_000, sendMilliseconds: 4_000, confirmMilliseconds: 5_000)
    }

    static let cancel = "window.__textemCancelReply?.();"

    static func script(requestID: String, text: String, conversationID: String,
                       handlerName: String = WebBridge.handlerName,
                       timeouts: Timeouts = .production) -> String? {
        guard let requestJSON = jsonString(requestID),
              let textJSON = jsonString(text),
              let idJSON = jsonString(conversationID),
              let handlerJSON = jsonString(handlerName) else { return nil }

        // Fail closed: after clicking the row, wait until location exactly
        // matches that row's href before querying a composer. Querying
        // immediately could type into the previously open thread.
        return """
        (function(requestId, reply, convId) {
          window.__textemCancelReply?.();
          var timer, injected;
          function retry(callback) {
            timer = setTimeout(callback, 100);
          }
          window.__textemCancelReply = function() {
            clearTimeout(timer);
            delete window.__textemReplySendTarget;
            delete window.__textemCancelReply;
            if (!injected || !injected.isConnected || route(location.href) !== targetRoute ||
                valueOf(injected) !== reply) return;
            if ('value' in injected) injected.value = '';
            else injected.textContent = '';
            injected.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }));
          };
          \(ConversationDOM.helpers)
          function post(o) {
            o.type = o.type || 'replyResult'; o.requestId = requestId;
            try { window.webkit.messageHandlers[\(handlerJSON)].postMessage(o); } catch(e) {}
          }
          function fail(reason) { post({ ok: false, unknown: false, reason: reason }); }
          function route(url) {
            var u = new URL(url, location.href);
            return u.origin + u.pathname + u.search + u.hash;
          }
          function valueOf(box) {
            return ('value' in box) ? box.value : (box.textContent || '');
          }
          function visible(element) {
            if (!element || element.hidden || !element.isConnected ||
                !element.getClientRects().length) return false;
            var style = getComputedStyle(element);
            return style.display !== 'none' && style.visibility !== 'hidden' &&
              style.visibility !== 'collapse';
          }
          function available(element) {
            return visible(element) && !element.disabled &&
              element.getAttribute('aria-disabled') !== 'true' &&
              !element.closest('[inert], [aria-hidden="true"]');
          }

          var links = document.querySelectorAll('mws-conversation-list-item a[href]');
          var link = null;
          for (var i = 0; i < links.length; i++) {
            if (textemConversationID(links[i]) === convId) { link = links[i]; break; }
          }
          if (!link || !link.href) { fail('conversation-not-found'); return; }
          var targetRoute = route(link.href);
          if (route(location.href) !== targetRoute) link.click();

          var started = Date.now();
          (function waitForTarget() {
            if (route(location.href) !== targetRoute) {
              if (Date.now() - started > \(timeouts.selectMilliseconds)) { fail('conversation-not-selected'); return; }
              retry(waitForTarget); return;
            }

            var boxes = Array.from(document.querySelectorAll(
              'textarea[data-e2e-message-input-box], mws-message-compose textarea, mws-message-compose [contenteditable="true"]'))
              .filter(function(candidate) { return available(candidate) && !candidate.readOnly; });
            if (boxes.length > 1) { fail('composer-ambiguous'); return; }
            var box = boxes.length === 1 ? boxes[0] : null;
            if (!box) {
              if (Date.now() - started > \(timeouts.selectMilliseconds)) { fail('composer-not-found'); return; }
              retry(waitForTarget); return;
            }

            box.focus();
            if ('value' in box) {
              var proto = box instanceof HTMLTextAreaElement
                ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
              var descriptor = Object.getOwnPropertyDescriptor(proto, 'value');
              if (!descriptor || !descriptor.set) { fail('composer-unsupported'); return; }
              descriptor.set.call(box, reply);
            } else {
              box.textContent = reply;
            }
            injected = box;
            box.dispatchEvent(new InputEvent('input', {
              bubbles: true, inputType: 'insertText', data: reply
            }));

            var sendStarted = Date.now();
            (function waitForSend() {
              if (route(location.href) !== targetRoute) { fail('conversation-changed'); return; }
              if (!available(box)) { fail('composer-changed'); return; }
              if (valueOf(box) !== reply) {
                if (Date.now() - sendStarted > \(timeouts.sendMilliseconds)) { fail('composer-rejected-text'); return; }
                retry(waitForSend); return;
              }
              var compose = box.closest('mws-message-compose');
              var buttons = compose ? Array.from(compose.querySelectorAll(
                'button[data-e2e-send-text-button], button[data-e2e-send-button], button[aria-label="Send"]'))
                .filter(visible) : [];
              if (buttons.length > 1) { fail('send-button-ambiguous'); return; }
              var send = buttons.length === 1 ? buttons[0] : null;
              if (!send || !available(send)) {
                if (Date.now() - sendStarted > \(timeouts.sendMilliseconds)) { fail('send-button-unavailable'); return; }
                retry(waitForSend); return;
              }
              window.__textemReplySendTarget = function(id) {
                if (id !== requestId || route(location.href) !== targetRoute ||
                    !available(box) || valueOf(box) !== reply || !available(send) ||
                    box.closest('mws-message-compose') !== send.closest('mws-message-compose')) return null;
                var rect = send.getBoundingClientRect();
                var x = rect.left + rect.width / 2, y = rect.top + rect.height / 2;
                var hit = document.elementFromPoint(x, y);
                if (!hit || (hit !== send && !send.contains(hit))) return null;
                return {x:x, y:y, viewportWidth:innerWidth, viewportHeight:innerHeight,
                  route:targetRoute};
              };
              post({type:'replySend'});

              var confirmStarted = Date.now();
              (function confirmSubmission() {
                if (valueOf(box) === '') {
                  delete window.__textemReplySendTarget;
                  delete window.__textemCancelReply;
                  post({ ok: true }); return;
                }
                if (Date.now() - confirmStarted > \(timeouts.confirmMilliseconds)) {
                  var fresh = Array.from(document.querySelectorAll(
                    'textarea[data-e2e-message-input-box], mws-message-compose textarea, mws-message-compose [contenteditable="true"]'))
                    .filter(function(candidate) { return available(candidate) && !candidate.readOnly; });
                  var freshValue = fresh.length === 1 ? valueOf(fresh[0]) : '';
                  post({ ok: false, unknown: true, reason: 'submission-unconfirmed',
                    diagnostics: {
                      routeMatches:route(location.href) === targetRoute ? 1 : 0,
                      originalConnected:box.isConnected ? 1 : 0,
                      originalTextChars:valueOf(box).length,
                      originalMeaningfulChars:valueOf(box).replace(/[\\s\\u200b\\ufeff]/g, '').length,
                      freshEditors:fresh.length,
                      freshTextChars:fresh.length === 1 ? freshValue.length : -1,
                      freshMeaningfulChars:fresh.length === 1
                        ? freshValue.replace(/[\\s\\u200b\\ufeff]/g, '').length : -1,
                      originalStillReply:valueOf(box) === reply ? 1 : 0,
                      freshStillReply:fresh.length === 1 && freshValue === reply ? 1 : 0
                    } });
                  return;
                }
                retry(confirmSubmission);
              })();
            })();
          })();
        })(\(requestJSON), \(textJSON), \(idJSON));
        """
    }

    static func jsonString(_ value: String) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

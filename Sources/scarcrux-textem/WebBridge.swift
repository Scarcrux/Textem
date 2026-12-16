import Foundation

// Injected JavaScript reports complete conversation-row snapshots. Native code
// compares their fingerprints so a new message in an already-unread thread is
// observable even though the unread-conversation count does not change.
enum WebBridge {
    static let handlerName = "textem"

    // Re-evaluated immediately before a user-requested image link, not a cached label match.
    static let phoneImageRouteScript = """
    (() => {
      \(ConversationDOM.helpers)
      const rows = document.querySelectorAll('mws-conversation-list-item [aria-selected="true"][href]');
      if (rows.length !== 1 || !/use\\s+the\\s+google\\s+messages\\s+app\\s+on\\s+your\\s+phone\\s+to\\s+chat\\s+with/i.test(document.body.innerText || '')) return '';
      const page = document.createElement('a'); page.href = location.href;
      const id = textemConversationID(rows[0]);
      return id && id === textemConversationID(page) ? id : '';
    })()
    """

    static let userScript = """
    (function() {
      // Popup configurations inherit the opener's user-content controller.
      // Never let an account/sign-in popup impersonate the Messages page.
      if (window.opener) return;

      var HANDLER = 'textem';
      \(ConversationDOM.helpers)
      // report() calls textemCodeContext(); it must be defined in THIS script.
      \(ConversationCodePrompt.reader)
      function post(obj) {
        try { window.webkit.messageHandlers[HANDLER].postMessage(obj); } catch (e) {}
      }
      function lower(s) { return (s || '').toLowerCase(); }
      function clean(s) { return (s || '').replace(/\\s+/g, ' ').trim(); }
      function normalized(s) {
        var value = clean(s);
        try { value = value.normalize('NFKC'); } catch (e) {}
        return value.toLocaleLowerCase();
      }
      var PHONE_ONLY_PREFIX = 'Use the Google Messages app on your phone to chat with ';

      function phoneOnlyConversation() {
        var text = document.body ? (document.body.innerText || '') : '';
        var lines = text.split(/\\r?\\n/);
        var prefix = normalized(PHONE_ONLY_PREFIX);
        for (var i = 0; i < lines.length; i++) {
          var line = clean(lines[i]);
          if (normalized(line).indexOf(prefix) === 0) {
            return clean(line.slice(PHONE_ONLY_PREFIX.length));
          }
        }
        return '';
      }

      var selectorFallback = false;
      function isUnread(el) {
        if (el.getAttribute('data-e2e-is-unread') === 'true') return true;
        if (el.querySelector('[data-e2e-is-unread="true"]')) return true;
        var al = el.getAttribute('aria-label') || '';
        if (!al) {
          var labelled = el.querySelector('[aria-label]');
          if (labelled) al = labelled.getAttribute('aria-label') || '';
        }
        var unread = lower(al).indexOf('unread') !== -1;
        if (unread && !el.hasAttribute('data-e2e-is-unread') &&
            !el.querySelector('[data-e2e-is-unread]')) selectorFallback = true;
        return unread;
      }

      function snapshot() {
        selectorFallback = false;
        var items = document.querySelectorAll('mws-conversation-list-item');
        var rows = [];
        for (var i = 0; i < items.length; i++) {
          var el = items[i];
          var idLink = el.querySelector('a[href]');
          var id = textemConversationID(idLink);
          var unread = isUnread(el);
          // Rows without a stable id cannot safely support notification actions.
          if (!id) continue;

          var snippetEl = el.querySelector('[data-e2e-conversation-snippet], mws-conversation-snippet');
          var snippet = snippetEl ? clean(snippetEl.textContent) : '';
          var nameEl = el.querySelector('[data-e2e-conversation-name], h3, .name');
          var sender = nameEl ? clean(nameEl.textContent) : '';
          if (!sender) {
            var label = el.getAttribute('aria-label') || '';
            if (label && !idLink.hasAttribute('data-e2e-conversation')) selectorFallback = true;
            sender = clean(label.replace(/unread.*/i, '').replace(/[,.].*$/, ''));
          }

          // Do not include relative timestamps or unread styling: those change
          // without a new message and would create false notifications.
          rows.push({
            id: id,
            sender: sender,
            snippet: snippet,
            fingerprint: sender + '|' + snippet,
            unread: unread
          });
        }
        return rows;
      }

      var lastSerialized = null;
      var lastPhoneOnlySerialized = null;
      var lastCodeContext = null;
      var timer = null;

      function reportPhoneOnly(force) {
        var selections = document.querySelectorAll(
          'mws-conversation-list-item a[aria-selected="true"], ' +
          'mws-conversation-list-item [aria-selected="true"][href]');
        var selected = selections.length === 1 ? selections[0] : null;
        // Google's row label can append sender metadata inside the same text
        // node. Read the active pane's notice instead; native matching accepts
        // an expansion only when it resolves to one stored conversation.
        var conversation = phoneOnlyConversation();
        var visible = !!selected && !!conversation;
        var conversationID = textemConversationID(selected);
        if (!conversationID && selected) {
          var row = selected.closest('mws-conversation-list-item');
          var route = row ? row.querySelector('a[href]') : null;
          conversationID = textemConversationID(route);
        }
        var pageRoute = document.createElement('a'); pageRoute.href = location.href;
        var routeConfirmed = !!conversationID && conversationID === textemConversationID(pageRoute);
        var serialized = JSON.stringify({
          visible: visible, conversation: conversation, conversationID: conversationID, routeConfirmed: routeConfirmed
        });
        if (!force && serialized === lastPhoneOnlySerialized) return;
        lastPhoneOnlySerialized = serialized;
        post({
          type: 'phoneOnlyState', visible: visible,
          conversation: conversation, conversationID: conversationID, routeConfirmed: routeConfirmed
        });
      }

      function report(force) {
        var rows = snapshot();
        var domRows = document.querySelectorAll('mws-conversation-list-item').length;
        var serialized = JSON.stringify([rows, domRows, selectorFallback]);
        if (force || serialized !== lastSerialized) {
          lastSerialized = serialized;
          var unread = 0;
          for (var i = 0; i < rows.length; i++) if (rows[i].unread) unread++;
          post({ type: 'snapshot', count: unread, rows: rows,
            domRows: domRows, selectorFallback: selectorFallback });
        }
        reportPhoneOnly(force);
        var codeContext = textemCodeContext();
        var serializedContext = JSON.stringify(codeContext);
        if (force || serializedContext !== lastCodeContext) {
          lastCodeContext = serializedContext;
          post({ type: 'codeContext', url: codeContext.url, messages: codeContext.messages });
        }
      }

      try {
        var obs = new MutationObserver(function() {
          clearTimeout(timer);
          timer = setTimeout(function() { report(false); }, 250);
        });
        obs.observe(document.documentElement, {
          childList: true,
          subtree: true,
          characterData: true,
          attributes: true,
          attributeFilter: ['aria-label', 'aria-selected', 'data-e2e-is-unread', 'data-e2e-conversation', 'href', 'is-outgoing', 'data-e2e-message-outgoing', 'aria-hidden', 'hidden', 'datetime', 'data-timestamp']
        });
      } catch (e) {}

      // The periodic report heals missed or implementation-specific DOM changes;
      // native fingerprinting makes duplicate reports harmless.
      setInterval(function() { report(true); }, 8000);
      setTimeout(function() { report(true); }, 500);
    })();
    """
}

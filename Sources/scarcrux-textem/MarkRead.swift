enum MarkRead {
    static let script = #"""
    \#(ConversationDOM.helpers)
    if (location.origin !== 'https://messages.google.com' || !location.pathname.startsWith('/web/')) return 'origin';
    const rowForID = () => {
      const rows = Array.from(document.querySelectorAll('mws-conversation-list-item'))
        .filter(row => textemConversationID(row.querySelector('a[href]')) === conversationID);
      return rows.length === 1 ? rows[0] : null;
    };
    const state = row => row?.getAttribute('data-e2e-is-unread') ??
      row?.querySelector('[data-e2e-is-unread]')?.getAttribute('data-e2e-is-unread');
    const row = rowForID();
    if (!row) return 'row_missing';
    if (state(row) === 'false') return true;
    const wait = () => new Promise(resolve => setTimeout(resolve, 100));
    // Google offers Mark as unread only. Loading a new conversation runs
    // its normal read effect even when the account window is behind another app.
    if (typeof backgroundRead !== 'undefined' && backgroundRead) {
      const start = location.href;
      const inbox = /^\/web\/conversations\/?$/.test(location.pathname);
      const previous = () => {
        const matches = Array.from(document.querySelectorAll('mws-conversation-list-item a[href]'))
          .filter(a => a.href === start && textemConversationID(a));
        return matches.length === 1 ? matches[0] : null;
      };
      const safeToRestore = () => inbox || state(previous()?.closest('mws-conversation-list-item')) === 'false';
      const target = row.querySelector('a[href]');
      if (location.search || location.hash || !safeToRestore() || target.href === start ||
          state(row) !== 'true' || (target.target && target.target !== '_self')) return 'unsafe_route';
      if (document.querySelector('[role="dialog"], [aria-modal="true"]') ||
          Array.from(document.querySelectorAll('textarea, [contenteditable=true], input[type=text]'))
            .some(el => (el.value ?? el.textContent).trim()) ||
          Array.from(document.querySelectorAll('input[type=file]')).some(el => el.files.length)) return 'draft_or_dialog';
      const dest = target.href;
      const depth = history.length;
      const initialState = history.state;
      const stopped = () => window.__textemStopMarkRead || document.hasFocus();
      if (stopped()) return 'interrupted';
      target.click();
      let confirmed = false;
      for (let i = 0; i < 35; i++) {
        if (stopped() || (location.href !== start && location.href !== dest)) return 'interrupted';
        if (location.href === dest && state(rowForID()) === 'false') { confirmed = true; break; }
        await wait();
      }
      if (location.href !== dest || stopped() || !safeToRestore()) return 'restore_blocked';
      if (history.length === depth + 1) history.back();
      else if (!inbox) previous().click();
      else if (history.length === depth) {
        // WebKit may coalesce programmatic routes. Restore only the exact
        // inbox entry we just left and notify the SPA router of the change.
        history.replaceState(initialState, '', start);
        window.dispatchEvent(new PopStateEvent('popstate', {state: initialState}));
      } else return 'restore_blocked';
      for (let i = 0; i < 20 && location.href === dest; i++) await wait();
      for (let i = 0; i < 15 && rowForID()?.querySelector('a[aria-selected="true"]'); i++) await wait();
      if (location.href !== start || rowForID()?.querySelector('a[aria-selected="true"]')) return 'restore_failed';
      return confirmed && state(rowForID()) === 'false' ? true : 'still_unread';
    }
    const buttons = root => Array.from(root.querySelectorAll('button, [role="menuitem"]'))
      .filter(button => !button.disabled && button.getAttribute('aria-disabled') !== 'true' &&
        !button.closest('[hidden], [inert], [aria-hidden="true"]'));
    const label = button => (button.getAttribute('aria-label') || button.title || button.textContent).trim();
    const readButtons = root => buttons(root).filter(button =>
      button.hasAttribute('data-e2e-mark-as-read') || /^mark as read$/i.test(label(button)));
    let actions = readButtons(row);
    if (actions.length === 0) {
      const triggers = buttons(row).filter(button => button.getAttribute('aria-haspopup') === 'menu' ||
        /^(more options|conversation options|more actions)$/i.test(label(button)));
      if (!triggers.length) return 'trigger_missing';
      if (triggers.length !== 1) return 'trigger_ambiguous';
      if (triggers[0].getAttribute('aria-expanded') === 'true') return 'already_open';
      let linked = false;
      const trigger = triggers[0];
      trigger.click();
      for (let attempt = 0; attempt < 10; attempt++) {
        if (rowForID() !== row || !row.contains(trigger) || window.__textemStopMarkRead) return 'interrupted';
        const menu = document.getElementById(trigger.getAttribute('aria-controls') || '');
        if (menu && trigger.getAttribute('aria-expanded') === 'true') linked = true;
        actions = readButtons(menu && trigger.getAttribute('aria-expanded') === 'true' ? menu : row);
        if (actions.length) break;
        await wait();
      }
      if (actions.length !== 1 && trigger.getAttribute('aria-expanded') === 'true') trigger.click();
      if (!actions.length) return linked ? 'action_missing' : 'menu_unlinked';
    }
    if (actions.length !== 1) return 'action_ambiguous';
    if (rowForID() !== row || window.__textemStopMarkRead) return 'interrupted';
    actions[0].click();
    for (let attempt = 0; attempt < 25; attempt++) {
      if (state(rowForID()) === 'false') return true;
      await wait();
    }
    const finalRow = rowForID();
    if (!finalRow) return 'row_lost';
    return state(finalRow) === 'true' ? 'still_unread' : 'state_unknown';
    """#

    private static let unreadRows = #"""
    const unreadRows = () => Array.from(document.querySelectorAll('mws-conversation-list-item')).filter(row =>
      (row.getAttribute('data-e2e-is-unread') ??
       row.querySelector('[data-e2e-is-unread]')?.getAttribute('data-e2e-is-unread')) === 'true' &&
      textemConversationID(row.querySelector('a[href]')));
    """#

    static let countScript = """
    \(ConversationDOM.helpers)
    \(unreadRows)
    return unreadRows().length;
    """

    // Google has no "mark all as read", so open each unread conversation in
    // turn (its normal read effect), then return to where the user was.
    // Returns how many were confirmed read, or a fixed refusal label.
    static let allScript = """
    \(ConversationDOM.helpers)
    \(unreadRows)
    \(allBody)
    """

    private static let allBody = #"""
    if (location.origin !== 'https://messages.google.com' || !location.pathname.startsWith('/web/')) return 'origin';
    // Asked again before every navigation: the person may start typing or
    // open a dialog while this runs.
    const busy = () => !!document.querySelector('[role="dialog"], [aria-modal="true"]') ||
        Array.from(document.querySelectorAll('textarea, [contenteditable=true], input[type=text]'))
          .some(el => (el.value ?? el.textContent).trim()) ||
        Array.from(document.querySelectorAll('input[type=file]')).some(el => el.files.length);
    if (busy()) return 'draft_or_dialog';
    const wait = () => new Promise(resolve => setTimeout(resolve, 100));
    const start = location.href;
    const initialState = history.state;
    const ids = unreadRows().map(row => textemConversationID(row.querySelector('a[href]')));
    let count = 0;
    for (const id of ids) {
      if (window.__textemStopMarkRead || busy()) break;
      const find = () => unreadRows().find(row => textemConversationID(row.querySelector('a[href]')) === id);
      const link = find()?.querySelector('a[href]');
      if (!link || (link.target && link.target !== '_self')) continue;
      link.click();
      for (let i = 0; i < 35 && find() && !window.__textemStopMarkRead; i++) await wait();
      if (!find()) count++;
    }
    // Don't leave a conversation open that the user never chose: anything
    // arriving in it would be marked read unseen.
    if (!window.__textemStopMarkRead && !busy() && location.href !== start) {
      const previous = Array.from(document.querySelectorAll('mws-conversation-list-item a[href]'))
        .find(a => a.href === start);
      if (previous) previous.click();
      else {
        history.replaceState(initialState, '', start);
        window.dispatchEvent(new PopStateEvent('popstate', {state: initialState}));
      }
    }
    return count;
    """#
}

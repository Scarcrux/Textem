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
    const buttons = root => Array.from(root.querySelectorAll('button, [role="menuitem"]'))
      .filter(button => !button.disabled && button.getAttribute('aria-disabled') !== 'true' &&
        !button.closest('[hidden], [inert], [aria-hidden="true"]'));
    const label = button => (button.getAttribute('aria-label') || button.title || button.textContent).trim();
    const readButtons = root => buttons(root).filter(button =>
      button.hasAttribute('data-e2e-mark-as-read') || /^mark as read$/i.test(label(button)));
    let actions = readButtons(row);
    const wait = () => new Promise(resolve => setTimeout(resolve, 100));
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
}

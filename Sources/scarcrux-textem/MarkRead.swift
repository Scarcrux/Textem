enum MarkRead {
    static let script = #"""
    \#(ConversationDOM.helpers)
    if (location.origin !== 'https://messages.google.com' || !location.pathname.startsWith('/web/')) return false;
    const rowForID = () => {
      const rows = Array.from(document.querySelectorAll('mws-conversation-list-item'))
        .filter(row => textemConversationID(row.querySelector('a[href]')) === conversationID);
      return rows.length === 1 ? rows[0] : null;
    };
    const state = row => row?.getAttribute('data-e2e-is-unread') ??
      row?.querySelector('[data-e2e-is-unread]')?.getAttribute('data-e2e-is-unread');
    const row = rowForID();
    if (!row) return false;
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
      if (triggers.length !== 1 || triggers[0].getAttribute('aria-expanded') === 'true') return false;
      const trigger = triggers[0];
      trigger.click();
      for (let attempt = 0; attempt < 10; attempt++) {
        if (rowForID() !== row || !row.contains(trigger) || window.__textemStopMarkRead) return false;
        const menu = document.getElementById(trigger.getAttribute('aria-controls') || '');
        actions = readButtons(menu && trigger.getAttribute('aria-expanded') === 'true' ? menu : row);
        if (actions.length) break;
        await wait();
      }
      if (actions.length !== 1 && trigger.getAttribute('aria-expanded') === 'true') trigger.click();
    }
    if (actions.length !== 1 || rowForID() !== row || window.__textemStopMarkRead) return false;
    actions[0].click();
    for (let attempt = 0; attempt < 25; attempt++) {
      if (state(rowForID()) === 'false') return true;
      await wait();
    }
    return false;
    """#
}

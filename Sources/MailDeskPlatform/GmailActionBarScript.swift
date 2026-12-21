import Foundation
import MailDeskDomain

extension Scripts {
    /// The extensions' buttons as the script's literal: a JSON array of id, title and icon.
    static func actionBarLiteral(_ buttons: [ActionBarButton]) -> String {
        let list = buttons.map { ["id": $0.id, "title": $0.title, "icon": $0.iconPath] }
        guard let data = try? JSONSerialization.data(withJSONObject: list),
            let text = String(data: data, encoding: .utf8)
        else { return "[]" }
        // JSON is JavaScript, but for these two line breaks inside strings (older engines).
        return text.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Part of `gmailNav` (put in where it stands; apart for length only): extensions' buttons
    /// in Gmail's action bar. Uses the script's `L`, `post`, `actionFailed` and the keyboard
    /// part's `mailLists`.
    static let gmailActionBar = #"""
        // MARK: Extensions' buttons in Gmail's action bar
        //
        // Gmail shows its action bar (Archive, Delete, Mark as read…) once mail is ticked or a
        // conversation is open. An extension's button goes right after Gmail's read or unread
        // button, which the locator finds in every language (`act`); without it nothing is
        // added. Pressed, it tells the app which conversations: the ticked rows', else the one
        // open, by Gmail's thread ids (`data-legacy-thread-id`, hexadecimal as in the Gmail API,
        // else the decimal in `thread-f:`). Nothing of the mail itself is read.
        const BAR = 'data-maildesk-bar';
        const barStyle = document.createElement('style');
        barStyle.textContent = `
          [${BAR}] { display: inline-flex !important; align-items: center; justify-content: center;
            vertical-align: middle; box-sizing: border-box; cursor: pointer; flex: none;
            position: relative; outline: none; }
          [${BAR}]::before { content: ''; position: absolute; left: 50%; top: 50%;
            width: var(--maildesk-hover, 40px); height: var(--maildesk-hover, 40px);
            transform: translate(-50%, -50%); border-radius: 50%; background: currentColor;
            opacity: 0; pointer-events: none; transition: opacity .15s; }
          [${BAR}]:hover::before { opacity: .08; }
          [${BAR}]:active::before { opacity: .12; }
          [${BAR}]:focus-visible::before { opacity: .12; box-shadow: 0 0 0 2px currentColor; }
          [${BAR}] svg { width: 20px; height: 20px; fill: currentColor; pointer-events: none; }`;
        const CHECK = 'M9 16.2 4.8 12l-1.4 1.4L9 19 21 7l-1.4-1.4z';
        const THREAD = /thread-f:(\d{1,20})/;

        function threadIdIn(element) {
          const pick = selector => element.matches(selector) ? element : element.querySelector(selector);
          const legacy = pick('[data-legacy-thread-id]');
          const hex = legacy && legacy.getAttribute('data-legacy-thread-id');
          if (hex && /^[0-9a-f]{1,20}$/i.test(hex)) return hex.toLowerCase();
          const perm = pick('[data-thread-perm-id], [data-thread-id]');
          const m = perm && THREAD.exec(perm.getAttribute('data-thread-perm-id') || perm.getAttribute('data-thread-id') || '');
          if (m) { try { return BigInt(m[1]).toString(16); } catch (e) {} }
          return null;
        }

        // The ticked rows' conversations in every list on the page, else the one open.
        function chosenConversations() {
          const lists = mailLists(), ids = [];
          for (const list of lists)
            for (const box of list.querySelectorAll('[role="checkbox"], input[type="checkbox"]')) {
              if (box.getAttribute('aria-checked') !== 'true' && box.checked !== true) continue;
              const row = box.closest('[role="row"], tr'), id = row && threadIdIn(row);
              if (id && !ids.includes(id)) ids.push(id);
            }
          if (ids.length) return ids;
          for (const e of document.querySelectorAll('[role="main"] [data-legacy-thread-id], [role="main"] [data-thread-perm-id]')) {
            if (lists.some(l => l.contains(e)) || e.getBoundingClientRect().height === 0) continue;
            const id = threadIdIn(e);
            if (id) return [id];
          }
          return [];
        }

        function pressBarButton(spec, path) {
          const conversations = chosenConversations();
          if (!conversations.length) { actionFailed('actionBar', 'noConversation'); return; }
          post({ type: 'actionBar', id: spec.id, conversations });
          // A tick for a moment: the app does the rest out of sight.
          path.setAttribute('d', CHECK);
          setTimeout(() => path.setAttribute('d', spec.icon), 1500);
        }

        function barButton(spec) {
          const b = document.createElement('div');
          b.setAttribute(BAR, spec.id);
          b.setAttribute('role', 'button');
          b.setAttribute('aria-label', spec.title);
          b.title = spec.title;
          b.tabIndex = 0;
          const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
          svg.setAttribute('viewBox', '0 0 24 24');
          svg.setAttribute('aria-hidden', 'true');
          const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
          path.setAttribute('d', spec.icon);
          svg.appendChild(path);
          b.appendChild(svg);
          const press = e => { e.preventDefault(); e.stopPropagation(); pressBarButton(spec, path); };
          b.addEventListener('click', press);
          b.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') press(e); });
          // Gmail acts on mousedown in its bar: keep it from taking this one's.
          b.addEventListener('mousedown', e => e.stopPropagation());
          return b;
        }

        // Gmail draws its buttons' hover as a circle larger than the button (a pseudo-element
        // around a 20 px icon), so the button's own box would give a small one: take that
        // circle's size when Gmail's rule sets it, else Gmail's usual 40 px.
        function hoverSize(anchor, r) {
          for (const pseudo of ['::before', '::after']) {
            const size = parseFloat(getComputedStyle(anchor, pseudo).width);
            if (size >= r.width && size <= 64) return size;
          }
          return Math.min(64, Math.max(40, r.width));
        }
        // Each button after Gmail's read or unread button, as large and in its colour.
        function placeBarButtons() {
          if (!actionBarButtons.length) return;
          const placed = new Set();
          for (const read of [true, false]) {
            const anchor = L.readButton(read).found;
            if (!anchor || !anchor.parentElement) continue;
            if (!barStyle.isConnected) document.documentElement.appendChild(barStyle);
            const r = anchor.getBoundingClientRect(), style = getComputedStyle(anchor);
            let after = anchor;
            for (const spec of actionBarButtons) {
              const b = anchor.parentElement.querySelector(`:scope > [${BAR}="${spec.id}"]`) || barButton(spec);
              b.style.width = r.width + 'px';
              b.style.height = r.height + 'px';
              b.style.margin = style.margin;
              b.style.color = style.color;
              b.style.setProperty('--maildesk-hover', hoverSize(anchor, r) + 'px');
              if (after.nextSibling !== b) after.after(b);
              placed.add(b);
              after = b;
            }
          }
          // Gmail moved its button (read became unread): the old copies go.
          if (placed.size) for (const b of document.querySelectorAll(`[${BAR}]`)) if (!placed.has(b)) b.remove();
        }

        if (actionBarButtons.length) {
          const placeSoon = () => { for (const ms of [60, 400]) setTimeout(placeBarButtons, ms); };
          document.addEventListener('click', placeSoon, true);
          document.addEventListener('keyup', placeSoon, true);
          window.addEventListener('hashchange', placeSoon);
          setInterval(placeBarButtons, 2000);
        }
        """#
}

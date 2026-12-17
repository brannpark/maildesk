import Foundation

// The mail list's keys (⌘A, Esc, Return, J K, Space, X, ⇧↑ ⇧↓, ⌘F, ⌘L), apart from the rest of
// `gmailNav` for length only: it is put into that script where it stands, and uses its `L`,
// `report`, `actionDone` and `actionFailed`.
extension Scripts {
    static let gmailNavKeyboard = #"""
        // MARK: The keyboard's row
        //
        // Gmail's cursor (a raised row, with its keyboard shortcuts on a blue bar beside it)
        // stays where it was when the keyboard is elsewhere (the sidebar, a field, another
        // app). The row that really has the keyboard gets an outline in the colour of Gmail's
        // cursor bar (`.PE.PF::before`, rgb(77, 144, 240)), so the two are told apart. WebKit
        // matches :focus-within only while the page has the keyboard and the window is active.
        const KEYBOARD_ROW = ['tr', '[role="row"]'].map(r => `[role="main"] [role="grid"] ${r}:focus-within`).join(', ');
        const keyboardRowStyle = document.createElement('style');
        keyboardRowStyle.dataset.maildesk = 'keyboardRow';
        keyboardRowStyle.textContent = `${KEYBOARD_ROW} {
          box-shadow: inset 0 0 0 1px rgb(77, 144, 240), rgba(60, 64, 67, .3) 0 1px 2px 0,
            rgba(60, 64, 67, .15) 0 1px 3px 1px !important; }`;
        document.documentElement.appendChild(keyboardRowStyle);

        // MARK: The row the keyboard was put on
        //
        // Kept for a moment after ⌘L (`focusMailList(true)`, only it: kept after the list drawn,
        // a slow page held a row the user had moved from meanwhile): Gmail moved the
        // keyboard to the row above afterwards, its cursor staying (seen after ⌘L, likely the
        // reading pane loading the conversation the ↑ of `gmailCursorTo` showed on the way).
        // Any key or click ends it; registered first, so before the keys below act.
        let held = null;
        const HOLD_MS = 1500;
        for (const type of ['keydown', 'pointerdown'])
          window.addEventListener(type, () => { held = null; }, { capture: true });

        // MARK: ⌘A
        //
        // ⌘A selects every conversation on the page while the list is what the user is in, as
        // in Mail, by Gmail's own select-all checkbox (found by the locator, checked by its
        // effect). Reading a conversation (or in the reading pane after clicking there: the
        // last click tells the list from the pane when both show), it selects the text of the
        // message clicked last, not the whole page with Gmail's menus and toolbars. Typing in a
        // field it is left alone. The page sees ⌘A before the Edit menu does, so the menu's
        // Select All runs whenever this leaves it.
        let clickedInList = true, lastClick = null;
        document.addEventListener('pointerdown', e => {
          lastClick = e.target instanceof Element ? e.target : null;
          const list = L.mailList(), area = list && L.scrollArea(list);
          if (!area || !(e.target instanceof Element)) { clickedInList = false; return; }
          // The list's rows, or its toolbar above them.
          const toolbar = !!e.target.closest('[role="main"]')
            && e.target.getBoundingClientRect().bottom <= area.getBoundingClientRect().top + 4;
          clickedInList = area.contains(e.target) || toolbar;
        }, { capture: true, passive: true });
        // Another folder or conversation (also from the sidebar): back to the list.
        window.addEventListener('hashchange', () => { clickedInList = true; });

        const typing = () => {
          const e = document.activeElement;
          return !!e && (e.isContentEditable || /^(input|textarea|select)$/i.test(e.tagName));
        };

        // Presses Gmail's select-all checkbox. Gmail then moves the keyboard to its Select button
        // (a focus ring on it after a key press looks out of place): the keyboard is put back
        // where it was, or nowhere.
        function pressSelectAll(box) {
          const before = document.activeElement;
          for (const type of ['mousedown', 'mouseup', 'click'])
            box.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
          const now = document.activeElement, button = box.closest('[role="button"]') || box;
          if (now && now !== before && (button.contains(now) || now.contains(button))) {
            if (before && before !== document.body && before.isConnected && typeof before.focus === 'function') before.focus();
            else now.blur();
          }
        }

        // Why Esc left the list alone though rows are ticked, for the log.
        const why = reason => report('selectAllBox', { outcome: 'failed', via: [reason] });

        // The mail list's sections on screen. Gmail's inbox types other than Default ("Unread
        // first", "Starred first", Multiple inboxes…) show a grid per section; the locator's
        // `mailList` is the first.
        function mailLists() {
          const main = document.querySelector('[role="main"]');
          if (!main) return [];
          return [...main.querySelectorAll('table[role="grid"], [role="grid"]')]
            .filter(g => g.getBoundingClientRect().height > 0 && g.querySelector('tr, [role="row"]'));
        }

        // The rows' checkboxes of every section, and how many are ticked.
        function allRowChecks() {
          const counts = mailLists().map(l => L.rowChecks(l));
          return { all: counts.reduce((n, c) => n + c.all, 0), ticked: counts.reduce((n, c) => n + c.ticked, 0) };
        }

        // What Gmail's select-all checkbox says: "true", "false" or "mixed"; null if it says
        // nothing (then the rows are counted).
        function selectAllState(box) {
          const value = box.getAttribute('aria-checked');
          return value === 'true' || value === 'false' || value === 'mixed' ? value : null;
        }

        // Ticks every row through Gmail's checkbox. "ok", or why not (left to the Edit menu).
        // Not every row's checkbox is one Gmail's ticks: a sponsored row in the list has one
        // that stays as it was, so "every box ticked" never came and a second press cleared
        // what the first had ticked. Done when Gmail's checkbox says all, or a press ticked more.
        function selectAllMail() {
          const list = L.mailList();
          if (!list) return 'no list';
          const result = L.selectAllBox();
          report('selectAllBox', result);
          if (!result.found) { actionFailed('selectAll', 'notFound'); return 'not found'; }
          const box = result.found;
          const all = () => {
            const rows = allRowChecks();
            return selectAllState(box) === 'true' || (rows.all > 0 && rows.ticked === rows.all);
          };
          if (all()) return 'ok';
          // Some rows ticked: Gmail's checkbox clears them first, so a second press ticks all.
          for (let i = 0; i < 2; i++) {
            const before = allRowChecks().ticked;
            pressSelectAll(box);
            if (all() || allRowChecks().ticked > before) return 'ok';
          }
          actionFailed('selectAll', 'noEffect');
          return 'no effect';
        }

        // The message to select in the conversation shown (its messages are found as the
        // loading cover's `drawn` finds them): the one clicked last, else the newest (Gmail
        // shows it unfolded at the end).
        function messageToSelect() {
          const conversations = [...document.querySelectorAll('[role="main"] [role="list"]')]
            .filter(l => l.querySelector(':scope > [role="listitem"]') && l.getBoundingClientRect().height > 0);
          if (!conversations.length) return null;
          const clicked = lastClick && lastClick.isConnected ? lastClick : null;
          let item = clicked && clicked.closest('[role="listitem"]');
          if (!item || !conversations.some(l => l.contains(item))) {
            const conversation = conversations.find(l => clicked && l.contains(clicked)) || conversations[0];
            const items = conversation.querySelectorAll(':scope > [role="listitem"]');
            item = items[items.length - 1];
          }
          return messageBody(item) || item;
        }

        // A message's text without its header: the largest block in it that holds no address
        // (Gmail marks the sender's and recipients' with `email`). Only lengths are compared.
        function messageBody(item) {
          let best = null, most = 0;
          for (const block of item.querySelectorAll('div')) {
            if (block.querySelector('[email]') || block.getBoundingClientRect().height === 0) continue;
            const length = (block.textContent || '').length;
            if (length > most) { best = block; most = length; }
          }
          return best;
        }

        function selectText(element) {
          const selection = window.getSelection();
          const range = document.createRange();
          range.selectNodeContents(element);
          selection.removeAllRanges();
          selection.addRange(range);
        }

        window.addEventListener('keydown', e => {
          if (!e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || e.repeat) return;
          if (e.code !== 'KeyA' && (e.key || '').toLowerCase() !== 'a') return;
          if (typing()) return;
          if (clickedInList && L.mailList()) {
            if (selectAllMail() === 'ok') { e.preventDefault(); e.stopPropagation(); actionDone('selectAll'); }
            return;
          }
          const message = messageToSelect();
          if (message) { selectText(message); e.preventDefault(); e.stopPropagation(); }
        }, { capture: true });

        // Esc clears the rows ticked in the list, by Gmail's select-all checkbox (with all
        // ticked it clears them; with some, it may tick the rest first: then pressed again).
        // Left to Gmail while typing, or while one of its menus or dialogs is open (Esc closes
        // those), and when nothing is ticked: as Gmail's checkbox says, if it says (a sponsored
        // row's checkbox counted as ticked made Esc tick everything, and the next clear it).
        function clearSelection() {
          const list = L.mailList();
          if (!list) return 'no list';
          const box = L.selectAllBox().found, state = box && selectAllState(box);
          if (state ? state === 'false' : allRowChecks().ticked === 0) return 'nothing ticked';
          // Only a menu or dialog the user can see: Gmail keeps closed ones in the page, some
          // laid out off screen or transparent.
          const shown = e => {
            const r = e.getBoundingClientRect();
            if (r.width <= 0 || r.height <= 0 || r.bottom <= 0 || r.right <= 0 || r.top >= innerHeight || r.left >= innerWidth) return false;
            for (let a = e; a; a = a.parentElement) {
              const style = getComputedStyle(a);
              if (style.visibility === 'hidden' || style.display === 'none' || +style.opacity === 0) return false;
            }
            return true;
          };
          if ([...document.querySelectorAll('[role="menu"], [role="dialog"], [role="listbox"]')].some(shown)) {
            why('escapeMenuOpen');
            return 'menu open';
          }
          const result = L.selectAllBox();
          report('selectAllBox', result);
          if (!result.found) { actionFailed('clearSelection', 'notFound'); return 'not found'; }
          const cleared = () => selectAllState(result.found) === 'false' || allRowChecks().ticked === 0;
          for (let i = 0; i < 2; i++) {
            const before = allRowChecks().ticked;
            pressSelectAll(result.found);
            if (cleared()) return 'ok';
            // Fewer ticked, though not none: the boxes left aren't ones Gmail's checkbox ticks.
            if (allRowChecks().ticked < before) return 'ok';
          }
          actionFailed('clearSelection', 'noEffect');
          return 'no effect';
        }

        window.addEventListener('keydown', e => {
          if (e.key !== 'Escape' || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || typing()) return;
          if (clearSelection() === 'ok') { e.preventDefault(); e.stopPropagation(); actionDone('clearSelection'); }
        }, { capture: true });

        // X on a conversation in the list (the keyboard on its row: a folder opened, ⌘L, or
        // the arrow keys) ticks or unticks it, by the row's own checkbox, as Gmail's `x` does
        // (that one only with Gmail's keyboard shortcuts on). ⇧↑ and ⇧↓ (⇧J ⇧K) extend or
        // shrink a run of ticked rows from where they were first pressed (its anchor), as Shift
        // with the arrows does in Mail: away from there they tick the next row, back toward it
        // they untick the last one, and the keyboard goes along; rows ticked outside the run are
        // unticked, as Mail's selection would be. ⇧⌘↑ and ⇧⌘↓ do the same but keep the rows
        // ticked before (macOS has no keyboard way to add to a selection; nothing in the list
        // uses these keys). Elsewhere these keys stay Gmail's.
        function focusedRow() {
          const active = document.activeElement;
          if (!active || active.matches('[role="checkbox"], input')) return null;
          if (!mailLists().some(l => l.contains(active))) return null;
          return active.closest('[role="row"], tr');
        }

        // A row's checkbox: exactly one, or it isn't clear which one ticks the row.
        function rowBox(row, action) {
          const boxes = row.querySelectorAll('[role="checkbox"], input[type="checkbox"]');
          if (boxes.length === 1) return boxes[0];
          actionFailed(action, boxes.length ? 'ambiguous' : 'notFound');
          return null;
        }

        const isTicked = box => box.getAttribute('aria-checked') === 'true' || box.checked === true;

        // Presses a row's checkbox as a click would. Gmail may move the keyboard to it: the
        // keyboard goes to `keep` (a row), for the next key.
        function pressRowBox(box, keep) {
          for (const type of ['mousedown', 'mouseup', 'click'])
            box.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
          if (keep.isConnected && document.activeElement !== keep) keep.focus({ preventScroll: true });
        }

        function toggleRow() {
          const row = focusedRow();
          if (!row) return 'no row';
          const box = rowBox(row, 'toggleRow');
          if (!box) return 'not found';
          const before = isTicked(box);
          pressRowBox(box, document.activeElement);
          if (isTicked(box) !== before) return 'ok';
          actionFailed('toggleRow', 'noEffect');
          return 'no effect';
        }

        // The run ⇧↑ ⇧↓ are extending: the row they started from (`anchor`) and the one the
        // keyboard is on (`head`). Another row focused (a click, the plain arrows, another page)
        // starts a new run there.
        let run = null;

        // Ticks or unticks a row's checkbox; false if it didn't change (or has no one checkbox).
        function setRowTicked(row, ticked) {
          const box = rowBox(row, 'tickRange');
          if (!box) return false;
          if (!row.hasAttribute('tabindex')) row.setAttribute('tabindex', '-1');
          if (isTicked(box) !== ticked) pressRowBox(box, row);
          if (isTicked(box) === ticked) return true;
          actionFailed('tickRange', 'noEffect');
          return false;
        }

        // One step of ⇧↓ (or ⇧↑; `keep`: with ⌘), on into the next section. At the first or last
        // row on the page the keyboard stays.
        function tickToward(down, keep) {
          const row = focusedRow();
          if (!row) return 'no row';
          const rows = mailLists().flatMap(l => [...l.querySelectorAll('[role="row"], tr')])
            .filter(r => r.getBoundingClientRect().height > 0);
          if (!run || run.head !== row || !rows.includes(run.anchor)) run = { anchor: row, head: row };
          const at = rows.indexOf(row), from = rows.indexOf(run.anchor);
          const next = rows[at + (down ? 1 : -1)];
          // Back toward the anchor: the head is unticked (the anchor itself never is).
          const shrinking = at !== from && (down ? from > at : from < at);
          if (!keep) {
            // Only the run stays ticked: from the anchor to where the keyboard goes.
            const end = next ? rows.indexOf(next) : at;
            const low = Math.min(from, end), high = Math.max(from, end);
            for (const [i, other] of rows.entries()) {
              if ((i >= low && i <= high) || other === row) continue;
              const boxes = other.querySelectorAll('[role="checkbox"], input[type="checkbox"]');
              if (boxes.length === 1 && isTicked(boxes[0]) && !setRowTicked(other, false)) return 'failed';
            }
          }
          if (shrinking) {
            if (!setRowTicked(row, false)) return 'failed';
          } else if (!setRowTicked(row, true)) {
            // The first step ticks the anchor too.
            return 'failed';
          }
          if (next) {
            // Gmail's own cursor (with its keyboard shortcuts on, a blue bar beside the row)
            // follows the checkbox pressed last, not the keyboard. A row that is ticked already
            // (going back toward the anchor, or over rows ticked before) gets its checkbox pressed
            // twice, staying ticked, to bring the cursor along.
            const box = rowBox(next, 'tickRange');
            if (!box) return 'failed';
            if (isTicked(box)) {
              pressRowBox(box, next);
              pressRowBox(box, next);
            }
            if (!setRowTicked(next, true)) return 'failed';
            next.focus({ preventScroll: true });
            next.scrollIntoView({ block: 'nearest' });
            run.head = next;
          }
          return 'ok';
        }

        // Gmail's ↑ or ↓, as if pressed: Gmail moves its cursor (and, beside the list, the
        // conversation shown) from where it is, and focuses that row; it takes them from a script.
        // Set while the script sends them: not the user's ↓ ↑, so not told to the tutorial.
        let sendingArrow = false;
        function sendArrow(up, on) {
          const init = { key: up ? 'ArrowUp' : 'ArrowDown', code: up ? 'ArrowUp' : 'ArrowDown',
                         keyCode: up ? 38 : 40, which: up ? 38 : 40, bubbles: true, cancelable: true };
          sendingArrow = true;
          try {
            on.dispatchEvent(new KeyboardEvent('keydown', init));
            on.dispatchEvent(new KeyboardEvent('keyup', init));
          } finally {
            sendingArrow = false;
          }
        }

        // J K (and ⌃N ⌃P) on a conversation: the next or previous one, as ↓ ↑ (for keyboards
        // without arrow keys; Gmail's own J K need its keyboard shortcuts on). Gmail's ↓ ↑ do
        // it, so its cursor comes along and the reading pane follows. Without a cursor yet
        // Gmail's first only shows it on the row: then one more. If Gmail ignores them, the
        // keyboard moves by focus. At the first or last row it stays.
        function moveRow(down) {
          const row = focusedRow();
          if (!row) return 'no row';
          const rows = mailLists().flatMap(l => [...l.querySelectorAll('[role="row"], tr')])
            .filter(r => r.getBoundingClientRect().height > 0);
          const at = rows.indexOf(row), next = rows[at + (down ? 1 : -1)];
          if (!next) return 'ok';
          const now = () => { const a = document.activeElement; return a ? rows.indexOf(a.closest('[role="row"], tr')) : -1; };
          for (let i = 0; i < 2 && now() === at; i++) sendArrow(!down, document.activeElement);
          if (now() === at) {
            if (!next.hasAttribute('tabindex')) next.setAttribute('tabindex', '-1');
            next.focus({ preventScroll: true });
            next.scrollIntoView({ block: 'nearest' });
          }
          return 'ok';
        }

        // Space (⇧Space) with the keyboard on a conversation scrolls the one shown beside the
        // list (the reading pane) a page down (up), as in Mail, the keyboard staying in the
        // list. The pane: the scroll area around a conversation's messages (a list of list
        // items) that holds no mail list. Without a pane, Space stays Gmail's.
        function scrollPane(up) {
          if (!focusedRow()) return 'no row';
          const main = document.querySelector('[role="main"]');
          const lists = mailLists();
          const shown = e => e.getBoundingClientRect().height > 0;
          const conversation = main && [...main.querySelectorAll('[role="list"]')].find(l =>
            shown(l) && l.querySelector('[role="listitem"]') && !lists.some(g => g.contains(l) || l.contains(g)));
          if (!conversation) return 'no pane';
          let area = conversation;
          while (area && area !== main.parentElement &&
                 !(/(auto|scroll)/.test(getComputedStyle(area).overflowY) && !lists.some(g => area.contains(g))))
            area = area.parentElement;
          if (!area || area === main.parentElement) { actionFailed('scrollPane', 'notFound'); return 'not found'; }
          area.scrollBy({ top: (up ? -1 : 1) * Math.max(40, area.clientHeight - 40), behavior: 'smooth' });
          return 'ok';
        }

        // The letter of a key: from the character, or with an input method that gives none
        // (Korean's, say) from the key's place on a US keyboard.
        function letter(e) {
          if (/^[a-z]$/i.test(e.key)) return e.key.toLowerCase();
          const place = /^Key([A-Z])$/.exec(e.code || '');
          return place && !/^[\x20-\x7e]$/.test(e.key) ? place[1].toLowerCase() : '';
        }

        // Return on a conversation in the list opens it, as a click on its subject would (Gmail's
        // own Enter does only with its keyboard shortcuts on): the widest cell of the row that
        // holds no control (not the checkbox, star, sender's link or hover buttons) is pressed.
        // In the split layout the conversation opens beside the list and the keyboard stays.
        function openRow() {
          const row = focusedRow();
          if (!row) return 'no row';
          const active = document.activeElement;
          if (active !== row && active.matches('[role="button"], button, a[href]')) return 'no row';
          const CONTROL = '[role="checkbox"], input, [role="button"], button, a[href]';
          const body = [...row.querySelectorAll('td, [role="gridcell"]')]
            .filter(c => c.getBoundingClientRect().width > 0 && !c.matches(CONTROL) && !c.querySelector(CONTROL))
            .sort((a, b) => b.getBoundingClientRect().width - a.getBoundingClientRect().width)[0];
          if (!body) { actionFailed('openRow', 'notFound'); return 'not found'; }
          for (const type of ['mousedown', 'mouseup', 'click'])
            body.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
          return 'ok';
        }

        window.addEventListener('keydown', e => {
          if (e.altKey || e.metaKey || typing()) return;
          const take = () => { e.preventDefault(); e.stopPropagation(); };
          const key = letter(e);
          if (e.ctrlKey) {
            // ⌃N ⌃P, as in macOS's text fields; held down they go on.
            if (!e.shiftKey && (key === 'n' || key === 'p') && moveRow(key === 'n') === 'ok') { take(); actionDone('moveRow', key === 'p'); }
            return;
          }
          if ((e.key === 'Enter' || key === 'o') && !e.shiftKey) {
            // Held down: opened once.
            if (e.repeat) { if (focusedRow()) take(); return; }
            if (openRow() === 'ok') { take(); actionDone('openRow'); }
          } else if (key === 'x' && !e.shiftKey) {
            // Held down: one toggle, not a flicker.
            if (e.repeat) { if (focusedRow()) take(); return; }
            if (toggleRow() === 'ok') { take(); actionDone('toggleRow'); }
          } else if (e.key === ' ') {
            // Held down it goes on scrolling.
            if (scrollPane(e.shiftKey) === 'ok') { take(); actionDone('scrollPane', e.shiftKey); }
          } else if ((key === 'j' || key === 'k') && !e.shiftKey) {
            if (moveRow(key === 'j') === 'ok') { take(); actionDone('moveRow', key !== 'j'); }
          } else if (e.shiftKey && (e.key === 'ArrowDown' || e.key === 'ArrowUp' || key === 'j' || key === 'k')) {
            // ⇧J ⇧K as ⇧↓ ⇧↑. Held down it goes on, row by row.
            const down = e.key === 'ArrowDown' || key === 'j';
            if (tickToward(down, false) === 'ok') { take(); actionDone('tickRange', !down); }
          } else if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && !sendingArrow && focusedRow()) {
            // ↓ ↑ are Gmail's own (they move its cursor): only told, for the tutorial.
            actionDone('moveRow', e.key === 'ArrowUp');
          }
        }, { capture: true });

        // ⇧⌘↑ ⇧⌘↓: as ⇧↑ ⇧↓, keeping the rows ticked before.
        window.addEventListener('keydown', e => {
          if (!e.metaKey || !e.shiftKey || e.altKey || e.ctrlKey || typing()) return;
          if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
          if (tickToward(e.key === 'ArrowDown', true) === 'ok') {
            e.preventDefault();
            e.stopPropagation();
            actionDone('tickRange', e.key === 'ArrowUp');
          }
        }, { capture: true });

        // ⌘F: Gmail's search field, its text selected to type over.
        function focusSearch() {
          const result = L.searchField();
          report('searchField', result);
          if (!result.found) { actionFailed('focusSearch', 'notFound'); return 'not found'; }
          result.found.focus();
          if (typeof result.found.select === 'function') result.found.select();
          if (document.activeElement === result.found) return 'ok';
          actionFailed('focusSearch', 'noEffect');
          return 'no effect';
        }

        // The first conversation on screen in the list: rows above the list's scroll area's top
        // are scrolled away.
        function firstRowOnScreen() {
          const list = L.mailList();
          if (!list) return null;
          const area = L.scrollArea(list), top = area ? area.getBoundingClientRect().top : 0;
          return [...list.querySelectorAll('[role="row"], tr')].find(r => {
            const rect = r.getBoundingClientRect();
            return rect.height > 0 && rect.bottom > top + 1;
          }) || null;
        }

        // The row the keyboard was on last in a list, for ⌘L to come back to. The keyboard on a
        // row (J K, ↑ ↓, ⌘L) also means the list is what the user is in again, for ⌘A: beside the
        // list the address doesn't change from one conversation to the next, so a click in the
        // reading pane before would otherwise still count.
        let lastRow = null;
        document.addEventListener('focusin', e => {
          const row = e.target instanceof Element && e.target.closest('[role="row"], tr');
          if (row && mailLists().some(l => l.contains(row))) {
            if (held && row !== held.row && performance.now() < held.until && held.row.isConnected) {
              held.row.focus({ preventScroll: true });
              return;
            }
            lastRow = row;
            clickedInList = true;
          }
        }, { capture: true });


        // The conversation ⌘L goes back to: the one the keyboard was on last if it is still
        // listed, else one Gmail marks selected, else the first ticked one.
        function selectedRow() {
          const lists = mailLists();
          const listed = r => r && r.isConnected && r.getBoundingClientRect().height > 0 &&
            lists.some(l => l.contains(r));
          if (listed(lastRow)) return lastRow;
          const rows = lists.flatMap(l => [...l.querySelectorAll('[role="row"], tr')]).filter(listed);
          return rows.find(r => r.getAttribute('aria-selected') === 'true')
            || rows.find(r => { const box = r.querySelector('[role="checkbox"], input[type="checkbox"]'); return box && isTicked(box); })
            || null;
        }

        // Gmail draws its focus (a border, and a bar beside the row) only on the row its own
        // cursor is on, which its ↑ ↓ move; a row focused by a script gets none, so the user
        // can't see where the keyboard is. So Gmail's ↑ ↓ are sent until its cursor is on the
        // row: the first moves it one step from wherever it was (and focuses that row), the
        // rest go toward the row. Gmail takes these keys synchronously. If it doesn't move (no
        // such handler, another layout), the row is only focused. True when Gmail's cursor
        // (or, without Gmail's keys, the focus) is on the row.
        function gmailCursorTo(row) {
          const rows = mailLists().flatMap(l => [...l.querySelectorAll('[role="row"], tr')])
            .filter(r => r.getBoundingClientRect().height > 0);
          const target = rows.indexOf(row);
          if (target < 0) return false;
          const at = () => { const a = document.activeElement; return a ? rows.indexOf(a.closest('[role="row"], tr')) : -1; };
          const arrow = up => sendArrow(up, document.activeElement || row);
          row.focus({ preventScroll: true });
          arrow(true);
          for (let i = 0; i <= rows.length; i++) {
            const now = at();
            if (now === target) return true;
            if (now < 0) return false;
            arrow(now > target);
            if (at() === now) return false;
          }
          return false;
        }

        // ⌘L (`selected`): the keyboard goes to the mail list, on the conversation selected
        // before or else the first on screen. After a folder opened from the sidebar: on the
        // first. Without a list it stays with the page.
        function focusMailList(selected) {
          if (!L.mailList()) return 'no list';
          const chosen = selected ? selectedRow() : null;
          const row = chosen || firstRowOnScreen();
          if (!row) return 'no rows';
          if (!row.hasAttribute('tabindex')) row.setAttribute('tabindex', '-1');
          if (!gmailCursorTo(row)) row.focus({ preventScroll: !chosen });
          if (chosen) row.scrollIntoView({ block: 'nearest' });
          if (document.activeElement !== row) return 'no effect';
          if (chosen) held = { row, until: performance.now() + HOLD_MS };
          return 'ok';
        }
        """#
}

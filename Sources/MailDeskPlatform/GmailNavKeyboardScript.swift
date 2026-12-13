import Foundation

// The mail list's keys (⌘A, Esc, Space, ⇧↑ ⇧↓, ⌘F, Tab from the sidebar), apart from the rest of
// `gmailNav` for length only: it is put into that script where it stands, and uses its `L`,
// `report`, `actionDone` and `actionFailed`.
extension Scripts {
    static let gmailNavKeyboard = #"""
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

        // Ticks every row through Gmail's checkbox. "ok", or why not (left to the Edit menu).
        function selectAllMail() {
          const list = L.mailList();
          if (!list) return 'no list';
          const result = L.selectAllBox();
          report('selectAllBox', result);
          if (!result.found) { actionFailed('selectAll', 'notFound'); return 'not found'; }
          const rows = allRowChecks;
          if (rows().all > 0 && rows().ticked === rows().all) return 'ok';
          // Some rows ticked: Gmail's checkbox clears them first, so a second press ticks all.
          for (let i = 0; i < 2 && rows().ticked < rows().all; i++) pressSelectAll(result.found);
          if (rows().ticked === rows().all) return 'ok';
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

        // Esc clears the rows ticked in the list, by Gmail's select-all checkbox (with some or
        // all ticked it clears them). Left to Gmail while typing, or while one of its menus or
        // dialogs is open (Esc closes those), and when nothing is ticked.
        function clearSelection() {
          const list = L.mailList();
          if (!list) return 'no list';
          if (allRowChecks().ticked === 0) return 'nothing ticked';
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
          pressSelectAll(result.found);
          if (allRowChecks().ticked === 0) return 'ok';
          actionFailed('clearSelection', 'noEffect');
          return 'no effect';
        }

        window.addEventListener('keydown', e => {
          if (e.key !== 'Escape' || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || typing()) return;
          if (clearSelection() === 'ok') { e.preventDefault(); e.stopPropagation(); actionDone('clearSelection'); }
        }, { capture: true });

        // Space on a conversation in the list (the keyboard on its row: Tab from the sidebar,
        // or Gmail's arrow keys) ticks or unticks it, by the row's own checkbox, as Gmail's `x`
        // does (that one only with Gmail's keyboard shortcuts on). ⇧↑ and ⇧↓ extend or
        // shrink a run of ticked rows from where they were first pressed (its anchor), as Shift
        // with the arrows does in Mail: away from there they tick the next row, back toward it
        // they untick the last one, and the keyboard goes along; rows ticked outside the run are
        // unticked, as Mail's selection would be. ⇧⌘↑ and ⇧⌘↓ do the same but keep the rows
        // ticked before (macOS has no keyboard way to add to a selection; nothing in the list
        // uses these keys). Elsewhere these keys stay Gmail's (Space
        // scrolls), and so does Space on the checkbox itself (it handles it).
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

        window.addEventListener('keydown', e => {
          if (e.ctrlKey || e.altKey || typing()) return;
          if (e.key === ' ' && !e.shiftKey && !e.metaKey) {
            // Held down: one toggle, not a flicker (nor Gmail's scroll).
            if (e.repeat) {
              if (focusedRow()) { e.preventDefault(); e.stopPropagation(); }
              return;
            }
            if (toggleRow() === 'ok') { e.preventDefault(); e.stopPropagation(); actionDone('toggleRow'); }
          } else if (e.shiftKey && (e.key === 'ArrowDown' || e.key === 'ArrowUp')) {
            // Held down it goes on, row by row.
            if (tickToward(e.key === 'ArrowDown', e.metaKey) === 'ok') {
              e.preventDefault();
              e.stopPropagation();
              actionDone('tickRange');
            }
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

        // Tab from the sidebar: the keyboard goes to the first conversation on screen in the
        // list (Gmail's rows take focus), or stays with the page where there is no list.
        function focusMailList() {
          const list = L.mailList();
          if (!list) return 'no list';
          const area = L.scrollArea(list), top = area ? area.getBoundingClientRect().top : 0;
          const rows = [...list.querySelectorAll('[role="row"], tr')].filter(r => {
            const rect = r.getBoundingClientRect();
            return rect.height > 0 && rect.bottom > top + 1;
          });
          const row = rows[0];
          if (!row) return 'no rows';
          if (!row.hasAttribute('tabindex')) row.setAttribute('tabindex', '-1');
          row.focus({ preventScroll: true });
          return document.activeElement === row ? 'ok' : 'no effect';
        }
        """#
}

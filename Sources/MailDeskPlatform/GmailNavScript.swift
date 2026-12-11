import WebKit

// Gmail's menu in the native sidebar: hidden in the page once a probe confirms the layout,
// reported to the app. Runs in its own content world, invisible to Gmail's scripts.
extension WKContentWorld {
    static let gmailNav = WKContentWorld.world(name: "MailDeskNav")
}

extension Scripts {
    static let gmailNavHandler = "mailDeskNav"

    /// Probes Gmail's layout, hides its menu only when the probe passes, and reports the menu.
    static func gmailNav(enabled: Bool) -> String {
        """
        (() => {
          if (window.__mailDeskNav) return;
          if (location.hostname !== 'mail.google.com' || new URLSearchParams(location.search).has('view')) return;

          const FOLDERS = ['#inbox', '#starred', '#snoozed', '#imp', '#sent', '#scheduled', '#drafts',
                           '#all', '#spam', '#trash', '#chats', '#category/', '#label/'];
          const SELECTOR = FOLDERS.map(h => `a[href*="${h}"]`).join(', ');
          const REQUIRED = ['#inbox', '#sent', '#drafts'];
          const HIDDEN = 'data-maildesk-hidden';
          const RAIL_MAX = 120, COLUMN_MIN = 150, COLUMN_MAX = 420;

          let enabled = \(enabled), column = null, rail = null, observer = null;
          let pollTimer = null, checkTimer = null, sendTimer = null, lastSent = '';

          const post = message => {
            try { window.webkit.messageHandlers.\(gmailNavHandler).postMessage(message); } catch (e) {}
          };
          const status = (value, reason) => post({ type: 'status', status: value, reason: reason || '' });
          const decode = h => { try { return decodeURIComponent(h.replace(/\\+/g, ' ')); } catch (e) { return h; } };
          const hashOf = a => { const h = a.getAttribute('href') || ''; const i = h.indexOf('#'); return i < 0 ? '' : h.slice(i); };
          const isFolder = h => FOLDERS.some(f => f.endsWith('/') ? h.startsWith(f) : (h === f || h.startsWith(f + '/')));
          const links = root => [...root.querySelectorAll(SELECTOR)]
            .filter(a => !a.closest('[role="banner"]') && isFolder(hashOf(a)));

          const style = document.createElement('style');
          style.textContent = `[${HIDDEN}] { display: none !important; }`;

          // The same structure the probe looks for, as CSS, so the menu is hidden from the first
          // frame instead of flashing. If the structure doesn't match, it matches nothing. :has()
          // is costly on a page that changes as often as Gmail's, so it is swapped for the
          // attribute rule once the probe has confirmed what it hides.
          const PREHIDE = ':has([role="main"]) > :is(div:has(a[href*="#sent"]):has(a[href*="#drafts"]), [role="navigation"]):not(:has([role="main"]))';
          // Gmail's menu button (left of the logo) only toggles the hidden menu, so it goes too.
          const MENU_BUTTON = '[role="banner"] [role="button"][data-ogmb]';
          const preStyle = document.createElement('style');
          preStyle.textContent = `${PREHIDE}, ${MENU_BUTTON} { display: none !important; }`;

          // Finds Gmail's menu column: the ancestor of the folder links that sits beside the main area.
          function probe() {
            const main = document.querySelector('[role="main"]');
            const found = links(document);
            if (!main || !found.length) return null;
            // Only the required folders locate the menu: links elsewhere (a message, a tab)
            // would pull the common ancestor up to the whole page.
            const anchors = found.filter(a => REQUIRED.includes(decode(hashOf(a))));
            if (!REQUIRED.every(h => anchors.some(a => decode(hashOf(a)) === h))) return null;
            let col = anchors[0];
            while (col && !anchors.every(l => col.contains(l))) col = col.parentElement;
            if (!col) return null;
            while (col.parentElement && !col.parentElement.contains(main)) col = col.parentElement;
            const parent = col.parentElement;
            if (!parent || col.contains(main) || main.contains(col)) return null;
            const r = [...parent.children].find(e => e !== col && e.getAttribute('role') === 'navigation' &&
                                                 !links(e).length);
            return { main, col, rail: r || null };
          }

          function geometryOK(p) {
            const c = p.col.getBoundingClientRect(), m = p.main.getBoundingClientRect();
            if (c.width < COLUMN_MIN || c.width > COLUMN_MAX || c.right > m.left + 4) return false;
            if (p.rail) {
              const r = p.rail.getBoundingClientRect();
              if (r.width > RAIL_MAX || r.right > m.left + 4) return false;
            }
            return true;
          }

          // The menu button: the one expandable button in the header placed before Gmail's logo.
          function menuButton(prehidden) {
            // Gmail has more than one banner and a second, off-screen logo link; use the logo on screen.
            const logo = [...document.querySelectorAll('[role="banner"] a[href*="#inbox"]')]
              .find(a => { const r = a.getBoundingClientRect(); return r.width > 0 && r.left >= 0; });
            const banner = logo && logo.closest('[role="banner"]');
            if (!banner) return null;
            const before = e => !!(e.compareDocumentPosition(logo) & Node.DOCUMENT_POSITION_FOLLOWING);
            const found = prehidden
              // Hidden by the early CSS, so it has no size to check; its place in the header must fit.
              ? [...banner.querySelectorAll(MENU_BUTTON)].filter(before)
              : [...banner.querySelectorAll('[role="button"][aria-expanded]')].filter(b => {
                  const r = b.getBoundingClientRect(), l = logo.getBoundingClientRect();
                  return before(b) && r.width > 0 && r.width <= 64 && r.right <= l.left + 4;
                });
            return found.length === 1 ? found[0] : null;
          }

          function hideMenuButton(prehidden) {
            const button = menuButton(prehidden);
            if (button && !button.hasAttribute(HIDDEN)) button.setAttribute(HIDDEN, '');
          }

          function show() {
            preStyle.remove();
            document.querySelectorAll(`[${HIDDEN}]`).forEach(e => e.removeAttribute(HIDDEN));
            observer && observer.disconnect();
            clearInterval(checkTimer);
            column = rail = observer = null;
          }

          function fail(reason) {
            show();
            clearInterval(pollTimer);
            status('unavailable', reason);
          }

          // Polls until Gmail has drawn its menu, then hides it if the layout checks out.
          function start() {
            clearInterval(pollTimer);
            status('pending');
            let tries = 0;
            pollTimer = setInterval(() => {
              if (!enabled) { clearInterval(pollTimer); return; }
              const p = probe();
              if (p && preStyle.isConnected) {
                clearInterval(pollTimer);
                adoptPrehide(p);
              } else if (p && geometryOK(p)) { clearInterval(pollTimer); activate(p); }
              else if (++tries > 60) fail('Gmail layout not recognized');
            }, 500);
          }

          // The CSS hid the menu early; keep that only if it hid exactly what the probe found.
          function adoptPrehide(p) {
            const hidden = [...document.querySelectorAll(PREHIDE)];
            const expected = [p.col, p.rail].filter(Boolean);
            const same = hidden.length === expected.length && expected.every(e => hidden.includes(e));
            if (!same || p.main.getBoundingClientRect().left > 40) {
              preStyle.remove();
              setTimeout(start, 50); // measure the visible layout the usual way
              return;
            }
            if (!style.isConnected) (document.head || document.documentElement).appendChild(style);
            column = p.col; rail = p.rail;
            column.setAttribute(HIDDEN, '');
            rail && rail.setAttribute(HIDDEN, '');
            hideMenuButton(true);
            preStyle.remove();
            watch();
          }

          function watch() {
            hideMenuButton(false);
            status('active');
            lastSent = '';
            send();
            observer = new MutationObserver(scheduleSend);
            observer.observe(column, { subtree: true, childList: true, characterData: true });
            checkTimer = setInterval(check, 3000);
          }

          async function activate(p) {
            const before = p.main.getBoundingClientRect().left;
            if (!style.isConnected) (document.head || document.documentElement).appendChild(style);
            column = p.col; rail = p.rail;
            column.setAttribute(HIDDEN, '');
            rail && rail.setAttribute(HIDDEN, '');
            await new Promise(r => setTimeout(r, 300));
            // Hiding must give the space to the mail list, or it only leaves a hole.
            if (!p.main.isConnected || p.main.getBoundingClientRect().left > before - 100) {
              fail('Gmail layout did not adapt');
              return;
            }
            watch();
          }

          // Gmail can rebuild its layout at any time: re-probe, and restore its menu on a mismatch.
          function stillValid() {
            const main = document.querySelector('[role="main"]');
            if (!column.isConnected || !main || !column.parentElement ||
                !column.parentElement.contains(main) || column.contains(main)) return false;
            const hashes = new Set(links(column).map(a => decode(hashOf(a))));
            return REQUIRED.every(h => hashes.has(h));
          }

          function check() {
            if (!enabled || !column) return;
            if (stillValid()) { hideMenuButton(false); return; }
            show();
            const p = probe();
            if (p && geometryOK(p)) activate(p); else start();
          }

          function rowOf(a) {
            let row = a;
            while (row.parentElement && row.parentElement !== column && links(row.parentElement).length === 1) row = row.parentElement;
            return row;
          }

          function countIn(row, a) {
            for (const e of row.querySelectorAll('*')) {
              if (e.children.length || a.contains(e)) continue;
              const t = (e.textContent || '').trim();
              if (/^\\d[\\d,.\\s]*$/.test(t)) return parseInt(t.replace(/\\D/g, ''), 10) || 0;
            }
            return 0;
          }

          function send() {
            if (!column) return;
            const seen = new Set();
            const items = [];
            for (const a of links(column)) {
              const hash = hashOf(a), key = decode(hash);
              if (seen.has(key)) continue;
              seen.add(key);
              const name = (a.textContent || '').trim() || a.getAttribute('title') || '';
              items.push({ hash, key, name: name.slice(0, 120), count: countIn(rowOf(a), a) });
            }
            const message = { type: 'tree', items, current: decode(location.hash || '#inbox'),
                              lang: document.documentElement.lang || '' };
            const json = JSON.stringify(message);
            if (json !== lastSent) { lastSent = json; post(message); }
          }

          function scheduleSend() {
            clearTimeout(sendTimer);
            sendTimer = setTimeout(send, 300);
          }

          // MARK: Reading pane and quick settings
          //
          // Gmail's quick settings panel holds the layout radios (data-reading-pane-mode, the same
          // in every language). The toolbar's layout buttons open that panel where the user can
          // see it, scroll to the radios and press one; the panel stays open. Don't do this with
          // the panel hidden: it still takes its width from the mail list, which shrinks and comes
          // back. So the current layout is only known once the panel has been open (by the
          // toolbar or the user), not at load. On an account with "Show reading pane" off Gmail
          // asks to reload instead; that is left to Gmail.

          const PANE_MODES = ['nosplit', 'vertical', 'horizontal'];
          const PANEL = '[role="menu"]:has(input[type="radio"][data-reading-pane-mode])';
          const sleep = ms => new Promise(r => setTimeout(r, ms));

          function press(el) {
            ['mousedown', 'mouseup', 'click'].forEach(t =>
              el.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window })));
          }

          async function waitFor(test, ms) {
            for (const end = Date.now() + ms; ; await sleep(100)) {
              const value = test();
              if (value || Date.now() > end) return value;
            }
          }

          // Exactly the three known modes in one visible radio group; anything else is not touched.
          // Gmail may keep an earlier copy of the panel, so groups are taken per panel, newest last.
          function paneRadios() {
            const groups = new Map();
            for (const r of document.querySelectorAll('input[type="radio"][data-reading-pane-mode]')) {
              const key = r.closest(PANEL) || document.body;
              if (!groups.has(key)) groups.set(key, []);
              groups.get(key).push(r);
            }
            const valid = [...groups.values()].filter(radios => {
              const modes = radios.map(r => r.getAttribute('data-reading-pane-mode'));
              return radios.length === 3 && PANE_MODES.every(m => modes.includes(m)) &&
                new Set(radios.map(r => r.name)).size === 1 && labelOf(radios[0]).getBoundingClientRect().height > 0;
            });
            return valid.length ? valid[valid.length - 1] : null;
          }

          // The radio itself is visually hidden; its label is what shows.
          const labelOf = radio => radio.closest('label') || radio.parentElement;

          // No radios (panel closed) means "unknown", not a change: the last mode read stays.
          let lastPane = null;
          function reportPane() {
            const radios = paneRadios();
            const checked = radios && radios.find(r => r.checked);
            const mode = checked && checked.getAttribute('data-reading-pane-mode');
            if (mode && mode !== lastPane) { lastPane = mode; post({ type: 'pane', mode }); }
          }
          // Follows changes made in the panel by the user, and reads it when the user opens it
          // (Gmail's gear, or the toolbar's).
          for (const type of ['change', 'click']) {
            document.addEventListener(type, e => {
              if (!(e.target instanceof Element)) return;
              if (e.target.closest(PANEL)) setTimeout(reportPane, 300);
              const button = settingsButton();
              if (type === 'click' && button && button.contains(e.target)) waitFor(paneRadios, 3000).then(reportPane);
            }, true);
          }

          // 'ok' or an error. One change at a time.
          let paneQueue = Promise.resolve();
          function setReadingPane(mode) {
            const run = paneQueue.then(() => pickPane(mode));
            paneQueue = run.catch(() => {});
            return run;
          }

          async function pickPane(mode) {
            if (!PANE_MODES.includes(mode)) return 'unknown mode';
            const button = settingsButton();
            if (!button) return "Gmail's settings button was not found";
            if (button.getAttribute('aria-expanded') !== 'true') press(button);
            // The panel is built on first use, which can be slow right after Gmail loads.
            const radios = await waitFor(paneRadios, 6000);
            if (!radios) return "Gmail's reading pane options were not found";
            reportPane();
            const target = radios.find(r => r.getAttribute('data-reading-pane-mode') === mode);
            labelOf(target).scrollIntoView({ block: 'center', behavior: 'smooth' });
            // Long enough to see where the click lands.
            await sleep(450);
            if (!target.checked) {
              press(target);
              await waitFor(() => target.checked, 2000);
              reportPane();
            }
            // The panel stays open: the user sees the choice and closes it as in Gmail.
            return 'ok';
          }

          // Gmail's quick settings button: the only menu button in the header without aria-controls.
          function settingsButton() {
            const found = [...document.querySelectorAll('[role="banner"] a[role="button"][aria-haspopup="true"]:not([aria-controls])')]
              .filter(e => e.getBoundingClientRect().width > 0);
            return found.length === 1 ? found[0] : null;
          }

          // Opens Gmail's quick settings panel, as its gear button does, and scrolls its reading
          // pane options (radios with data-reading-pane-mode, the same in every language) into view.
          // Falls back to the Inbox settings page when the button isn't recognized.
          async function showQuickSettings() {
            const button = settingsButton();
            if (!button) return showReadingPaneSetting();
            if (button.getAttribute('aria-expanded') !== 'true') press(button);
            for (const end = Date.now() + 4000; Date.now() < end; await new Promise(r => setTimeout(r, 150))) {
              const radio = document.querySelector('[role="menu"] input[type="radio"][data-reading-pane-mode]');
              // The radio itself is visually hidden; scroll its visible label instead.
              const label = radio && (radio.closest('label') || radio.parentElement);
              if (label && label.getBoundingClientRect().height > 0) {
                label.scrollIntoView({ block: 'center', behavior: 'smooth' });
                return 'ok';
              }
            }
            return 'opened';
          }

          // Scrolls the setting's row into view, focuses it and flashes it so the eye lands on it.
          function revealRow(row, target) {
            row.scrollIntoView({ block: 'center', behavior: 'smooth' });
            target.focus({ preventScroll: true });
            const before = row.style.backgroundColor, transition = row.style.transition;
            row.style.transition = 'background-color 0.6s ease';
            row.style.backgroundColor = 'rgba(66, 133, 244, 0.18)';
            setTimeout(() => { row.style.backgroundColor = before; }, 1600);
            setTimeout(() => { row.style.transition = transition; }, 2400);
          }

          // "Desktop notifications" on the General tab: radios named sx_ten in every language,
          // "^u,^i" is new mail notifications on, "" off. Gmail may take a while to build the tab.
          async function showNotificationSetting() {
            if (!location.hash.startsWith('#settings/general')) location.hash = '#settings/general';
            let radios = null;
            for (const end = Date.now() + 20000; Date.now() < end && !radios; await new Promise(r => setTimeout(r, 200))) {
              const found = [...document.querySelectorAll('[role="main"] input[type="radio"][name="sx_ten"]')];
              if (found.length >= 2 && found.some(r => r.value === '') && found[0].getBoundingClientRect().height > 0) radios = found;
            }
            if (!radios) return 'not found';
            const target = radios.find(r => r.value === '^u,^i') || radios.find(r => r.value !== '') || radios[0];
            revealRow(target.closest('tr') || target.parentElement, target);
            return 'ok';
          }

          async function showReadingPaneSetting() {
            if (!location.hash.startsWith('#settings/inbox')) location.hash = '#settings/inbox';
            let radios = null;
            for (const end = Date.now() + 8000; Date.now() < end && !radios; await new Promise(r => setTimeout(r, 150))) {
              const found = [...document.querySelectorAll('[role="main"] input[type="radio"][name="spsm"]')];
              const values = found.map(r => r.value).sort().join();
              if (found.length === 3 && values === '0,1,2' && found[0].getBoundingClientRect().height > 0) radios = found;
            }
            if (!radios) return 'not found';
            const checked = radios.find(r => r.checked) || radios[0];
            const row = checked.closest('tr') || checked.parentElement;
            // The position radios stay disabled until "Show reading pane" is ticked, so that
            // checkbox gets the focus while it is off.
            const toggle = row.querySelector('input[type="checkbox"]');
            const target = toggle && !toggle.checked ? toggle : checked;
            revealRow(row, target);
            return 'ok';
          }

          window.addEventListener('hashchange', () => {
            post({ type: 'location', current: decode(location.hash || '#inbox') });
          });

          window.__mailDeskNav = {
            showQuickSettings,
            showReadingPaneSetting,
            showNotificationSetting,
            setReadingPane,
            setEnabled(value) {
              enabled = value;
              if (enabled) start(); else { clearInterval(pollTimer); show(); status('disabled'); }
            },
          };
          if (enabled) {
            document.documentElement.appendChild(preStyle);
            start();
          } else {
            status('disabled');
          }
        })();
        """
    }
}

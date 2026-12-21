import WebKit

// Gmail's menu in the native sidebar: hidden in the page once a probe confirms the layout,
// reported to the app. Runs in its own content world, invisible to Gmail's scripts.
extension WKContentWorld {
    static let gmailNav = WKContentWorld.world(name: "MailDeskNav")
}

extension Scripts {
    static let gmailNavHandler = "mailDeskNav"

    // One JavaScript string: the function is as long as the script.
    // swiftlint:disable function_body_length
    /// Probes Gmail's layout, hides its menu only when the probe passes, and reports the menu.
    /// Elements Gmail draws without a structure to go by (header buttons, settings radios) are
    /// found by `pageLocator`; `memory` is its remembered fingerprints (`pageMemoryLiteral`),
    /// `buttons` the extensions' action bar buttons (`actionBarLiteral`).
    static func gmailNav(enabled: Bool, memory: String = "{}", buttons: String = "[]") -> String {
        #"""
        (() => {
          if (window.__mailDeskNav) return;
          if (location.hostname !== 'mail.google.com' || new URLSearchParams(location.search).has('view')) return;

          \#(pageLocator)
          const L = MailDeskLocator;
          const memory = \#(memory);
          // Extensions' buttons for Gmail's action bar (`gmailActionBar`).
          const actionBarButtons = \#(buttons);

          const FOLDERS = ['#inbox', '#starred', '#snoozed', '#imp', '#sent', '#scheduled', '#drafts',
                           '#all', '#spam', '#trash', '#chats', '#category/', '#label/'];
          const SELECTOR = FOLDERS.map(h => `a[href*="${h}"]`).join(', ');
          const REQUIRED = ['#inbox', '#sent', '#drafts'];
          const HIDDEN = 'data-maildesk-hidden';
          const RAIL_MAX = 120, COLUMN_MIN = 150, COLUMN_MAX = 420;
          const RETRY_FIRST = 5000, RETRY_MAX = 120000;

          let enabled = \#(enabled), column = null, rail = null, observer = null;
          let pollTimer = null, checkTimer = null, sendTimer = null, retryTimer = null, lastSent = '';
          let retryDelay = RETRY_FIRST;
          // While "More" is unfolded for a moment to open a folder in it (`openFolder`), the
          // menu isn't reported: its hidden labels would flash in the sidebar.
          let holdSend = false;
          // Columns whose hiding didn't give their space to the mail list: not tried again.
          const rejected = new WeakSet();

          const post = message => {
            try { window.webkit.messageHandlers.\#(gmailNavHandler).postMessage(message); } catch (e) {}
          };
          const status = (value, reason) => post({ type: 'status', status: value, reason: reason || '' });
          const decode = h => { try { return decodeURIComponent(h.replace(/\+/g, ' ')); } catch (e) { return h; } };
          const hashOf = a => { const h = a.getAttribute('href') || ''; const i = h.indexOf('#'); return i < 0 ? '' : h.slice(i); };
          const isFolder = h => FOLDERS.some(f => f.endsWith('/') ? h.startsWith(f) : (h === f || h.startsWith(f + '/')));
          const links = root => [...root.querySelectorAll(SELECTOR)]
            .filter(a => !a.closest('[role="banner"]') && isFolder(hashOf(a)));

          // MARK: What the locator found

          // How a search went, for the app's log; only when it changed.
          const reported = {};
          function report(element, result, outcome) {
            const value = outcome || result.outcome;
            const key = value + ':' + result.via.join();
            if (reported[element] === key) return;
            reported[element] = key;
            post({ type: 'locate', element, outcome: value, via: result.via });
          }

          // Something the user asked for didn't work, likely because Gmail changed: the app
          // offers to report it (action and reason are the script's own words, letters only).
          function actionFailed(action, reason) { post({ type: 'actionFailed', action, reason }); }
          // It did work (the tutorial waits for some).
          function actionDone(action, backward) { post(backward ? { type: 'actionDone', action, backward: true } : { type: 'actionDone', action }); }

          // A verified element: remembered here and by the app, so it is recognized after Gmail
          // changes its markup. Once per page load is enough (its place changes as it scrolls).
          const learned = new Set();
          function learn(element, e) {
            if (learned.has(element)) return;
            learned.add(element);
            const print = L.fingerprint(e);
            memory[element] = print;
            post({ type: 'learned', element, fingerprint: print });
          }

          // MARK: Gmail's menu

          const style = document.createElement('style');
          style.textContent = `[${HIDDEN}] { display: none !important; }`;

          // The same structure the probe looks for, as CSS, so the menu is hidden from the first
          // frame instead of flashing. If the structure doesn't match, it matches nothing. :has()
          // is costly on a page that changes as often as Gmail's, so it is swapped for the
          // attribute rule once the probe has confirmed what it hides.
          const PREHIDE = ':has([role="main"]) > :is(div:has(a[href*="#sent"]):has(a[href*="#drafts"]), [role="navigation"]):not(:has([role="main"]))';
          // Gmail's menu button (left of the logo) only toggles the hidden menu, so it goes too.
          // Only for the first frame; afterwards the locator finds it by more than this attribute.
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
            if (!parent || col.contains(main) || main.contains(col) || rejected.has(col)) return null;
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

          function hideMenuButton(prehidden) {
            // Already hidden: it has no size now, so looking again would find nothing.
            if (document.querySelector(`[role="banner"] [${HIDDEN}]`)) return;
            const result = L.menuButton(memory.menuButton, prehidden);
            report('menuButton', result);
            if (!result.found) return;
            // Hidden early it has no place or size; the fingerprint compares without them.
            learn('menuButton', result.found);
            result.found.setAttribute(HIDDEN, '');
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
            scheduleRetry();
          }

          // Gmail may draw its menu late or rebuild its layout. Look again now and then, quietly
          // (nothing is hidden until a probe passes), less often each time.
          function scheduleRetry() {
            clearTimeout(retryTimer);
            retryTimer = setTimeout(() => {
              if (!enabled || column) return;
              const p = probe();
              if (p && geometryOK(p)) { retryDelay = RETRY_FIRST; activate(p); }
              else { retryDelay = Math.min(retryDelay * 2, RETRY_MAX); scheduleRetry(); }
            }, retryDelay);
          }

          // Polls until Gmail has drawn its menu, then hides it if the layout checks out.
          function start() {
            clearInterval(pollTimer);
            clearTimeout(retryTimer);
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
            retryDelay = RETRY_FIRST;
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
              rejected.add(p.col);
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

          // A page out of sight isn't checked (WebKit slows its timers anyway); it is when it
          // comes back.
          function check() {
            if (!enabled || !column || document.hidden) return;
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
              if (/^\d[\d,.\s]*$/.test(t)) return parseInt(t.replace(/\D/g, ''), 10) || 0;
            }
            return 0;
          }

          function send() {
            if (!column || holdSend) return;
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
          // Gmail's quick settings panel holds the layout radios. The toolbar's layout buttons open
          // that panel where the user can see it, scroll to the radios and press one; the panel
          // stays open. Don't do this with the panel hidden: it still takes its width from the mail
          // list, which shrinks and comes back. So the current layout is only known once the panel
          // has been open (by the toolbar or the user), not at load. On an account with "Show
          // reading pane" off Gmail asks to reload instead; that is left to Gmail.

          const sleep = ms => new Promise(r => setTimeout(r, ms));

          function press(e) {
            ['mousedown', 'mouseup', 'click'].forEach(t =>
              e.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window })));
          }

          async function waitFor(test, ms) {
            for (const end = Date.now() + ms; ; await sleep(100)) {
              const value = test();
              if (value || Date.now() > end) return value;
            }
          }

          function paneOptions() {
            const result = L.readingPaneOptions(memory.readingPaneOptions);
            if (result.found) learn('readingPaneOptions', result.found.radios[0]);
            return result;
          }

          // No radios (panel closed) means "unknown", not a change: the last mode read stays.
          let lastPane = null;
          function reportPane() {
            const pane = paneOptions().found;
            const checked = pane && pane.radios.find(r => r.checked);
            const mode = checked && pane.modeOf(checked);
            if (mode && mode !== lastPane) { lastPane = mode; post({ type: 'pane', mode }); }
          }

          // The gear button found last, while it is still in the page.
          let gear = null;
          function settingsButton() {
            if (gear && gear.isConnected) return { found: gear, outcome: 'found', via: ['known'], ranked: [] };
            const result = L.settingsButton(memory.settingsButton);
            report('settingsButton', result);
            return result;
          }

          // Opens the quick settings panel and waits for its layout radios. A button is trusted
          // only once pressing it showed them; of near-tied candidates the first two are tried,
          // each closed again when it wasn't the one.
          // Returns { pane } when open with the radios, { opened } when a found button opened
          // something without recognized radios, or {} when no button was found.
          async function openSettingsPanel() {
            const result = settingsButton();
            const tries = result.found ? [result.found]
              : result.outcome === 'ambiguous' ? result.ranked.slice(0, 2).map(r => r.candidate) : [];
            for (const button of tries) {
              const wasOpen = button.getAttribute('aria-expanded') === 'true';
              if (!wasOpen) press(button);
              // The panel is built on first use, which can be slow right after Gmail loads.
              const pane = await waitFor(() => paneOptions().found, tries.length > 1 ? 3000 : 6000);
              if (pane) {
                gear = button;
                learn('settingsButton', button);
                report('readingPaneOptions', paneOptions());
                return { pane };
              }
              if (tries.length === 1) {
                report('readingPaneOptions', paneOptions());
                return { opened: !wasOpen };
              }
              report('settingsButton', result, 'failed');
              if (!wasOpen) press(button);
            }
            return {};
          }

          // Follows changes made in the panel by the user, and reads it when the user opens it
          // (Gmail's gear, or the toolbar's).
          for (const type of ['change', 'click']) {
            document.addEventListener(type, e => {
              if (!(e.target instanceof Element)) return;
              if (e.target.closest('[role="menu"], [role="dialog"]')) setTimeout(reportPane, 300);
              if (type !== 'click' || !e.target.closest('[role="banner"], header')) return;
              const button = gear && gear.isConnected ? gear : L.settingsButton(memory.settingsButton).found;
              if (button && button.contains(e.target)) waitFor(() => paneOptions().found, 3000).then(reportPane);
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
            if (!L.PANE_MODES.includes(mode)) return 'unknown mode';
            const { pane } = await openSettingsPanel();
            if (!pane) { actionFailed('readingPane', 'notFound'); return "Gmail's reading pane options were not found"; }
            reportPane();
            const target = pane.radios.find(r => pane.modeOf(r) === mode);
            L.radioLabel(target).scrollIntoView({ block: 'center', behavior: 'smooth' });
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

          // Opens Gmail's quick settings panel, as its gear button does, and scrolls its reading
          // pane options into view. Falls back to the Inbox settings page when no button is found.
          async function showQuickSettings() {
            const { pane, opened } = await openSettingsPanel();
            if (pane) {
              // The radio itself is visually hidden; scroll its visible label instead.
              L.radioLabel(pane.radios[0]).scrollIntoView({ block: 'center', behavior: 'smooth' });
              return 'ok';
            }
            return opened ? 'opened' : showReadingPaneSetting();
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

          // "Desktop notifications" on the General tab. Gmail may take a while to build the tab.
          async function showNotificationSetting() {
            if (!location.hash.startsWith('#settings/general')) location.hash = '#settings/general';
            let result = null;
            for (const end = Date.now() + 20000; Date.now() < end; await sleep(200)) {
              const main = document.querySelector('[role="main"]') || document;
              result = L.notificationOptions(main, memory.notificationOptions, false);
              if (result.found) break;
            }
            report('notificationOptions', result);
            if (!result.found) return 'not found';
            const group = result.found;
            learn('notificationOptions', group.radios[0]);
            revealRow(group.row, group.on || group.radios[0]);
            return 'ok';
          }

          async function showReadingPaneSetting() {
            if (!location.hash.startsWith('#settings/inbox')) location.hash = '#settings/inbox';
            let setting = null;
            for (const end = Date.now() + 8000; Date.now() < end && !setting; await sleep(150)) {
              setting = L.readingPaneSetting(document.querySelector('[role="main"]') || document).found;
            }
            if (!setting) return 'not found';
            const checked = setting.radios.find(r => r.checked) || setting.radios[0];
            // The position radios stay disabled until "Show reading pane" is ticked, so that
            // checkbox gets the focus while it is off.
            const toggle = setting.row.querySelector('input[type="checkbox"]');
            revealRow(setting.row, toggle && !toggle.checked ? toggle : checked);
            return 'ok';
          }

          document.addEventListener('visibilitychange', check);

          // MARK: When the mail list is drawn
          //
          // The app covers the page while it loads. Rows of Gmail's mail list (a grid) or of a
          // conversation (a list) on screen are the sign it is drawn; one frame later they are
          // painted. Anything else (an empty folder, settings) is left to the probe's "active",
          // which the app follows a second later.
          (() => {
            const ROWS = '[role="grid"] [role="row"], [role="grid"] tr, [role="list"] > [role="listitem"]';
            const started = Date.now();
            const timer = setInterval(() => {
              if (Date.now() - started > 30000) { clearInterval(timer); return; }
              const main = document.querySelector('[role="main"]');
              if (!main) return;
              const rows = main.querySelectorAll(ROWS);
              let shown = false;
              for (let i = 0; i < rows.length && i < 20 && !shown; i++) shown = rows[i].getBoundingClientRect().height > 0;
              if (!shown) return;
              clearInterval(timer);
              // A page out of sight draws no frames: don't wait for one.
              let sent = false;
              const done = () => {
                if (sent) return;
                sent = true;
                // As after a folder opened from the sidebar, the keyboard starts on the list's
                // first conversation, unless the user is typing somewhere already. Not only when
                // nothing is focused: a reload finds Gmail's own empty focus holder (a div with
                // tabindex 0, outside the list) focused. Nor when the keyboard is on a row of the
                // list already: on a slow page the user (or a click) got there first, and was
                // taken back to the first row (seen on CI, where the tests had moved it).
                const active = document.activeElement;
                const typing = active && active.matches('input, textarea, select, [contenteditable]:not([contenteditable="false"])');
                const onRow = active && active.closest('[role="main"] [role="grid"] [role="row"], [role="main"] [role="grid"] tr');
                if (!typing && !onRow) focusMailList(false);
                post({ type: 'drawn' });
              };
              requestAnimationFrame(() => setTimeout(done, 0));
              setTimeout(done, 300);
            }, 100);
          })();

          // MARK: Pages of the mail list
          //
          // Gmail shows its mail list a page at a time, and its pager is a pair of small arrows
          // far from where the list ends. So the end of the list gets a button for older mail
          // and its top one for newer mail, and the app is told where the list is (its range,
          // which pages there are) for the toolbar. Pages are turned by the address, as Gmail's
          // own buttons do (`#inbox/p2`, `#search/…/p3`): it doesn't change with Gmail's markup.
          // Gmail's buttons (found by the locator) say which pages there are, else the range's
          // numbers; they are pressed only where the address doesn't turn the page.
          const MORE = 'data-maildesk-pager';
          const PAGER_TEXT = {
            en: { older: 'Older mail', newer: 'Newer mail', loading: 'Loading…' },
            ko: { older: '이전 메일 보기', newer: '최근 메일 보기', loading: '불러오는 중…' },
            ru: { older: 'Более старые письма', newer: 'Более новые письма', loading: 'Загрузка…' },
          };
          const pagerText = key => (PAGER_TEXT[(document.documentElement.lang || 'en').slice(0, 2)] || PAGER_TEXT.en)[key];
          const pagerStyle = document.createElement('style');
          // Important: Gmail's own rules for buttons and its list's flex layout would win otherwise.
          pagerStyle.textContent = `
            button[${MORE}] { display: block !important; flex: none !important; box-sizing: border-box !important;
              width: calc(100% - 32px) !important; height: 40px !important; min-height: 40px !important;
              margin: 12px 16px !important; padding: 0 16px !important; border-radius: 8px !important;
              border: 1px solid rgba(128, 128, 128, .35) !important; background: transparent !important;
              color: inherit !important; font: 500 14px -apple-system, BlinkMacSystemFont, sans-serif !important;
              cursor: pointer; opacity: .85; }
            button[${MORE}]:hover { background: rgba(128, 128, 128, .12) !important; opacity: 1; }
            button[${MORE}]:disabled { cursor: default; opacity: .5; }`;
          let paging = false;

          // The list's address and page: `#inbox/p3` is page 3 of `#inbox`. Not a conversation
          // (`#inbox/<its id>`, `#search/<query>/<its id>`), settings or a message being written.
          function pageRoute(hash) {
            const m = /^(#[^?]+?)(?:\/p(\d+))?$/.exec(hash || '');
            if (!m) return null;
            const base = m[1], parts = base.slice(1).split('/'), last = parts[parts.length - 1];
            if (/^(settings|compose|create|contacts)/.test(parts[0])) return null;
            // A view that needs a name (`#label/p2` is the label "p2", not page 2 of nothing).
            if (parts.length === 1 && /^(label|category|search|advanced-search)$/.test(parts[0])) return null;
            if (/^(search|advanced-search)$/.test(parts[0])) { if (parts.length !== 2) return null; }
            else if (parts.length > 1 && /^[A-Za-z0-9_-]{16,}$/.test(last) && /[A-Z]/.test(last) && /[a-z]/.test(last)) return null;
            return { base, page: m[2] ? Math.max(1, +m[2]) : 1 };
          }
          const routeTo = (route, page) => route.base + (page > 1 ? '/p' + page : '');
          // Whether the address turns pages here: unknown until tried; false once it didn't.
          let routing = null;

          // Found once per list shown (looked at again whenever the page may have changed).
          let found = null;
          function pager() {
            const list = L.mailList();
            if (!list) return null;
            if (!found || found.list !== list || (found.older && !(found.older.isConnected && found.newer.isConnected))) {
              const area = L.scrollArea(list);
              const result = area ? L.pagerButtons(memory.olderPageButton) : { found: null, outcome: 'none', via: [] };
              report('olderPageButton', result);
              found = result.found ? { list, area, ...result.found } : { list, area, older: null, range: area && L.pagerRange() };
            }
            const p = found;
            if (p.older) return { ...p, hasOlder: !L.isDisabled(p.older), hasNewer: !L.isDisabled(p.newer) };
            // No buttons: the range's numbers, where the address can turn the page.
            const numbers = p.area && p.range && p.range.isConnected && pageRoute(location.hash) && routing !== false
              ? L.rangeNumbers(p.range.textContent || '') : null;
            if (!numbers) return null;
            return { ...p, hasNewer: numbers.first > 1,
                     hasOlder: numbers.total === null ? numbers.last - numbers.first >= 19 : numbers.last < numbers.total };
          }

          function moreButton(p, dir) {
            const which = dir > 0 ? 'older' : 'newer';
            let b = p.area.querySelector(`:scope > [${MORE}="${which}"]`);
            if (!b) {
              b = document.createElement('button');
              b.type = 'button';
              b.setAttribute(MORE, which);
              b.addEventListener('click', () => turnPage(dir > 0));
              if (dir > 0) p.area.appendChild(b); else p.area.insertBefore(b, p.area.firstChild);
            }
            const text = paging ? pagerText('loading') : (dir > 0 ? pagerText('older') + ' ›' : '‹ ' + pagerText('newer'));
            if (b.textContent !== text) b.textContent = text;
            b.disabled = paging;
            return b;
          }

          // The buttons in the list, and the state for the app, sent when it changed.
          let lastPager = '';
          function updatePager() {
            const p = pager();
            for (const b of document.querySelectorAll(`[${MORE}]`))
              if (!p || b.parentElement !== p.area) b.remove();
            if (p) {
              if (!pagerStyle.isConnected) document.documentElement.appendChild(pagerStyle);
              const older = p.hasOlder, newer = p.hasNewer;
              if (older) moreButton(p, 1); else p.area.querySelector(`:scope > [${MORE}="older"]`)?.remove();
              if (newer) moreButton(p, -1); else p.area.querySelector(`:scope > [${MORE}="newer"]`)?.remove();
            }
            const range = p && p.range && p.range.isConnected ? (p.range.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 80) : '';
            const message = p ? { type: 'pager', range, older: p.hasOlder, newer: p.hasNewer } : { type: 'pager' };
            const key = JSON.stringify(message);
            if (key !== lastPager) { lastPager = key; post(message); }
          }

          // Turns the page by the address (else Gmail's button) and waits for the other page's
          // list, shown from the top (Gmail keeps a page it showed before where it was left).
          async function turnPage(older) {
            const p = pager();
            if (paging) return 'busy';
            if (!p) { actionFailed('turnPage', 'notFound'); return 'not found'; }
            if (!(older ? p.hasOlder : p.hasNewer)) return 'disabled';
            paging = true;
            updatePager();
            const before = p.list;
            const newList = ms => waitFor(() => { const l = L.mailList(); return l && l !== before ? l : null; }, ms);
            let list = null;
            const route = routing !== false && pageRoute(location.hash);
            if (route) {
              location.hash = routeTo(route, route.page + (older ? 1 : -1));
              list = await newList(routing ? 6000 : 3000);
              routing = !!list;
            }
            const button = older ? p.older : p.newer;
            if (!list && button) {
              press(button);
              list = await newList(6000);
              // The button did what it is for: remember it.
              if (list && older) learn('olderPageButton', p.older);
            }
            if (list) { const area = L.scrollArea(list); if (area) area.scrollTop = 0; }
            paging = false;
            updatePager();
            if (list) actionDone('turnPage', !older); else actionFailed('turnPage', 'noNewPage');
            return list ? 'ok' : 'no new page';
          }

          \#(gmailNavKeyboard)

          \#(gmailActionBar)

          // MARK: Read and unread

          // As Mail's ⇧⌘U: what is selected (or open) becomes read if any of it is unread, else
          // unread. Gmail's toolbar already offers exactly that one of its two buttons.
          function toggleRead() {
            for (const read of [true, false]) {
              const result = L.readButton(read);
              if (!result.found) continue;
              report('readButton', result);
              for (const type of ['mousedown', 'mouseup', 'click'])
                result.found.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
              actionDone('toggleRead');
              return read ? 'read' : 'unread';
            }
            report('readButton', { outcome: 'none', via: [] });
            // Without anything ticked or open Gmail offers neither: nothing went wrong.
            const list = L.mailList();
            if ((list && L.rowChecks(list).ticked > 0) || messageToSelect()) actionFailed('toggleRead', 'notFound');
            return 'not found';
          }

          // Gmail changes the list on its own (a folder, a search, new mail): look again now and
          // then, and soon after anything that may have changed it.
          setInterval(updatePager, 2000);
          const soon = () => { for (const ms of [300, 1000, 2500]) setTimeout(updatePager, ms); };
          window.addEventListener('hashchange', soon);
          soon();

          window.addEventListener('hashchange', () => {
            post({ type: 'location', current: decode(location.hash || '#inbox') });
          });

          // MARK: Opening a folder
          //
          // Gmail opens some folders only from its menu's link: on a page just loaded it ignores
          // `location.hash` set to Important (`#imp`, seen on two accounts; the page doesn't
          // change) until that folder has been opened by its link once. So a folder is opened by
          // clicking its link in Gmail's menu (hidden, still in the page), unfolding Gmail's
          // "More" for a moment when it is folded there (its links are then not in the page at
          // all); the address is the fallback.
          const SYSTEM = FOLDERS.filter(f => !f.endsWith('/'));
          const isMenuFolder = h => SYSTEM.includes(h) || /^#(label|category)\/./.test(h);

          function menuLink(want) {
            return column && column.isConnected ? links(column).find(a => decode(hashOf(a)) === want) : null;
          }

          // "More": a button in the menu after its system folders, with text and no link in it
          // (not New Message above them, not the label list's empty "+"). Which one is checked
          // by its effect; the first two are tried.
          function moreToggles() {
            if (!column || !column.isConnected) return [];
            const last = links(column).filter(a => SYSTEM.includes(decode(hashOf(a)))).pop();
            if (!last) return [];
            return [...column.querySelectorAll('[role="button"]')]
              .filter(b => !b.querySelector('a') && (b.textContent || '').trim() &&
                (last.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING))
              .slice(0, 2);
          }

          // Opens a folder of the sidebar; with `focusList` the keyboard then goes to the first
          // conversation of its list once Gmail has drawn it.
          async function openFolder(hash, focusList) {
            const want = decode(hash), before = focusList ? firstRowOnScreen() : null;
            let link = isMenuFolder(want) ? menuLink(want) : null, toggle = null;
            if (isMenuFolder(want) && !link) {
              holdSend = true;
              for (const b of moreToggles()) {
                press(b);
                link = await waitFor(() => menuLink(want), 800);
                if (link) { toggle = b; break; }
                press(b);
              }
            }
            try {
              if (link) link.click();
              if (decode(location.hash) !== want) location.hash = hash;
            } finally {
              // Folded again as the user left it.
              if (toggle && toggle.isConnected) press(toggle);
              if (holdSend) { holdSend = false; scheduleSend(); }
            }
            if (!focusList) return 'ok';
            // Gmail draws the folder's list after the address changes: rows other than those
            // shown before (or, for the folder already shown, the same ones after a while).
            await waitFor(() => { const row = firstRowOnScreen(); return row && row !== before; }, 3000);
            if (decode(location.hash) !== want) return 'moved on';
            return focusMailList(false);
          }

          // MARK: Gmail's inbox tabs
          //
          // Gmail's inbox categories (Primary, Promotions, Social…) are tabs above the list. A
          // tab clicked keeps the keyboard on itself, where the list's keys don't reach (seen on
          // a personal account: J K, X, ⌘A did nothing on any tab but the first, which got the
          // keyboard as the page was drawn). As after a folder opened, the keyboard goes to the
          // first conversation once Gmail has drawn the tab's list, unless the user went
          // elsewhere meanwhile.
          document.addEventListener('click', async e => {
            const tab = e.target instanceof Element && e.target.closest('[role="main"] [role="tab"]');
            if (!tab) return;
            const before = firstRowOnScreen(), shown = tab.getAttribute('aria-selected') === 'true';
            // After Gmail's own handling of the click (it focuses the tab).
            await sleep(0);
            // The tab shown already: its list stays.
            if (!shown) await waitFor(() => { const row = firstRowOnScreen(); return row && row !== before; }, 3000);
            const active = document.activeElement;
            if (active && active !== document.body && !tab.contains(active)) return;
            focusMailList(false);
          }, true);

          window.__mailDeskNav = {
            openFolder,
            showQuickSettings,
            showReadingPaneSetting,
            showNotificationSetting,
            setReadingPane,
            turnPage,
            toggleRead,
            focusSearch,
            focusMailList,
            setEnabled(value) {
              enabled = value;
              if (enabled) start();
              else { clearInterval(pollTimer); clearTimeout(retryTimer); show(); status('disabled'); }
            },
          };
          if (enabled) {
            document.documentElement.appendChild(preStyle);
            start();
          } else {
            status('disabled');
          }
        })();
        """#
    }
    // swiftlint:enable function_body_length
}

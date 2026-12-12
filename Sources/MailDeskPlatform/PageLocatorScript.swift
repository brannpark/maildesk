import MailDeskData
import MailDeskDomain

extension Scripts {
    /// `MailDeskLocator`: finds the Gmail elements MailDesk acts on (`PageElement`) without
    /// depending on any one detail of Gmail's markup.
    ///
    /// Each element is scored by several independent signals: ARIA roles and states, form names
    /// and values, link targets, labels in Gmail's page languages, where it sits and how big it
    /// is, and how much it looks like the element found last time (its fingerprint, kept by the
    /// app). The best candidate is taken only when it reaches a threshold and leads the next by a
    /// margin; a near tie touches nothing. Callers check the effect of what they do with it (a
    /// button must open its panel), and report a verified element's fingerprint back, so the
    /// remembered one follows Gmail's markup as it drifts.
    ///
    /// Plain JavaScript without page access beyond the DOM; the menu script and the settings
    /// reader include it, and the Platform tests run it against made-up pages.
    static let pageLocator = #"""
    const MailDeskLocator = (() => {
      // Gmail's wording in its page languages, lowercase, matched as whole words (a trailing *
      // matches a word's start; Chinese and Japanese have no spaces to go by). Only one signal
      // among several: a missing language costs points, it doesn't break the search.
      const WORDS = {
        settings: ['settings', 'setting', '설정', 'настройки', '設定', '设置', 'einstellungen', 'paramètres',
                   'configuración', 'ajustes', 'configurações', 'impostazioni', 'instellingen', 'ustawienia'],
        mainMenu: ['main menu', '기본 메뉴', '메인 메뉴', 'главное меню', 'メインメニュー', '主菜单', '主選單',
                   'hauptmenü', 'menu principal', 'menú principal', 'menu principale', 'hoofdmenu'],
        readingPane: ['reading pane', '읽기 창', 'область просмотра', '閲覧ウィンドウ', '阅读窗格', '讀取窗格',
                      'lesebereich', 'volet de lecture', 'panel de lectura', 'painel de leitura', 'riquadro di lettura'],
        noSplit: ['no split', '분할 안함', '분할 안 함', 'без разделения', '分割なし', '分割しない', '不拆分', '不分割',
                  'keine aufteilung', 'pas de séparation', 'sin división', 'sin dividir', 'sem divisão', 'nessuna divisione'],
        vertical: ['right of inbox', '받은편지함 오른쪽', 'справа от', '受信トレイの右', '收件箱右侧', '收件匣右側',
                   'rechts neben', 'à droite', 'a la derecha', 'à direita', 'a destra'],
        horizontal: ['below inbox', '받은편지함 아래', 'под списком', '受信トレイの下', '收件箱下方', '收件匣下方',
                     'unterhalb', 'en dessous', 'debajo', 'abaixo', 'sotto'],
        desktopNotifications: ['desktop notifications', '데스크톱 알림', '데스크탑 알림', 'уведомления на рабочем столе',
                               'デスクトップ通知', '桌面通知', 'desktop-benachrichtigungen', 'notifications sur le bureau',
                               'notificaciones de escritorio', 'notificações na área de trabalho', 'notifiche desktop'],
        // Gmail's list pager. Korean says 이전 ("previous") for older mail and 다음 for newer.
        olderPage: ['older', '이전', 'более старые', 'старые', '古い', '更早', '较早', '較舊', 'ältere',
                    'plus ancien*', 'más antiguo*', 'mais antig*', 'più vecch*', 'ouder*'],
        newerPage: ['newer', '다음', 'более новые', 'новые', '新しい', '较新', '較新', 'neuere',
                    'plus récent*', 'más reciente*', 'mais recente*', 'più recent*', 'nieuwer*'],
        off: ['off', '사용 안함', '사용 안 함', '끄기', 'выкл*', 'откл*', 'オフ', '关闭', '關閉', 'aus',
              'désactiv*', 'desactivad*', 'desativad*', 'disattivat*'],
      };
      const PANE_MODES = ['nosplit', 'vertical', 'horizontal'];

      const norm = s => String(s || '').replace(/\s+/g, ' ').trim().toLowerCase();
      const NO_SPACES = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]/u;
      const wordPattern = w => {
        const prefix = w.endsWith('*'), word = (prefix ? w.slice(0, -1) : w).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        if (NO_SPACES.test(word)) return new RegExp(word, 'u');
        return new RegExp('(?:^|[^\\p{L}\\p{N}])' + word + (prefix ? '' : '(?![\\p{L}\\p{N}])'), 'u');
      };
      const PATTERNS = {};
      for (const key in WORDS) PATTERNS[key] = WORDS[key].map(wordPattern);
      const says = (text, key) => { const t = norm(text); return t !== '' && PATTERNS[key].some(p => p.test(t)); };
      const labelText = e => norm([e.getAttribute('aria-label'), e.getAttribute('data-tooltip'), e.getAttribute('title')]
        .filter(Boolean).join(' '));
      const rect = e => e.getBoundingClientRect();
      const visible = e => { if (!e) return false; const r = rect(e); return r.width > 0 && r.height > 0; };
      const hrefOf = e => e.getAttribute('href') || '';
      const round2 = v => Math.round(v * 100) / 100;
      const precedes = (a, b) => !!(a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING);
      const sameSet = (list, wanted) => list.length === wanted.length && wanted.every(w => list.includes(w));
      const iconSized = e => { const r = rect(e); return r.width > 0 && r.width <= 64 && r.height <= 64 && Math.abs(r.width - r.height) <= 16; };
      const ancestor = (e, levels) => { let a = e; for (let i = 0; i < levels && a.parentElement; i++) a = a.parentElement; return a; };
      const textNear = (e, levels) => (ancestor(e, levels).textContent || '').slice(0, 3000);

      // MARK: Fingerprints

      // What an element looks like, as the app keeps it (ElementFingerprint). A label with an
      // address (the account button's) is left out.
      function fingerprint(e) {
        const r = rect(e), vw = window.innerWidth || 1, vh = window.innerHeight || 1;
        const label = e.getAttribute('aria-label') || e.getAttribute('data-tooltip') || '';
        return {
          tag: e.tagName.toLowerCase(),
          role: e.getAttribute('role') || '',
          name: e.getAttribute('name') || '',
          label: label.includes('@') ? '' : label.slice(0, 60),
          attrs: [...e.attributes].map(a => a.name)
            .filter(n => n !== 'style' && n !== 'id' && !n.startsWith('data-maildesk')).sort().slice(0, 20),
          classes: [...e.classList].slice(0, 8),
          x: round2(r.left / vw), y: round2(r.top / vh), w: Math.round(r.width), h: Math.round(r.height),
        };
      }

      // 0...1: how much fingerprint a looks like b. Parts that say nothing (both empty) don't count.
      function similarity(a, b) {
        if (!a || !b) return 0;
        const jaccard = (x, y) => {
          const X = new Set(x || []), Y = new Set(y || []);
          let both = 0;
          X.forEach(v => { if (Y.has(v)) both++; });
          return both / (X.size + Y.size - both);
        };
        const parts = [[1, a.tag === b.tag ? 1 : 0], [1, (a.role || '') === (b.role || '') ? 1 : 0]];
        if (a.name || b.name) parts.push([2, a.name === b.name ? 1 : 0]);
        if (a.label || b.label) parts.push([2, norm(a.label) === norm(b.label) ? 1 : 0]);
        if ((a.classes || []).length || (b.classes || []).length) parts.push([2, jaccard(a.classes, b.classes)]);
        if ((a.attrs || []).length || (b.attrs || []).length) parts.push([2, jaccard(a.attrs, b.attrs)]);
        if (a.w && b.w) {
          // Neighbours in a row of buttons are a few hundredths apart: only the same place counts fully.
          const dx = Math.abs(a.x - b.x), dy = Math.abs(a.y - b.y);
          parts.push([2, dx <= 0.01 && dy <= 0.01 ? 1 : dx <= 0.05 && dy <= 0.05 ? 0.5 : 0]);
          const close = (p, q) => Math.abs(p - q) <= Math.max(p, q) * 0.25;
          parts.push([1, close(a.w, b.w) && close(a.h, b.h) ? 1 : 0]);
        }
        const total = parts.reduce((s, [w]) => s + w, 0);
        return parts.reduce((s, [w, v]) => s + w * v, 0) / total;
      }

      // MARK: Scoring

      // Scores each candidate: the weights of the signals that hold for it (a test returns true or
      // a number 0...1; a negative weight speaks against it), plus up to 6 for looking like the
      // remembered element (nothing below half alike: buttons in a row share much). The best is found only when it reaches `threshold` and leads the next
      // by `margin`; otherwise nothing is, and `ranked` says what was close.
      function pick(candidates, signals, options) {
        const { threshold, margin = 2, remembered = null, elementOf = c => c } = options;
        const ranked = candidates.map(candidate => {
          let score = 0;
          const via = [];
          for (const signal of signals) {
            let value = 0;
            try { value = signal.test(candidate); } catch (e) { value = 0; }
            value = value === true ? 1 : (typeof value === 'number' && isFinite(value) ? value : 0);
            if (value) { score += signal.weight * value; via.push(signal.name); }
          }
          if (remembered) {
            const like = similarity(fingerprint(elementOf(candidate)), remembered);
            if (like > 0.5) { score += 6 * (like - 0.5) / 0.5; via.push('remembered'); }
          }
          return { candidate, score, via };
        }).sort((a, b) => b.score - a.score);
        const [best, next] = ranked;
        if (!best || best.score < threshold) return { found: null, outcome: 'none', via: best ? best.via : [], ranked };
        if (next && best.score - next.score < margin) return { found: null, outcome: 'ambiguous', via: best.via, ranked };
        return { found: best.candidate, outcome: 'found', via: best.via, ranked };
      }

      // MARK: Header

      // Gmail's logo link on screen (there is a second one off-screen).
      function logo() {
        return [...document.querySelectorAll('[role="banner"] a[href*="#inbox"], header a[href*="#inbox"]')]
          .find(a => { const r = rect(a); return r.width > 0 && r.left >= 0; }) || null;
      }

      function headerButtons() {
        const found = new Set();
        for (const header of document.querySelectorAll('[role="banner"], header'))
          for (const e of header.querySelectorAll('[role="button"], button, a[aria-haspopup]'))
            if (visible(e)) found.add(e);
        return [...found];
      }

      // The quick settings (gear) button: a popup button on the right of the header, labelled
      // Settings; not the account button, Google's apps, Support's links or the search form.
      function settingsButton(remembered) {
        const mark = logo();
        return pick(headerButtons(), [
          { name: 'label', weight: 4, test: e => says(labelText(e), 'settings') },
          { name: 'popup', weight: 2, test: e => { const p = e.getAttribute('aria-haspopup'); return p !== null && p !== 'false'; } },
          { name: 'noControls', weight: 2, test: e => !e.hasAttribute('aria-controls') },
          { name: 'rightSide', weight: 1, test: e => rect(e).left > window.innerWidth / 2 },
          { name: 'iconSized', weight: 1, test: iconSized },
          { name: 'account', weight: -8, test: e => labelText(e).includes('@') || /accounts\.google\.|SignOutOptions/i.test(hrefOf(e)) },
          { name: 'external', weight: -3, test: e => /^https?:/i.test(hrefOf(e)) && !/^https:\/\/mail\.google\.com\//i.test(hrefOf(e)) },
          { name: 'search', weight: -8, test: e => !!e.closest('form, [role="search"]') },
          { name: 'beforeLogo', weight: -8, test: e => !!mark && precedes(e, mark) },
        ], { threshold: 5, margin: 2, remembered });
      }

      // Gmail's main menu button, before its logo. `prehidden`: the early CSS hid it, so it has no
      // size or place to go by.
      function menuButton(remembered, prehidden) {
        const mark = logo();
        const header = mark && mark.closest('[role="banner"], header');
        if (!header) return { found: null, outcome: 'none', via: [], ranked: [] };
        const candidates = [...header.querySelectorAll('[role="button"], button')]
          .filter(e => precedes(e, mark) && (prehidden || visible(e)));
        return pick(candidates, [
          { name: 'ogmb', weight: 3, test: e => e.hasAttribute('data-ogmb') },
          { name: 'expandable', weight: 2, test: e => e.hasAttribute('aria-expanded') },
          { name: 'label', weight: 3, test: e => says(labelText(e), 'mainMenu') },
          { name: 'leftOfLogo', weight: 1, test: e => { const r = rect(e); return r.width > 0 && r.right <= rect(mark).left + 4; } },
          { name: 'iconSized', weight: 1, test: iconSized },
        ], { threshold: 4, margin: 2, remembered });
      }

      // MARK: The list's pager

      // The mail list on screen: a grid in the main area with rows.
      function mailList() {
        const main = document.querySelector('[role="main"]');
        if (!main) return null;
        return [...main.querySelectorAll('table[role="grid"], [role="grid"]')]
          .find(g => visible(g) && g.querySelector('tr, [role="row"]')) || null;
      }

      // The list's scroll area: its nearest ancestor that scrolls (or may), inside the main area.
      function scrollArea(list) {
        const main = list.closest('[role="main"]');
        for (let e = list.parentElement; e && e !== main; e = e.parentElement)
          if (/(auto|scroll)/.test(getComputedStyle(e).overflowY)) return e;
        return null;
      }

      // Gmail's "1–50 of 1,234" beside the pager.
      const RANGE = /\d[\d,.\s]*\s*[–—~-]\s*\d/;
      function rangeLeftOf(e) {
        const r = rect(e);
        let best = null;
        for (let a = e.parentElement, i = 0; a && i < 4 && !best; a = a.parentElement, i++)
          for (const t of a.querySelectorAll('span, div')) {
            if (t.children.length > 2 || !RANGE.test(t.textContent || '') || (t.textContent || '').length > 40) continue;
            const tr = rect(t);
            if (tr.width > 0 && tr.right <= r.left + 4 && r.left - tr.right < 260 && Math.abs(tr.top - r.top) < 24) { best = t; break; }
          }
        return best;
      }

      // The button a little to the left of `e`, in its row.
      function leftNeighbor(e, buttons) {
        const r = rect(e);
        return buttons.filter(b => b !== e).map(b => ({ b, r: rect(b) }))
          .filter(x => x.r.right <= r.left + 4 && r.left - x.r.right < 48 && Math.abs(x.r.top - r.top) < 12)
          .sort((x, y) => y.r.right - x.r.right).map(x => x.b)[0] || null;
      }

      // The pager's two buttons above the mail list, and its range text: older mail (on the right) and newer. Found
      // by their labels, the range beside them and their being a pair; the newer is the older's
      // left neighbour. Disabled ones count (the first page's newer).
      function pagerButtons(remembered) {
        const list = mailList();
        const area = list && scrollArea(list);
        if (!area) return { found: null, outcome: 'none', via: [], ranked: [] };
        // Above the scroll area (the list itself moves up as it scrolls).
        const main = list.closest('[role="main"]'), top = rect(area).top;
        const buttons = [...main.querySelectorAll('[role="button"], button')]
          .filter(b => visible(b) && rect(b).bottom <= top + 4 && !area.contains(b));
        const result = pick(buttons, [
          { name: 'label', weight: 4, test: b => says(labelText(b), 'olderPage') },
          { name: 'newerLabel', weight: -4, test: b => says(labelText(b), 'newerPage') },
          { name: 'range', weight: 3, test: b => !!rangeLeftOf(b) },
          { name: 'pair', weight: 2, test: b => !!leftNeighbor(b, buttons) },
          { name: 'pairLabel', weight: 2, test: b => { const n = leftNeighbor(b, buttons); return !!n && says(labelText(n), 'newerPage'); } },
          { name: 'iconSized', weight: 1, test: iconSized },
          { name: 'rightSide', weight: 1, test: b => rect(b).left > rect(main).left + rect(main).width / 2 },
        ], { threshold: 6, margin: 2, remembered });
        if (!result.found) return result;
        const older = result.found, newer = leftNeighbor(older, buttons);
        if (!newer) return { ...result, found: null, outcome: 'none' };
        return { ...result, found: { older, newer, range: rangeLeftOf(older) } };
      }

      const isDisabled = b => b.getAttribute('aria-disabled') === 'true' || b.disabled === true;

      // MARK: Radio groups

      // A radio's visible label: its <label>, the one pointing at it, or its parent.
      function radioLabel(r) {
        const byFor = r.id ? document.querySelector('label[for="' + CSS.escape(r.id) + '"]') : null;
        return r.closest('label') || byFor || r.parentElement || r;
      }

      function radioText(r) {
        const labelled = (r.getAttribute('aria-labelledby') || '').split(/\s+/).filter(Boolean)
          .map(id => (document.getElementById(id) || {}).textContent || '');
        return norm([radioLabel(r).textContent, r.getAttribute('aria-label'), ...labelled].join(' '));
      }

      const isChecked = r => r.checked === true || r.getAttribute('aria-checked') === 'true';

      // Radios grouped by name within their panel, form or table. Hidden ones (an earlier copy
      // of a panel) are left out unless `includeHidden` (a page not on screen).
      function radioGroups(root, includeHidden) {
        const groups = [];
        for (const r of root.querySelectorAll('input[type="radio"], [role="radio"]')) {
          if (!includeHidden && !visible(radioLabel(r))) continue;
          const box = r.closest('[role="menu"], [role="dialog"], [role="radiogroup"], form, table') || document.body;
          const name = r.getAttribute('name') || '';
          let group = groups.find(g => g.box === box && g.name === name);
          if (!group) groups.push(group = { box, name, radios: [] });
          group.radios.push(r);
        }
        return groups;
      }

      // MARK: Reading pane

      // A radio's layout: Gmail's data-reading-pane-mode, or else its label's words.
      function paneMode(r) {
        const attribute = r.getAttribute('data-reading-pane-mode');
        if (PANE_MODES.includes(attribute)) return attribute;
        const text = radioText(r);
        const modes = [['noSplit', 'nosplit'], ['vertical', 'vertical'], ['horizontal', 'horizontal']]
          .filter(([key]) => says(text, key)).map(([, mode]) => mode);
        return modes.length === 1 ? modes[0] : null;
      }

      // The layout radios in the quick settings panel: { radios, modeOf(radio) }, only when all
      // three layouts can be told apart.
      function readingPaneOptions(remembered) {
        let groups = radioGroups(document, false);
        // Gmail may keep an earlier copy of its panel: of groups alike, the last one counts.
        const signature = g => g.radios.map(paneMode).join();
        groups = groups.filter((g, i) => !sameSet(g.radios.map(paneMode), PANE_MODES) ||
                                         !groups.slice(i + 1).some(h => signature(h) === signature(g)));
        const result = pick(groups, [
          { name: 'modeAttr', weight: 6, test: g => sameSet(g.radios.map(r => r.getAttribute('data-reading-pane-mode')), PANE_MODES) },
          { name: 'labels', weight: 3, test: g => sameSet(g.radios.map(r => paneMode(r)), PANE_MODES) },
          { name: 'three', weight: 1, test: g => g.radios.length === 3 },
          { name: 'heading', weight: 2, test: g => says(textNear(g.radios[0], 4), 'readingPane') },
          { name: 'inPanel', weight: 2, test: g => !!g.radios[0].closest('[role="menu"], [role="dialog"]') },
          { name: 'notThree', weight: -6, test: g => g.radios.length !== 3 },
        ], { threshold: 6, margin: 2, remembered, elementOf: g => g.radios[0] });
        // Pressing the wrong layout would change the user's Gmail: each must be known.
        if (result.found && !sameSet(result.found.radios.map(paneMode), PANE_MODES)) {
          return { ...result, found: null, outcome: 'none' };
        }
        if (result.found) result.found = { radios: result.found.radios, modeOf: paneMode };
        return result;
      }

      // The Inbox settings page's reading pane row (Gmail names its radios spsm, values 0, 1, 2).
      function readingPaneSetting(root) {
        const result = pick(radioGroups(root, false), [
          { name: 'formName', weight: 6, test: g => g.name === 'spsm' },
          { name: 'values', weight: 2, test: g => sameSet(g.radios.map(r => r.value), ['0', '1', '2']) },
          { name: 'rowLabel', weight: 4, test: g => says(textNear(g.radios[0], 4), 'readingPane') },
          { name: 'notThree', weight: -6, test: g => g.radios.length !== 3 },
        ], { threshold: 6, margin: 2 });
        if (result.found) result.found = { radios: result.found.radios, row: result.found.radios[0].closest('tr') || ancestor(result.found.radios[0], 3) };
        return result;
      }

      // MARK: Desktop notifications

      // The General settings' "Desktop notifications" radios (Gmail names them sx_ten: "^u,^i"
      // new mail, "^u,^i,^io_im" important mail, "" off).
      function notificationOptions(root, remembered, includeHidden) {
        const result = pick(radioGroups(root, includeHidden), [
          { name: 'formName', weight: 6, test: g => g.name === 'sx_ten' },
          { name: 'values', weight: 3, test: g => g.radios.some(r => r.value === '') &&
              g.radios.some(r => r.value !== '') && g.radios.every(r => r.value === '' || r.value.startsWith('^')) },
          { name: 'rowLabel', weight: 4, test: g => says((g.radios[0].closest('tr') || ancestor(g.radios[0], 4)).textContent, 'desktopNotifications') },
          { name: 'offOption', weight: 1, test: g => g.radios.some(r => says(radioText(r), 'off')) },
          { name: 'twoOrThree', weight: 1, test: g => g.radios.length >= 2 && g.radios.length <= 3 },
          { name: 'size', weight: -6, test: g => g.radios.length < 2 || g.radios.length > 4 },
        ], { threshold: 6, margin: 2, remembered, elementOf: g => g.radios[0] });
        if (result.found) result.found = notificationGroup(result.found.radios);
        return result;
      }

      // Which radio is off: Gmail's "" value, or else the only one labelled off.
      function notificationGroup(radios) {
        const byValue = radios.filter(r => r.value === '');
        const off = byValue.length === 1 ? byValue[0] : (() => {
          const labelled = radios.filter(r => says(radioText(r), 'off'));
          return labelled.length === 1 ? labelled[0] : null;
        })();
        const on = radios.find(r => r.value === '^u,^i') || radios.find(r => r !== off) || null;
        const checked = radios.find(isChecked) || null;
        // Without a known "off" radio or a checked one, the state can't be told.
        const state = !off || !checked ? null : checked === off ? 'off' : 'on';
        return { radios, off, on, state, row: radios[0].closest('tr') || ancestor(radios[0], 3) };
      }

      return {
        WORDS, PANE_MODES, says, fingerprint, similarity, pick, logo, settingsButton, menuButton,
        mailList, scrollArea, pagerButtons, isDisabled,
        radioGroups, radioLabel, paneMode, readingPaneOptions, readingPaneSetting, notificationOptions,
      };
    })();
    """#

    /// The remembered fingerprints as the page script's `memory` object.
    @MainActor static func pageMemoryLiteral(_ memory: PageElementMemory?) -> String {
        FingerprintCoding.scriptLiteral(memory?.fingerprints() ?? [:])
    }
}

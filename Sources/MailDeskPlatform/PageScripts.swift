import Foundation

/// JavaScript the app adds to pages. Gmail's menu script lives in GmailNav.swift.
enum Scripts {
    /// Name of the message handler the notification shim posts to.
    static let notifyHandler = "mailDeskNotify"

    /// Gmail's desktop notifications (Settings → General) use the web Notification API, which
    /// WKWebView doesn't show. This stand-in reports permission as granted and hands each
    /// notification to the app, which shows it as a macOS notification. A click on that comes
    /// back through `__mailDeskNotifications.click(id)` as the notification's own click event,
    /// on which Gmail opens the mail: as a popout window while its page was out of sight (the
    /// main page opens that conversation itself instead and hands Gmail a window that isn't
    /// shown, `WebSession.openedFromNotification`),
    /// and not at all once the notification is old. The last notifications are kept for that.
    static let notificationShim = """
        (() => {
          if (window.__mailDeskNotifications) return;
          const shown = new Map();
          let next = 0;
          window.__mailDeskNotifications = {
            // Says what took the click, for the log: 'missing' (not kept, e.g. the page loaded
            // again since), 'onclick', 'listener', 'both' or 'none' (Gmail set no handler).
            click(id) {
              const note = shown.get(id);
              if (!note) return 'missing';
              const event = new Event('click', { cancelable: true });
              note.dispatchEvent(event);
              const onclick = typeof note.onclick === 'function';
              if (onclick) note.onclick.call(note, event);
              const listener = note.clickListeners > 0;
              return onclick && listener ? 'both' : onclick ? 'onclick' : listener ? 'listener' : 'none';
            },
          };

          const send = (note) => {
            try {
              window.webkit.messageHandlers.\(notifyHandler).postMessage(note);
            } catch (_) {}
          };

          class MailDeskNotification extends EventTarget {
            constructor(title, options = {}) {
              super();
              this.title = String(title ?? '');
              this.body = String(options.body ?? '');
              this.tag = String(options.tag ?? '');
              this.data = options.data ?? null;
              this.onclick = this.onshow = this.onerror = this.onclose = null;
              this.clickListeners = 0;
              const id = 'n' + (++next);
              shown.set(id, this);
              if (shown.size > 50) shown.delete(shown.keys().next().value);
              send({ title: this.title, body: this.body, tag: this.tag, id });
            }
            addEventListener(type, listener, options) {
              if (type === 'click' && listener) this.clickListeners++;
              super.addEventListener(type, listener, options);
            }
            close() {}
            static get permission() { return 'granted'; }
            static get maxActions() { return 0; }
            static requestPermission(callback) {
              if (typeof callback === 'function') callback('granted');
              return Promise.resolve('granted');
            }
          }

          Object.defineProperty(window, 'Notification', {
            value: MailDeskNotification, writable: true, configurable: true,
          });
        })();
        """
}

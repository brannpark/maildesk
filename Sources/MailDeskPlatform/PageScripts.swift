import Foundation

/// JavaScript the app adds to pages. Gmail's menu script lives in GmailNav.swift.
enum Scripts {
    /// Name of the message handler the notification shim posts to.
    static let notifyHandler = "mailDeskNotify"

    /// Gmail's desktop notifications (Settings → General) use the web Notification API, which
    /// WKWebView doesn't show. This stand-in reports permission as granted and hands each
    /// notification to the app, which shows it as a macOS notification.
    static let notificationShim = """
    (() => {
      if (window.__mailDeskNotifications) return;
      window.__mailDeskNotifications = true;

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
          send({ title: this.title, body: this.body, tag: this.tag });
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

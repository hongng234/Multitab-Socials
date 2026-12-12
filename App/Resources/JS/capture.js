/*
 * Chạy đầu trang (atDocumentStart, trong thế giới của trang).
 * iPhone không có DevTools như bản Windows (capture.js dùng CDP), nên bọc fetch / XMLHttpRequest:
 * response của các API trả dữ liệu post được sao một bản gửi về app (message handler "mt").
 * Không gửi gì lên mạng, không đổi request của trang.
 */
(function () {
  if (window.__mtCapture) return;
  window.__mtCapture = 1;
  var post = function (msg) {
    try {
      window.webkit.messageHandlers.mt.postMessage(msg);
    } catch (e) {}
  };
  var host = location.hostname.replace(/^www\./, '');
  var isX = /(^|\.)(x|twitter)\.com$/.test(host);
  var isTMe = /^(t|telegram)\.me$/.test(host);

  // Trang t.me (bấm link, tab cũ t.me/s/...) → mở trong Telegram Web như nút "Open in Web"
  if (isTMe && window === window.top) {
    try {
      var parts = location.pathname.split('/').filter(Boolean);
      if (parts[0] === 's') parts = parts.slice(1);
      var W = 'https://web.telegram.org/k/';
      var addr = function (a) {
        return W + '#?tgaddr=' + encodeURIComponent(a);
      };
      var to = null;
      if (parts[0] && parts[0].charAt(0) === '+') to = addr('tg://join?invite=' + parts[0].slice(1));
      else if (/^joinchat$/i.test(parts[0] || '') && parts[1]) to = addr('tg://join?invite=' + parts[1]);
      else if (/^[A-Za-z][\w]{3,}$/.test(parts[0] || '') && !/^(addstickers|addemoji|share|proxy|socks|iv|login|confirmphone|setlanguage|addtheme|invoice)$/i.test(parts[0]))
        to = parts[1] && /^\d+$/.test(parts[1]) ? addr('tg://resolve?domain=' + parts[0] + '&post=' + parts[1]) : W + '#@' + parts[0];
      if (to) location.replace(to);
    } catch (e) {}
  }

  // X: tắt SharedWorker để X tải dữ liệu ngay trong trang (bắt được qua fetch)
  if (isX) {
    try {
      Object.defineProperty(window, 'SharedWorker', { value: undefined, configurable: true, writable: true });
    } catch (e) {}
  }

  var WANT = /graphql|\/i\/api\/|\/1\.1\/flow\/|\/api\/v1\/|\/api\/v2\/|\/xrpc\/app\.bsky\./;
  var X_SKIP = /\/(BroadcastQuery|fetchNotification|videoPreferences|grokTab|earlyActive|UserSportsProfile)/;
  var abs = function (u) {
    try {
      return new URL(u, location.href).href;
    } catch (e) {
      return String(u);
    }
  };
  var want = function (u) {
    if (isTMe && /^https:\/\/(t|telegram)\.me\/s\//.test(u)) return true;
    return WANT.test(u) && !(isX && X_SKIP.test(u));
  };
  var send = function (u, text) {
    if (typeof text !== 'string' || text.length < 200 || text.length > 20e6) return;
    var c = text.charAt(0);
    if (c !== '{' && c !== '[' && c !== '"' && text.indexOf('for (;;);') !== 0) return;
    post({ k: 'cap', u: u, b: text });
  };

  var of = window.fetch;
  if (of) {
    window.fetch = function (input) {
      var p = of.apply(this, arguments);
      try {
        var u = abs((input && input.url) || input);
        if (want(u))
          p.then(function (r) {
            if (r && r.ok)
              r.clone()
                .text()
                .then(function (t) {
                  send(u, t);
                })
                .catch(function () {});
          }).catch(function () {});
      } catch (e) {}
      return p;
    };
  }
  var oo = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (m, u) {
    try {
      var url = abs(u);
      var self = this;
      if (want(url))
        this.addEventListener('load', function () {
          try {
            if (self.status >= 200 && self.status < 300 && (self.responseType === '' || self.responseType === 'text')) send(url, self.responseText);
          } catch (e) {}
        });
    } catch (e) {}
    return oo.apply(this, arguments);
  };
})();

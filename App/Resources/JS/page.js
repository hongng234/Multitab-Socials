/*
 * Chạy trong trang (atDocumentEnd). Port phần webview-preload.js của bản Windows, đổi cho màn hình cảm ứng:
 *  - nút ⬇ nhỏ trên các ảnh/video đang thấy (thay cho nút hiện khi rê chuột);
 *  - tự cuộn để tải thêm post (có nút Dừng);
 *  - tự bấm "Xem" trên cảnh báo nội dung nhạy cảm (chỉ khi gần đó có chữ cảnh báo).
 * App gọi: window.__mtPage.config({hover, reveal}), .autoscroll(times), .stop(), .result(token, ok, label, msg), .toast(msg)
 */
(function () {
  if (window.__mtPage) return;
  var post = function (msg) {
    try {
      window.webkit.messageHandlers.mt.postMessage(msg);
    } catch (e) {}
  };
  var HOSTS = {
    x: ['x.com', 'twitter.com'],
    tumblr: ['tumblr.com'],
    bsky: ['bsky.app'],
    threads: ['threads.com', 'threads.net'],
    ig: ['instagram.com'],
    tg: ['t.me', 'telegram.me', 'telegram.org'],
    fb: ['facebook.com'],
  };
  var PLATFORM = (function () {
    var h = location.hostname.replace(/^www\./, '');
    for (var id in HOSTS)
      for (var i = 0; i < HOSTS[id].length; i++) {
        var x = HOSTS[id][i];
        if (h === x || h.slice(-(x.length + 1)) === '.' + x) return id;
      }
    return null;
  })();
  if (!PLATFORM) return;
  var TGW = PLATFORM === 'tg' && /^web\./.test(location.hostname);
  var cfg = window.__mtCfg || { hover: true, reveal: true };

  // ---------- Nhận diện post từ link (giống bản Windows) ----------
  function keyFromHref(href) {
    var u;
    try {
      u = new URL(href, location.href);
    } catch (e) {
      return null;
    }
    var p = u.pathname;
    var m;
    switch (PLATFORM) {
      case 'x':
        if ((m = p.match(/^\/([A-Za-z0-9_]{1,30})\/status\/(\d+)/))) return { postId: m[2], user: m[1] };
        break;
      case 'threads':
        if ((m = p.match(/^\/@([\w.]+)\/post\/([\w-]+)/))) return { postId: m[2], user: m[1] };
        break;
      case 'ig':
        if ((m = p.match(/^\/(?:([\w.]+)\/)?(?:p|reel|reels|tv)\/([\w-]+)/))) return { postId: m[2], user: m[1] || '' };
        break;
      case 'tg':
        if ((m = p.match(/^\/(?:s\/)?([A-Za-z]\w+)\/(\d+)/))) return { postId: m[1] + '_' + m[2], user: m[1] };
        break;
      case 'bsky':
        if ((m = p.match(/^\/profile\/([^/]+)\/post\/(\w+)/))) return { postId: m[2], user: decodeURIComponent(m[1]) };
        break;
      case 'tumblr': {
        var host = u.hostname.replace(/^www\./, '');
        if (host === 'tumblr.com') {
          if ((m = p.match(/^\/(?:blog\/view\/)?([\w-]+)\/(\d{6,})/))) return { postId: m[2], user: m[1] };
        } else if (/\.tumblr\.com$/.test(host) && (m = p.match(/^\/post\/(\d{6,})/))) {
          return { postId: m[1], user: host.replace(/\.tumblr\.com$/, '') };
        }
        break;
      }
    }
    return null;
  }

  function keysIn(el) {
    var found = {};
    var n = 0;
    var list = el.querySelectorAll('a[href]');
    for (var i = 0; i < list.length; i++) {
      var k = keyFromHref(list[i].getAttribute('href'));
      if (k && !found[k.postId]) {
        found[k.postId] = k;
        n++;
      }
    }
    return { map: found, size: n };
  }

  function tumblrBlogOf(art, postId) {
    var list = art.querySelectorAll('a[href]');
    for (var i = 0; i < list.length; i++) {
      var k = keyFromHref(list[i].getAttribute('href'));
      if (k && k.postId === postId) return k.user;
    }
    var m = location.pathname.match(/^\/([\w-]+)\/?$/);
    return m && ['dashboard', 'explore', 'tagged', 'search', 'likes'].indexOf(m[1]) < 0 ? m[1] : '';
  }

  // Tìm post chứa phần tử media
  function findPost(el) {
    if (PLATFORM === 'x') {
      var art = el.closest('article');
      if (art) {
        var t = art.querySelector('a[href*="/status/"] time');
        var k = t && keyFromHref(t.closest('a').getAttribute('href'));
        if (k) return { key: k, container: art };
      }
    }
    if (PLATFORM === 'fb') {
      var idsIn = function (root, own) {
        var ids = [];
        var add = function (href) {
          var m;
          try {
            var u = new URL(href, location.href);
            if ((m = u.searchParams.get('fbid')) && /^\d+$/.test(m)) ids.push(m);
            else if ((m = u.searchParams.get('v')) && /^\d+$/.test(m)) ids.push(m);
            else if ((m = u.pathname.match(/\/(?:videos|reel|reels)\/(?:[^/]+\/)?(\d{6,})/))) ids.push(m[1]);
          } catch (e) {}
        };
        if (own) add(own.getAttribute('href'));
        else {
          var l = root.querySelectorAll('a[href*="fbid="], a[href*="/videos/"], a[href*="/reel/"], a[href*="watch/?v="]');
          for (var i = 0; i < l.length; i++) add(l[i].getAttribute('href'));
        }
        return ids.filter(function (v, i, a) {
          return a.indexOf(v) === i;
        });
      };
      var own = el.closest('a[href]');
      var ids = own ? idsIn(null, own) : [];
      var box = own;
      for (var node = el.parentElement, d = 0; !ids.length && node && d < 25; node = node.parentElement, d++) {
        ids = idsIn(node);
        box = node;
      }
      if (!ids.length) ids = idsIn(null, { getAttribute: function () { return location.href; } });
      if (ids.length) return { key: { postId: 'm:' + ids.slice(0, 40).join(','), user: '' }, container: own || ids.length === 1 ? box || document.body : el.parentElement || el };
    }
    if (TGW) {
      var it = el.closest('[data-mid]');
      var pe = el.closest('[data-peer-id]');
      var mid = it && +it.dataset.mid;
      var peer = pe && +pe.dataset.peerId;
      if (mid && peer) return { key: { postId: Math.abs(peer) + '_' + (mid > 4294967296 ? mid % 4294967296 : mid), user: '', tgw: { peer: peer, mid: mid } }, container: it };
      return null;
    }
    if (PLATFORM === 'tg') {
      var tb = el.closest('[data-post]');
      var tm = tb && /^([A-Za-z]\w+)\/(\d+)$/.exec(tb.dataset.post);
      if (tm) return { key: { postId: tm[1] + '_' + tm[2], user: tm[1] }, container: tb };
    }
    if (PLATFORM === 'tumblr') {
      var bx = el.closest('[data-id]');
      if (bx && /^\d{6,}$/.test(bx.dataset.id)) {
        var a2 = bx.querySelector('article') || bx;
        return { key: { postId: bx.dataset.id, user: tumblrBlogOf(a2, bx.dataset.id) }, container: a2 };
      }
    }
    var link = el.closest('a[href]');
    if (link) {
      var k2 = keyFromHref(link.getAttribute('href'));
      if (k2) return { key: k2, container: link };
    }
    var n2 = el.parentElement;
    for (var depth = 0; n2 && depth < 18; depth++, n2 = n2.parentElement) {
      var keys = keysIn(n2);
      if (keys.size === 1) {
        for (var kk in keys.map) return { key: keys.map[kk], container: n2 };
      }
      if (keys.size > 1) break;
    }
    var k3 = keyFromHref(location.href);
    if (k3) return { key: k3, container: document.body };
    return null;
  }

  function bestSrc(img) {
    if (img.tagName === 'A') {
      var v = img.querySelector('video');
      if (v) return v.currentSrc || v.src || '';
      var m = /url\(["']?([^"')]+)/.exec(img.style.backgroundImage || '');
      return m ? m[1] : '';
    }
    if (img.tagName === 'VIDEO') return img.currentSrc || img.src || '';
    var best = img.currentSrc || img.src || '';
    var bestW = 0;
    (img.srcset || '').split(',').forEach(function (part) {
      var a = part.trim().split(/\s+/);
      var n = parseInt(a[1], 10) || 0;
      if (a[0] && n > bestW) {
        bestW = n;
        best = a[0];
      }
    });
    return best;
  }

  function isAvatar(el) {
    var s = (el.currentSrc || el.src || '') + ' ' + (el.alt || '');
    return /profile_images|\/avatar|avatar_|profile pic|ảnh đại diện/i.test(s);
  }

  // ---------- Giao diện (shadow DOM để CSS của trang không ảnh hưởng) ----------
  var ui = null;
  function buildUi() {
    var host = document.createElement('div');
    host.style.cssText = 'all:initial;position:fixed;left:0;top:0;width:0;height:0;z-index:2147483647;';
    var root = host.attachShadow({ mode: 'closed' });
    root.innerHTML =
      '<style>' +
      '.b{position:fixed;display:flex;align-items:center;justify-content:center;min-width:34px;height:34px;padding:0 8px;box-sizing:border-box;border-radius:17px;border:none;' +
      'background:rgba(15,17,21,.78);color:#fff;font:600 15px -apple-system,sans-serif;box-shadow:0 2px 8px rgba(0,0,0,.4);-webkit-tap-highlight-color:transparent}' +
      '.b.done{background:#1f9d55}.b.err{background:#d64545}.b.busy{background:#4f8cff}' +
      '.t{position:fixed;left:50%;bottom:24px;transform:translateX(-50%);background:rgba(15,17,21,.92);color:#fff;font:14px -apple-system,sans-serif;' +
      'padding:9px 14px;border-radius:10px;display:none;max-width:84vw;text-align:center}' +
      '</style><div class="layer"></div><div class="t"></div>';
    (document.body || document.documentElement).appendChild(host);
    return { host: host, layer: root.querySelector('.layer'), toast: root.querySelector('.t') };
  }
  function ensureUi() {
    if (!ui || !ui.host.isConnected) ui = buildUi();
    return ui;
  }
  var toastTimer = null;
  function toast(msg) {
    ensureUi();
    ui.toast.textContent = msg;
    ui.toast.style.display = 'block';
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      ui.toast.style.display = 'none';
    }, 3500);
  }

  // ---------- Nút ⬇ trên ảnh/video đang thấy ----------
  var badges = []; // { btn, el, post }
  var tokenSeq = 0;
  var pending = {}; // token -> btn
  var doneKeys = {}; // postId -> nhãn đã xong (giữ khi vẽ lại nút)

  function clearBadges() {
    for (var i = 0; i < badges.length; i++) badges[i].btn.remove();
    badges = [];
  }

  function mediaCandidates() {
    var sel = PLATFORM === 'tg' && !TGW ? '.tgme_widget_message_photo_wrap, .tgme_widget_message_video_player, img, video' : 'img, video';
    var list = document.querySelectorAll(sel);
    var vw = window.innerWidth;
    var vh = window.innerHeight;
    var out = [];
    for (var i = 0; i < list.length && out.length < 14; i++) {
      var el = list[i];
      var r = el.getBoundingClientRect();
      if (r.width < 110 || r.height < 110) continue;
      if (r.bottom < 40 || r.top > vh - 40 || r.right < 0 || r.left > vw) continue;
      if (el.tagName === 'IMG' && isAvatar(el)) continue;
      // Ảnh nằm trong khung video đã có nút
      if (out.some(function (o) { return o.el.contains(el) || el.contains(o.el); })) continue;
      out.push({ el: el, r: r });
    }
    return out;
  }

  function drawBadges() {
    clearBadges();
    if (!cfg.hover) return;
    ensureUi();
    var cands = mediaCandidates();
    var used = {};
    for (var i = 0; i < cands.length; i++) {
      var c = cands[i];
      var p = findPost(c.el);
      if (!p) continue;
      // Mỗi post một nút (trên media đầu tiên đang thấy của post)
      if (used[p.key.postId]) continue;
      used[p.key.postId] = 1;
      var btn = document.createElement('button');
      btn.className = 'b';
      var done = doneKeys[p.key.postId];
      if (done) {
        btn.className = 'b done';
        btn.textContent = done;
      } else btn.textContent = '⬇';
      var top = Math.max(6, c.r.top + 8);
      btn.style.left = Math.max(6, Math.min(window.innerWidth - 50, c.r.right - 46)) + 'px';
      btn.style.top = top + 'px';
      (function (btn, p) {
        var fire = function (e) {
          e.preventDefault();
          e.stopPropagation();
          onBadge(btn, p);
        };
        btn.addEventListener('click', fire, true);
        btn.addEventListener('touchend', fire, true);
        btn.addEventListener('touchstart', function (e) { e.stopPropagation(); }, true);
      })(btn, p);
      ui.layer.appendChild(btn);
      badges.push({ btn: btn, el: c.el, post: p });
    }
  }

  function onBadge(btn, p) {
    if (btn.classList.contains('busy')) return;
    btn.className = 'b busy';
    btn.textContent = '…';
    var dom = [];
    var sel = PLATFORM === 'tg' && !TGW ? '.tgme_widget_message_photo_wrap, .tgme_widget_message_video_player' : 'img, video';
    var list = p.container.querySelectorAll(sel);
    for (var i = 0; i < list.length; i++) {
      var m = list[i];
      var r = m.getBoundingClientRect();
      if (r.width >= 90 && r.height >= 90 && !isAvatar(m)) {
        var s = bestSrc(m);
        if (s && s.indexOf('blob:') !== 0 && s.indexOf('data:') !== 0) dom.push({ src: s, video: m.tagName === 'VIDEO' || !!(m.querySelector && m.querySelector('video')) });
      }
    }
    var token = ++tokenSeq;
    pending[token] = { btn: btn, postId: p.key.postId };
    post({ k: 'dl', token: token, platform: PLATFORM, postId: p.key.postId, user: p.key.user || '', tgw: p.key.tgw || null, dom: dom, pageUrl: location.href });
  }

  var drawTimer = null;
  function scheduleDraw(ms) {
    clearTimeout(drawTimer);
    drawTimer = setTimeout(function () {
      try {
        drawBadges();
      } catch (e) {}
    }, ms);
  }

  // ---------- Tự cuộn ----------
  var scrollStop = false;
  var scrolling = false;
  function sleep(ms) {
    return new Promise(function (r) {
      setTimeout(r, ms);
    });
  }
  async function autoscroll(times, patience) {
    if (scrolling) return;
    scrolling = true;
    scrollStop = false;
    patience = patience || 4;
    var same = 0;
    var lastH = 0;
    var max = times > 0 ? times : 100000;
    var up = PLATFORM === 'tg' && !TGW; // t.me/s: bài cũ tải thêm khi cuộn lên đầu
    try {
      for (var i = 0; i < max && !scrollStop; i++) {
        var se = document.scrollingElement || document.documentElement;
        window.scrollTo(0, up ? 0 : se.scrollHeight);
        await sleep(1300);
        var h = se.scrollHeight;
        if (h === lastH) {
          if (++same >= patience) break;
          window.scrollBy(0, (up ? 1 : -1) * Math.round(window.innerHeight * 1.5));
          await sleep(400);
        } else same = 0;
        lastH = h;
        post({ k: 'scroll', i: i + 1, done: false });
      }
    } finally {
      scrolling = false;
      post({ k: 'scroll', i: 0, done: true, stopped: scrollStop });
    }
  }

  // ---------- Tự mở nội dung nhạy cảm ----------
  var REVEAL_BTN = /^(?:(?:view|show|see|xem|hiện|hiển thị)(?: (?:this|the))?(?: (?:tumblr|blog|content|post|posts|media|photo|photos|video|image|images|reel|profile|account|anyway|it|sensitive content|nội dung|bài viết|ảnh))?|yes,? view profile|show (?:anyway|content|media)|view anyway)$/i;
  var WARN_TEXT = /sensitive|mature|adult|nudity|explicit|graphic|content warning|may contain|may include|18\+|nsfw|nhạy cảm|người lớn/i;
  var clicked = new WeakSet();
  function revealScan() {
    if (!cfg.reveal) return;
    var btns = document.querySelectorAll('button, [role="button"]');
    for (var bi = 0; bi < btns.length; bi++) {
      var b = btns[bi];
      if (clicked.has(b)) continue;
      var label = (b.textContent || b.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim();
      if (!label || label.length > 40 || !REVEAL_BTN.test(label)) continue;
      var el = b.parentElement;
      var warned = false;
      for (var i = 0; el && i < 6 && !warned; i++, el = el.parentElement) {
        var txt = el.textContent || '';
        if (txt.length > 1500) break;
        var others = 0;
        var inner = el.querySelectorAll('button, [role="button"]');
        for (var j = 0; j < inner.length; j++) {
          var o = inner[j];
          if (o !== b && REVEAL_BTN.test((o.textContent || '').replace(/\s+/g, ' ').trim())) others++;
        }
        if (others) break;
        warned = WARN_TEXT.test(txt);
      }
      if (!warned) continue;
      clicked.add(b);
      if (b.tagName === 'A' && b.getAttribute('href') && !/^#|^javascript:/i.test(b.getAttribute('href'))) continue;
      b.click();
    }
  }
  var revealTimer = null;
  function scheduleReveal() {
    if (!cfg.reveal || revealTimer) return;
    revealTimer = setTimeout(function () {
      revealTimer = null;
      try {
        revealScan();
      } catch (e) {}
    }, 400);
  }

  // ---------- Sự kiện ----------
  var scrollIdle = null;
  window.addEventListener(
    'scroll',
    function () {
      if (badges.length) clearBadges();
      clearTimeout(scrollIdle);
      scrollIdle = setTimeout(function () {
        scheduleDraw(0);
      }, 280);
    },
    { passive: true, capture: true }
  );
  window.addEventListener('resize', function () {
    scheduleDraw(200);
  });
  var mutTimer = null;
  new MutationObserver(function () {
    scheduleReveal();
    if (mutTimer) return;
    mutTimer = setTimeout(function () {
      mutTimer = null;
      if (!badges.length || badges.some(function (x) { return !x.el.isConnected; })) scheduleDraw(100);
    }, 900);
  }).observe(document.documentElement, { childList: true, subtree: true });
  scheduleReveal();
  scheduleDraw(800);

  window.__mtPage = {
    config: function (c) {
      cfg = Object.assign({}, cfg, c || {});
      if (!cfg.hover) clearBadges();
      else scheduleDraw(0);
      scheduleReveal();
    },
    autoscroll: function (times, patience) {
      autoscroll(+times || 0, +patience || 4);
    },
    stop: function () {
      scrollStop = true;
    },
    // Kết quả tải từ app: label hiện trên nút (vd. "✓ 3"), msg hiện thành thông báo
    result: function (token, ok, label, msg) {
      var p = pending[token];
      delete pending[token];
      if (p) {
        p.btn.className = 'b ' + (ok ? 'done' : 'err');
        p.btn.textContent = label || (ok ? '✓' : '✕');
        if (ok) doneKeys[p.postId] = p.btn.textContent;
      }
      if (msg) toast(msg);
    },
    markDone: function (postIds) {
      (postIds || []).forEach(function (id) {
        doneKeys[id] = '✓';
      });
      scheduleDraw(0);
    },
    toast: toast,
    redraw: function () {
      scheduleDraw(0);
    },
  };
})();

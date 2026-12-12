/*
 * Telegram Web K (web.telegram.org/k): đọc media của chat / nhóm đang mở.
 * Port phần TGW trong webview-preload.js của bản Windows.
 * Dữ liệu Telegram Web mã hóa trên đường truyền nên dùng chính bộ quản lý tin nhắn và bộ tải của trang
 * (window.rootScope.managers, window.appDownloadManager), theo tài khoản bạn đã đăng nhập.
 * Chỉ đọc tin có ảnh/video. Chữ chỉ lấy phần chú thích của ảnh/video. Không gửi tin, không join nhóm.
 *
 * App gọi (callAsyncJavaScript): window.__mtTG.peer(), .info(peer), .page(peer, more), .resolve(name),
 *   .post(peer, mid), .open(peer, mid) → {token,size,mime}, .chunk(token, offset, len) → base64, .close(token)
 * Trang tự báo (message "mt"): {k:'tgchat', peer, title, username} khi đổi chat; {k:'tgposts', posts} trang media đầu.
 */
(function () {
  if (window.__mtTG || !/^web\./.test(location.hostname)) return;
  var send = function (msg) {
    try {
      window.webkit.messageHandlers.mt.postMessage(msg);
    } catch (e) {}
  };
  var M = function () {
    return window.rootScope && window.rootScope.managers;
  };
  var DL = function () {
    return window.appDownloadManager;
  };
  var ok = function () {
    return !!(M() && DL() && window.rootScope.myId);
  };
  var need = function () {
    if (!ok()) throw new Error('notready');
  };
  var sizesOf = function (sizes) {
    return (sizes || []).filter(function (s) {
      return s && s.w && s._ !== 'photoStrippedSize' && s._ !== 'photoPathSize';
    });
  };
  var big = function (sizes) {
    return sizesOf(sizes).sort(function (a, b) {
      return b.w - a.w;
    })[0];
  };
  var small = function (sizes) {
    var list = sizesOf(sizes).sort(function (a, b) {
      return a.w - b.w;
    });
    return list.find(function (s) { return s.w >= 300; }) || list[list.length - 1];
  };
  var toData = function (blob) {
    return new Promise(function (res) {
      var r = new FileReader();
      r.onload = function () { res(r.result); };
      r.onerror = function () { res(null); };
      r.readAsDataURL(blob);
    });
  };
  var currentPeer = function () {
    var el = document.querySelector('.chat.active .topbar .avatar[data-peer-id], .topbar .chat-info .avatar[data-peer-id], .topbar [data-peer-id]');
    var id = el && +el.dataset.peerId;
    return id || 0;
  };
  var peerInfo = new Map();
  async function infoOf(peerId) {
    if (peerInfo.has(peerId)) return peerInfo.get(peerId);
    var title = '';
    var username = '';
    try {
      var m = M();
      if (peerId < 0) {
        var c = await m.appChatsManager.getChat(-peerId);
        title = (c && c.title) || '';
        username = (c && (c.username || (c.usernames && c.usernames[0] && c.usernames[0].username))) || '';
      } else {
        var u = await m.appUsersManager.getUser(peerId);
        title = u ? [u.first_name, u.last_name].filter(Boolean).join(' ') : '';
        username = (u && (u.username || (u.usernames && u.usernames[0] && u.usernames[0].username))) || '';
      }
    } catch (e) {}
    var v = { title: title || String(peerId), username: username };
    peerInfo.set(peerId, v);
    return v;
  }
  var msgId = function (mid) {
    return mid > 4294967296 ? mid % 4294967296 : mid;
  };
  async function mediaOf(x, peerId, withThumb) {
    var md = x && x.media;
    if (!md) return null;
    var id = msgId(x.mid || x.id);
    var base = { id: Math.abs(peerId) + '_' + id, url: null, tgw: { peer: peerId, mid: x.mid } };
    var thumbSize = null;
    var target = null;
    var item = null;
    if (md._ === 'messageMediaPhoto' && md.photo && md.photo.sizes) {
      var b = big(md.photo.sizes);
      if (!b) return null;
      target = md.photo;
      thumbSize = small(md.photo.sizes);
      item = Object.assign({}, base, { type: 'photo', ext: 'jpg', w: b.w, h: b.h });
    } else if (md._ === 'messageMediaDocument' && md.document) {
      var d = md.document;
      var isVid = d.type === 'video' || d.type === 'gif' || d.type === 'round' || /^video\//.test(d.mime_type || '');
      var isImg = d.type === 'photo' || /^image\/(jpeg|png|webp|gif)/.test(d.mime_type || '');
      if (!isVid && !isImg) return null;
      target = d;
      thumbSize = small(d.thumbs);
      var ext = (d.mime_type || '').split('/')[1] || (isVid ? 'mp4' : 'jpg');
      item = Object.assign({}, base, { type: d.type === 'gif' ? 'gif' : isVid ? 'video' : 'photo', ext: ext === 'jpeg' ? 'jpg' : ext.replace(/[^a-z0-9]/g, '') || 'bin', w: d.w || 0, h: d.h || 0, size: d.size || 0 });
      if (d.duration > 0) item.dur = d.duration;
    } else return null;
    if (withThumb && target) {
      try {
        var blob = thumbSize ? await DL().downloadMedia({ media: target, thumb: thumbSize }) : item.type === 'photo' && (item.size || 0) < 3e6 ? await DL().downloadMedia({ media: target }) : null;
        if (blob) item.thumb = await toData(blob);
      } catch (e) {}
    }
    return item;
  }
  async function postOf(x, peerId, withThumb) {
    var media = await mediaOf(x, peerId, withThumb);
    if (!media) return null;
    var info = await infoOf(peerId);
    var id = msgId(x.mid || x.id);
    return {
      platform: 'tg',
      postId: Math.abs(peerId) + '_' + id,
      user: info.username || info.title,
      userName: info.title,
      date: (x.date || 0) * 1000 || Date.now(),
      postUrl: info.username ? 'https://t.me/' + info.username + '/' + id : peerId < 0 ? 'https://t.me/c/' + -peerId + '/' + id : 'https://web.telegram.org/k/#' + peerId,
      repost: !!x.fwd_from,
      // Chỉ chú thích của ảnh/video
      text: typeof x.message === 'string' ? x.message.slice(0, 500) : '',
      media: [media],
    };
  }
  var cursor = new Map();
  async function page(peerId, more) {
    var m = M();
    var cur = cursor.get(peerId) || { offsetId: 0, end: false };
    if (more && cur.end) return { posts: [], end: true };
    var r = await m.appMessagesManager.getHistory({ peerId: peerId, inputFilter: { _: 'inputMessagesFilterPhotoVideo' }, offsetId: more ? cur.offsetId : 0, limit: more ? 100 : 60 });
    var mids = (r && r.history) || [];
    var posts = [];
    for (var i = 0; i < mids.length; i += 4) {
      var part = await Promise.all(
        mids.slice(i, i + 4).map(async function (mid) {
          try {
            var x = await m.appMessagesManager.getMessageByPeer(peerId, mid);
            return x ? await postOf(x, peerId, true) : null;
          } catch (e) {
            return null;
          }
        })
      );
      part.forEach(function (p) { if (p) posts.push(p); });
    }
    if (mids.length) cur.offsetId = mids[mids.length - 1];
    cur.end = !mids.length || !!(r && r.isEnd && (r.isEnd.top || r.isEnd.both)) || mids.length < 5;
    cursor.set(peerId, cur);
    return { posts: posts, end: cur.end, count: (r && r.count) || 0 };
  }
  async function msgOf(peerId, mid) {
    var x = null;
    try {
      x = await M().appMessagesManager.getMessageByPeer(peerId, mid);
    } catch (e) {}
    if (x && x.media) return x;
    try {
      var r = await M().appMessagesManager.reloadMessages(peerId, mid);
      x = Array.isArray(r) ? r[0] : r;
    } catch (e) {}
    if (x && x.media) return x;
    try {
      await M().appMessagesManager.getHistory({ peerId: peerId, inputFilter: { _: 'inputMessagesFilterPhotoVideo' }, offsetId: mid + 1, limit: 3 });
      x = await M().appMessagesManager.getMessageByPeer(peerId, mid);
    } catch (e) {}
    return x && x.media ? x : null;
  }
  var norm = function (v) {
    return String(v || '').toLowerCase().replace(/[\s_@.-]+/g, '');
  };
  async function findPeer(name) {
    name = name.replace(/^@/, '');
    try {
      var p = await M().appUsersManager.resolveUsername(name);
      if (p && p.id) return p._ === 'user' ? +p.id : -Math.abs(+p.id);
    } catch (e) {}
    try {
      var r = await M().appUsersManager.searchContacts(name, 20);
      var ids = ((r && r.my_results) || []).concat((r && r.results) || []).map(function (x) {
        return typeof x === 'object' && x ? x.peerId || x.id : x;
      }).filter(function (x) { return +x; });
      var first = 0;
      for (var i = 0; i < ids.length; i++) {
        var info = await infoOf(+ids[i]);
        if (norm(info.title) === norm(name) || norm(info.username) === norm(name)) return +ids[i];
        if (!first && r.my_results && r.my_results.length) first = +ids[i];
      }
      return first;
    } catch (e) {}
    return 0;
  }

  // File bản gốc đang được app đọc từng khúc
  var blobs = new Map();
  var blobSeq = 0;
  var b64 = function (buf) {
    var bytes = new Uint8Array(buf);
    var s = '';
    for (var i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(s);
  };

  window.__mtTG = {
    ready: function () {
      return ok();
    },
    peer: function () {
      need();
      return currentPeer();
    },
    info: async function (peer) {
      need();
      return infoOf(+peer);
    },
    page: async function (peer, more) {
      need();
      var peerId = +peer || currentPeer();
      if (!peerId) return { posts: [], end: true, peer: 0 };
      var r = await page(peerId, !!more);
      r.peer = peerId;
      return r;
    },
    resolve: async function (name) {
      need();
      return findPeer(String(name || ''));
    },
    post: async function (peer, mid) {
      need();
      var x = await msgOf(+peer, +mid);
      return x ? await postOf(x, +peer, false) : null;
    },
    open: async function (peer, mid) {
      need();
      var x = await msgOf(+peer, +mid);
      var md = x && x.media;
      if (!md) throw new Error('no media');
      var blob;
      if (md._ === 'messageMediaPhoto') blob = await DL().downloadMedia({ media: md.photo, thumb: big(md.photo.sizes) });
      else if (md.document) blob = await DL().downloadMedia({ media: md.document });
      if (!blob) throw new Error('no blob');
      var token = 'b' + ++blobSeq;
      blobs.set(token, blob);
      return { token: token, size: blob.size, mime: blob.type || '' };
    },
    chunk: async function (token, offset, len) {
      var blob = blobs.get(token);
      if (!blob) throw new Error('gone');
      var buf = await blob.slice(+offset, +offset + +len).arrayBuffer();
      return b64(buf);
    },
    close: function (token) {
      blobs.delete(token);
      return true;
    },
  };

  // Tab mở bằng #@tên mà Telegram không có username đó (nhóm riêng): tìm theo tên rồi mở
  var sleep = function (ms) {
    return new Promise(function (r) { setTimeout(r, ms); });
  };
  if (/^#@[\w]{3,}$/.test(location.hash)) {
    var wantName = location.hash.slice(2);
    (async function () {
      for (var i = 0; i < 40 && !ok(); i++) await sleep(1000);
      if (!ok()) return;
      await sleep(2500);
      try {
        if (currentPeer()) return;
        var id = await findPeer(wantName);
        if (id) {
          location.hash = '#' + id;
          location.reload();
        }
      } catch (e) {}
    })();
  }

  // Đổi chat: báo tên chat và gửi trang media đầu cho app
  var lastPeer = 0;
  var busy = false;
  setInterval(async function () {
    if (busy || !ok()) return;
    var peer = 0;
    try {
      peer = currentPeer();
    } catch (e) {}
    if (!peer || peer === lastPeer) return;
    lastPeer = peer;
    busy = true;
    try {
      var info = await infoOf(peer);
      send({ k: 'tgchat', peer: peer, title: info.title || '', username: info.username || '' });
      var r = await page(peer, false);
      if (r.posts.length) send({ k: 'tgposts', posts: r.posts, peer: peer });
    } catch (e) {
    } finally {
      busy = false;
    }
  }, 1500);
})();

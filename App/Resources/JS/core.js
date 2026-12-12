'use strict';
/*
 * Chạy trong JavaScriptCore (không có trình duyệt). Gồm:
 *  - bộ nạp module kiểu CommonJS tối giản để dùng NGUYÊN file extract.js / fbstories.js của bản Windows;
 *  - polyfill URL (JavaScriptCore không có);
 *  - các hàm `mt.*` mà Swift gọi, trả về chuỗi JSON.
 */
var __mods = {};
var __defs = {};
function __def(name, fn) {
  __defs[name] = fn;
}
function require(name) {
  var n = String(name).replace(/^\.\//, '').replace(/\.js$/, '');
  if (__mods[n]) return __mods[n].exports;
  var fn = __defs[n];
  if (!fn) return {};
  var module = { exports: {} };
  __mods[n] = module;
  fn(module, module.exports, require);
  return module.exports;
}

// ---------- URL (chỉ phần extract.js cần: link tuyệt đối) ----------
if (typeof URL === 'undefined') {
  var URLSearchParamsLite = function (search) {
    this._list = [];
    var s = String(search || '').replace(/^\?/, '');
    if (!s) return;
    var parts = s.split('&');
    for (var i = 0; i < parts.length; i++) {
      if (!parts[i]) continue;
      var eq = parts[i].indexOf('=');
      var k = eq >= 0 ? parts[i].slice(0, eq) : parts[i];
      var v = eq >= 0 ? parts[i].slice(eq + 1) : '';
      var dec = function (x) {
        try {
          return decodeURIComponent(x.replace(/\+/g, ' '));
        } catch (e) {
          return x;
        }
      };
      this._list.push([dec(k), dec(v)]);
    }
  };
  URLSearchParamsLite.prototype.get = function (k) {
    for (var i = 0; i < this._list.length; i++) if (this._list[i][0] === k) return this._list[i][1];
    return null;
  };
  URLSearchParamsLite.prototype.has = function (k) {
    return this.get(k) !== null;
  };
  globalThis.URLSearchParams = URLSearchParamsLite;

  var URLLite = function (url, base) {
    var s = String(url);
    var m = /^([a-z][a-z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/i.exec(s);
    if (!m && base !== undefined) {
      var b = new URLLite(base);
      if (/^\/\//.test(s)) return new URLLite(b.protocol + s);
      if (/^\//.test(s)) return new URLLite(b.origin + s);
      if (/^[?#]/.test(s)) return new URLLite(b.origin + b.pathname + s);
      return new URLLite(b.origin + b.pathname.replace(/[^\/]*$/, '') + s);
    }
    if (!m) throw new TypeError('Invalid URL: ' + s);
    var auth = m[2];
    var at = auth.lastIndexOf('@');
    var hostport = at >= 0 ? auth.slice(at + 1) : auth;
    var hp = /^(\[[^\]]+\]|[^:]*)(?::(\d+))?$/.exec(hostport) || [hostport, hostport, ''];
    this.protocol = m[1].toLowerCase();
    this.hostname = (hp[1] || '').toLowerCase();
    this.port = hp[2] || '';
    this.host = this.hostname + (this.port ? ':' + this.port : '');
    this.origin = this.protocol + '//' + this.host;
    this.pathname = m[3] || '/';
    this.search = m[4] && m[4] !== '?' ? m[4] : '';
    this.hash = m[5] && m[5] !== '#' ? m[5] : '';
    this.href = this.origin + this.pathname + this.search + this.hash;
    this.searchParams = new URLSearchParamsLite(this.search);
  };
  URLLite.prototype.toString = function () {
    return this.href;
  };
  globalThis.URL = URLLite;
}

// ---------- Hàm cho Swift ----------
var mt = (function () {
  function str(v) {
    return v === undefined || v === null ? '' : String(v);
  }
  function num(v) {
    var n = +v;
    return isFinite(n) ? n : 0;
  }
  // Chuẩn hóa để Swift đọc bằng Codable (kiểu dữ liệu cố định)
  function normMedia(m) {
    if (!m || typeof m !== 'object') return null;
    var o = {
      id: str(m.id),
      type: m.type === 'video' || m.type === 'gif' ? m.type : 'photo',
      url: typeof m.url === 'string' && m.url ? m.url : null,
      ext: str(m.ext) || (m.type === 'photo' ? 'jpg' : 'mp4'),
    };
    if (!o.id) return null;
    var optStr = ['thumb', 'view', 'did', 'cid', 'fbFull', 'fbVideo', 'dashV', 'dashA'];
    for (var i = 0; i < optStr.length; i++) {
      var k = optStr[i];
      if (m[k] !== undefined && m[k] !== null && m[k] !== '') o[k] = str(m[k]);
    }
    if (m.w) o.w = num(m.w);
    if (m.h) o.h = num(m.h);
    if (m.dur) o.dur = num(m.dur);
    if (m.size) o.size = num(m.size);
    if (m.tgw && typeof m.tgw === 'object') o.tgw = { peer: num(m.tgw.peer), mid: num(m.tgw.mid) };
    return o;
  }
  function normPost(p) {
    if (!p || typeof p !== 'object' || !p.platform || p.postId === undefined) return null;
    var media = [];
    var list = Array.isArray(p.media) ? p.media : [];
    for (var i = 0; i < list.length; i++) {
      var m = normMedia(list[i]);
      if (m) media.push(m);
    }
    var o = {
      platform: str(p.platform),
      postId: str(p.postId),
      user: str(p.user),
      date: num(p.date) || Date.now(),
      postUrl: str(p.postUrl),
      repost: !!p.repost,
      text: typeof p.text === 'string' ? p.text.slice(0, 1500) : '',
      media: media,
    };
    if (p.userName) o.userName = str(p.userName);
    if (p.story) o.story = true;
    return o;
  }
  function normList(list) {
    var out = [];
    for (var i = 0; i < (list || []).length; i++) {
      var p = normPost(list[i]);
      if (p) out.push(p);
    }
    return out;
  }

  var X = function () {
    return require('extract');
  };

  // body của một response / trang → danh sách post
  function extract(platform, body) {
    try {
      if (platform === 'tg') return JSON.stringify(normList(X().tgPosts(body)));
      var datas = X().parseBody(body);
      var list = [];
      for (var i = 0; i < datas.length; i++) {
        var got = X().extractPosts(platform, datas[i]);
        for (var j = 0; j < got.length; j++) list.push(got[j]);
      }
      return JSON.stringify(normList(list));
    } catch (e) {
      return '[]';
    }
  }

  function platformOfUrl(url) {
    try {
      return X().platformOfUrl(url) || '';
    } catch (e) {
      return '';
    }
  }

  // Facebook: trang ảnh facebook.com/photo/?fbid=<id> → link ảnh lớn nhất (giống main/facebook.js)
  function fbFullPhoto(html, id) {
    try {
      var datas = X().parseBody(html);
      var best = null;
      for (var i = 0; i < datas.length; i++) {
        X().walk(datas[i], function (o) {
          if (String(o.id) !== id) return;
          var keys = ['image', 'viewer_image', 'photo_image'];
          for (var k = 0; k < keys.length; k++) {
            var v = o[keys[k]];
            if (v && typeof v.uri === 'string' && /^https:/.test(v.uri) && (!best || (+v.width || 0) > best.w)) best = { uri: v.uri, w: +v.width || 0 };
          }
        });
      }
      return best ? best.uri : '';
    } catch (e) {
      return '';
    }
  }

  // Facebook: trang facebook.com/watch/?v=<id> → link video HD
  function fbVideo(html, id) {
    try {
      var datas = X().parseBody(html);
      var url = null;
      for (var i = 0; i < datas.length; i++) {
        X().walk(datas[i], function (o) {
          if (!url && String(o.id) === id && (o.progressive_urls || o.videoDeliveryResponseFragment || o.browser_native_hd_url || o.playable_url)) url = X().fbVideoUrl(o);
        });
      }
      return url || '';
    } catch (e) {
      return '';
    }
  }

  // Mã "token" cho cdn.syndication.twimg.com (giống fetchXSyndication của bản Windows)
  function xSynToken(id) {
    return ((Number(id) / 1e15) * Math.PI).toString(36).replace(/(0+|\.)/g, '');
  }

  return { xSynToken: xSynToken, extract: extract, platformOfUrl: platformOfUrl, fbFullPhoto: fbFullPhoto, fbVideo: fbVideo, normList: function (j) { try { return JSON.stringify(normList(JSON.parse(j))); } catch (e) { return '[]'; } } };
})();

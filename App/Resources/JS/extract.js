'use strict';
/*
 * Đọc dữ liệu JSON / HTML của từng nền tảng và rút ra danh sách post + media chất lượng cao nhất.
 * Post chuẩn hóa: { platform, postId, user, date, postUrl, repost?, media: [{ id, type, url, ext, thumb?, w?, h?, did?, cid? }] }
 * thumb: ảnh nhỏ cho Media grid (với video là ảnh bìa); w/h: kích thước gốc để xếp ô đúng tỉ lệ.
 */

const PLATFORM_HOSTS = {
  x: ['x.com', 'twitter.com'],
  tumblr: ['tumblr.com'],
  bsky: ['bsky.app'],
  threads: ['threads.com', 'threads.net'],
  ig: ['instagram.com'],
  tg: ['t.me', 'telegram.me', 'telegram.org', 'telesco.pe'],
  fb: ['facebook.com', 'fb.com', 'fb.watch'],
};
const PLATFORM_NAMES = { x: 'X', tumblr: 'Tumblr', bsky: 'Bluesky', threads: 'Threads', ig: 'Instagram', tg: 'Telegram', fb: 'Facebook' };

function platformOfUrl(url) {
  try {
    const host = new URL(url).hostname.replace(/^www\./, '');
    for (const [id, hosts] of Object.entries(PLATFORM_HOSTS)) {
      if (hosts.some((h) => host === h || host.endsWith('.' + h))) return id;
    }
  } catch {}
  return null;
}

function extOf(url, fallback = 'jpg') {
  try {
    const m = new URL(url).pathname.match(/\.([a-z0-9]{2,5})$/i);
    if (m) return m[1].toLowerCase();
  } catch {}
  return fallback;
}

// ---------- Duyệt sâu JSON ----------
function walk(root, visit, limit = 3_000_000) {
  const stack = [root];
  let n = 0;
  while (stack.length && n++ < limit) {
    const o = stack.pop();
    if (!o || typeof o !== 'object') continue;
    if (Array.isArray(o)) {
      for (let i = o.length - 1; i >= 0; i--) if (o[i] && typeof o[i] === 'object') stack.push(o[i]);
      continue;
    }
    visit(o);
    for (const k in o) {
      const v = o[k];
      if (v && typeof v === 'object') stack.push(v);
    }
  }
}

// ---------- X ----------
function xPhotoUrl(mediaUrl) {
  // https://pbs.twimg.com/media/ABC.jpg -> https://pbs.twimg.com/media/ABC?format=jpg&name=orig
  const m = mediaUrl.match(/^(https:\/\/pbs\.twimg\.com\/media\/[\w-]+)\.(\w+)/);
  if (m) return { url: `${m[1]}?format=${m[2]}&name=orig`, ext: m[2] };
  return { url: mediaUrl, ext: extOf(mediaUrl) };
}

function xBestVariant(videoInfo) {
  const vs = (videoInfo && videoInfo.variants) || [];
  const mp4 = vs.filter((v) => (v.content_type || '').includes('mp4') && v.url);
  mp4.sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0));
  return mp4[0] ? mp4[0].url : null;
}

// Ảnh nhỏ (tối đa ~680px) cho lưới
function xThumb(mediaUrl) {
  const m = (mediaUrl || '').match(/^(https:\/\/pbs\.twimg\.com\/media\/[\w-]+)\.(\w+)/);
  return m ? `${m[1]}?format=${m[2]}&name=small` : mediaUrl || null;
}

function xMediaList(list) {
  const out = [];
  for (const m of list || []) {
    if (!m) continue;
    const id = m.id_str || m.media_key || m.media_url_https;
    const src = m.media_url_https || m.media_url || '';
    const oi = m.original_info || (m.sizes && m.sizes.large) || {};
    const dims = { w: oi.width || oi.w || 0, h: oi.height || oi.h || 0 };
    if (m.type === 'photo') {
      const p = xPhotoUrl(src);
      out.push({ id: String(id), type: 'photo', url: p.url, ext: p.ext, thumb: xThumb(src), ...dims });
    } else if (m.type === 'video' || m.type === 'animated_gif') {
      const url = xBestVariant(m.video_info);
      const ms = m.video_info && m.video_info.duration_millis;
      if (url) out.push({ id: String(id), type: m.type === 'animated_gif' ? 'gif' : 'video', url, ext: 'mp4', thumb: src || null, ...dims, ...(ms > 0 ? { dur: ms / 1000 } : {}) });
    }
  }
  return out;
}

function xPostFromTweet(o) {
  const legacy = o.legacy;
  // Kiểu cũ: legacy.extended_entities.media; kiểu mới (2026): o.media_entities2, legacy chỉ còn link
  const hasSrc = (l) => Array.isArray(l) && l.some((m) => m && (m.media_url_https || m.media_url));
  const cands = [legacy.extended_entities && legacy.extended_entities.media, o.media_entities2, legacy.entities && legacy.entities.media];
  const list = cands.find(hasSrc);
  if (!list) return null;
  const ur = o.core && o.core.user_results && o.core.user_results.result;
  const user = (ur && ((ur.legacy && ur.legacy.screen_name) || (ur.core && ur.core.screen_name))) || 'unknown';
  const media = xMediaList(list);
  if (!media.length) return null;
  const postId = String(o.rest_id);
  return {
    platform: 'x',
    postId,
    user,
    date: Date.parse(legacy.created_at) || (o.details && o.details.created_at_ms) || Date.now(),
    postUrl: `https://x.com/${user}/status/${postId}`,
    repost: !!(legacy.retweeted_status_result || o.retweeted_status_result || o.__repost),
    text: clip(
      (o.note_tweet && o.note_tweet.note_tweet_results && o.note_tweet.note_tweet_results.result && o.note_tweet.note_tweet_results.result.text) ||
        (o.details && o.details.full_text) ||
        legacy.full_text
    ),
    media,
  };
}

// Kết quả từ cdn.syndication.twimg.com (dự phòng khi chưa bắt được dữ liệu)
function xPostFromSyndication(j) {
  if (!j || !j.id_str || !j.mediaDetails) return null;
  const media = xMediaList(j.mediaDetails);
  if (!media.length) return null;
  const user = (j.user && j.user.screen_name) || 'unknown';
  return {
    platform: 'x',
    postId: j.id_str,
    user,
    date: Date.parse(j.created_at) || Date.now(),
    postUrl: `https://x.com/${user}/status/${j.id_str}`,
    text: clip(j.text),
    media,
  };
}

// Chữ của post (caption) để tìm kiếm trong Media grid
const clip = (t) => (typeof t === 'string' ? t.slice(0, 1500) : '');

// ---------- Instagram / Threads ----------
function bestCandidate(list) {
  let best = null;
  for (const c of list || []) {
    if (!c || !c.url) continue;
    if (!best || (c.width || 0) * (c.height || 0) > (best.width || 0) * (best.height || 0)) best = c;
  }
  return best;
}

// Ảnh nhỏ nhất nhưng vẫn rộng ít nhất 320px
function smallCandidate(list) {
  const ok = (list || []).filter((c) => c && c.url && (c.width || 0) >= 320);
  ok.sort((a, b) => (a.width || 0) - (b.width || 0));
  return ok[0] || bestCandidate(list);
}

// Độ dài trong DASH manifest: mediaPresentationDuration="PT1H2M3.5S"
function dashDuration(xml) {
  const m = typeof xml === 'string' && /mediaPresentationDuration="PT(?:([\d.]+)H)?(?:([\d.]+)M)?(?:([\d.]+)S)?"/.exec(xml);
  return m ? (+m[1] || 0) * 3600 + (+m[2] || 0) * 60 + (+m[3] || 0) : 0;
}

function metaItemMedia(item) {
  const id = String(item.pk || item.id || item.code || '');
  const cands = item.image_versions2 && item.image_versions2.candidates;
  const img = bestCandidate(cands);
  const small = smallCandidate(cands);
  const extra = {
    thumb: small ? small.url : null,
    w: item.original_width || (img && img.width) || 0,
    h: item.original_height || (img && img.height) || 0,
  };
  if (item.video_versions && item.video_versions.length) {
    const v = bestCandidate(item.video_versions);
    const dur = item.video_duration > 0 ? +item.video_duration : dashDuration(item.video_dash_manifest);
    if (v) return { id, type: 'video', url: v.url, ext: 'mp4', ...extra, ...(dur > 0 ? { dur } : {}) };
  }
  if (img) return { id, type: 'photo', url: img.url, ext: extOf(img.url, 'jpg') === 'webp' ? 'webp' : extOf(img.url, 'jpg'), ...extra };
  return null;
}

function metaPost(o, platform) {
  const items = o.carousel_media && o.carousel_media.length ? o.carousel_media : [o];
  const media = items.map(metaItemMedia).filter(Boolean);
  if (!media.length) return null;
  const user = (o.user && o.user.username) || (o.owner && o.owner.username) || 'unknown';
  const code = o.code;
  // Bài collab: hiện trên trang của tất cả đồng tác giả
  const coauthors = (o.coauthor_producers || []).map((u) => u && u.username).filter(Boolean);
  return {
    platform,
    postId: code,
    user,
    ...(coauthors.length ? { coauthors } : {}),
    date: o.taken_at ? o.taken_at * 1000 : Date.now(),
    postUrl: platform === 'ig' ? `https://www.instagram.com/p/${code}/` : `https://www.threads.com/@${user}/post/${code}`,
    text: clip((o.caption && o.caption.text) || ''),
    media,
  };
}

// ---------- Tumblr (NPF) ----------
function tumblrBlocks(o) {
  const blocks = [];
  const push = (arr) => Array.isArray(arr) && arr.forEach((b) => b && blocks.push(b));
  (o.trail || []).forEach((t) => t && push(t.content));
  push(o.content);
  return blocks;
}

function tumblrPost(o) {
  const postId = o.idString || o.id_string || (typeof o.id === 'string' ? o.id : null);
  if (!postId || !/^\d+$/.test(postId)) return null;
  const blog = o.blogName || o.blog_name || (o.blog && o.blog.name);
  if (!blog) return null;
  const media = [];
  for (const b of tumblrBlocks(o)) {
    if (b.type === 'image' && Array.isArray(b.media)) {
      let best = null;
      for (const m of b.media) {
        if (!m || !m.url) continue;
        if (!best || (m.width || 0) * (m.height || 0) > (best.width || 0) * (best.height || 0)) best = m;
      }
      if (!best) continue;
      let ext = extOf(best.url, 'jpg');
      // GIF của Tumblr giờ có đuôi .gifv (thực chất là WebP động nén lại).
      // Đổi .gifv → .gif sẽ được file GIF gốc, chất lượng cao hơn.
      const gifv = ext === 'gifv';
      const isGif = gifv || ext === 'gif' || (best.type || '').includes('gif');
      const url = gifv ? best.url.replace(/\.gifv(\?.*)?$/i, '.gif') : best.url;
      if (gifv) ext = 'gif';
      const key = best.url.split('/').slice(-2).join('/'); // giữ nguyên khóa cũ để không tải trùng file đã có
      // Ảnh nhỏ cho lưới: cỡ nhỏ nhất rộng từ 400px
      const smalls = b.media.filter((m) => m && m.url && (m.width || 0) >= 400 && !m.cropped).sort((a, c) => a.width - c.width);
      const thumb = (smalls[0] || best).url;
      const item = { id: key, type: isGif ? 'gif' : 'photo', url, ext, thumb, w: best.width || 0, h: best.height || 0 };
      if (gifv) item.view = best.url; // xem trong app bằng bản WebP cho nhẹ
      media.push(item);
    } else if (b.type === 'video') {
      // Video do Tumblr lưu (.mp4 trên va.media hoặc .mov trên 64.media). Video nhúng YouTube/Vimeo... thì bỏ qua.
      const m = Array.isArray(b.media) ? b.media[0] : b.media;
      const url = (m && m.url) || (b.provider === 'tumblr' && b.url) || null;
      const isFile = url && (/\.(mp4|mov|webm|m4v)(\?|$)/i.test(url) || /^video\//.test((m && m.type) || ''));
      if (isFile && /tumblr\.com\//.test(url)) {
        const poster = Array.isArray(b.poster) ? b.poster[0] : b.poster;
        media.push({
          id: url.split('/').pop().split('?')[0],
          type: 'video',
          url,
          ext: extOf(url, 'mp4') === 'mov' ? 'mp4' : extOf(url, 'mp4'),
          thumb: (poster && poster.url) || null,
          w: (m && m.width) || (poster && poster.width) || 0,
          h: (m && m.height) || (poster && poster.height) || 0,
          ...(b.duration > 0 ? { dur: +b.duration } : {}),
        });
      }
    }
  }
  // Post kiểu cũ (legacy) của API chính thức khi không dùng npf
  if (!media.length && Array.isArray(o.photos)) {
    o.photos.forEach((p) => {
      const s = p.original_size || (p.alt_sizes && p.alt_sizes[0]);
      if (!s || !s.url) return;
      const small = (p.alt_sizes || []).filter((a) => a.width >= 400).sort((a, c) => a.width - c.width)[0];
      const gifv = extOf(s.url) === 'gifv';
      const url = gifv ? s.url.replace(/\.gifv(\?.*)?$/i, '.gif') : s.url;
      media.push({ id: s.url.split('/').slice(-2).join('/'), type: gifv || extOf(s.url) === 'gif' ? 'gif' : 'photo', url, ext: gifv ? 'gif' : extOf(s.url), thumb: (small || s).url, w: s.width || 0, h: s.height || 0, ...(gifv ? { view: s.url } : {}) });
    });
  }
  if (!media.length) return null;
  // Bỏ trùng (reblog chứa lại cùng ảnh)
  const seen = new Set();
  const uniq = media.filter((m) => (seen.has(m.id) ? false : seen.add(m.id)));
  const ts = o.timestamp ? o.timestamp * 1000 : Date.now();
  return {
    platform: 'tumblr',
    postId,
    user: blog,
    date: ts,
    postUrl: o.postUrl || o.post_url || `https://www.tumblr.com/${blog}/${postId}`,
    // Reblog: có id bài gốc, hoặc nội dung nằm trong trail của blog khác
    repost: !!(o.rebloggedFromId || o.reblogged_from_id || o.rebloggedRootId || o.reblogged_root_id) ||
      (Array.isArray(o.trail) && o.trail.some((t) => t && t.blog && t.blog.name && t.blog.name !== blog)),
    text: clip(
      [
        ...tumblrBlocks(o).filter((b) => b.type === 'text' && typeof b.text === 'string').map((b) => b.text),
        o.summary || '',
        ...(Array.isArray(o.tags) ? o.tags.map((x) => '#' + x) : []),
      ].join(' ')
    ),
    media: uniq,
  };
}

// ---------- Bluesky ----------
function bskyEmbedMedia(embed, did) {
  if (!embed) return [];
  const t = embed.$type || '';
  if (t.startsWith('app.bsky.embed.images')) {
    return (embed.images || [])
      .map((im) => {
        const cid = im.image && ((im.image.ref && im.image.ref.$link) || im.image.cid);
        const mime = (im.image && im.image.mimeType) || 'image/jpeg';
        if (!cid) return null;
        const ext = mime.split('/')[1] === 'jpeg' ? 'jpg' : mime.split('/')[1] || 'jpg';
        const ar = im.aspectRatio || {};
        return {
          id: cid, type: mime.includes('gif') ? 'gif' : 'photo', did, cid, ext, url: null,
          thumb: `https://cdn.bsky.app/img/feed_thumbnail/plain/${did}/${cid}@jpeg`,
          view: `https://cdn.bsky.app/img/feed_fullsize/plain/${did}/${cid}@jpeg`,
          w: ar.width || 0, h: ar.height || 0,
        };
      })
      .filter(Boolean);
  }
  if (t.startsWith('app.bsky.embed.video')) {
    const cid = embed.video && ((embed.video.ref && embed.video.ref.$link) || embed.video.cid);
    const ar = embed.aspectRatio || {};
    return cid
      ? [{ id: cid, type: 'video', did, cid, ext: 'mp4', url: null, thumb: `https://video.bsky.app/watch/${encodeURIComponent(did)}/${cid}/thumbnail.jpg`, w: ar.width || 0, h: ar.height || 0 }]
      : [];
  }
  if (t.startsWith('app.bsky.embed.recordWithMedia')) return bskyEmbedMedia(embed.media, did);
  return [];
}

function bskyPost(o) {
  const m = /^at:\/\/([^/]+)\/app\.bsky\.feed\.post\/([\w]+)$/.exec(o.uri);
  if (!m) return null;
  const did = (o.author && o.author.did) || m[1];
  const media = bskyEmbedMedia(o.record && o.record.embed, did);
  if (!media.length) return null;
  const handle = o.author.handle || did;
  return {
    platform: 'bsky',
    postId: m[2],
    user: handle.replace(/\.bsky\.social$/, ''),
    date: Date.parse(o.record.createdAt) || Date.now(),
    postUrl: `https://bsky.app/profile/${handle}/post/${m[2]}`,
    repost: !!o.__repost,
    text: clip(o.record && o.record.text),
    media,
  };
}

// ---------- Telegram (trang xem trước công khai t.me/s/<kênh>) ----------
// Trang trả về HTML (lần đầu) hoặc một chuỗi JSON chứa HTML (khi cuộn tải thêm)
const tgUnesc = (s) => String(s || '').replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#0?39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>');
const tgText = (h) =>
  tgUnesc(
    String(h || '')
      .replace(/<br\s*\/?>/gi, '\n')
      .replace(/<[^>]+>/g, '')
  ).replace(/&nbsp;/g, ' ');
const tgBg = (style) => {
  const m = /background-image:url\('([^']+)'\)/.exec(style || '');
  return m ? tgUnesc(m[1]) : null;
};
const tgDur = (t) => {
  const p = String(t || '').trim().split(':').map(Number);
  if (!p.length || p.some(isNaN)) return 0;
  return p.reduce((a, b) => a * 60 + b, 0);
};
function tgPosts(body) {
  let html = body || '';
  const t = html.trim();
  if (t[0] === '"') {
    try {
      html = JSON.parse(t);
    } catch {}
  }
  if (typeof html !== 'string' || !html.includes('data-post="')) return [];
  const out = [];
  const blocks = html.split(/<div class="tgme_widget_message_wrap/).slice(1);
  for (const b of blocks) {
    const pm = /data-post="([\w]+)\/(\d+)"/.exec(b);
    if (!pm) continue;
    const [, chan, num] = pm;
    const media = [];
    // Ảnh (đơn và album): kích thước từ padding-top (%) hoặc data-ratio (rộng/cao)
    const reP = /<a class="tgme_widget_message_photo_wrap[^"]*"([^>]*)>([\s\S]*?)<\/a>/g;
    let m;
    while ((m = reP.exec(b))) {
      const attrs = m[1];
      const st = (/style="([^"]*)"/.exec(attrs) || [])[1] || '';
      const url = tgBg(st);
      if (!url) continue;
      const w = +((/width:(\d+)px/.exec(st) || [])[1] || 0);
      const ratio = +((/data-ratio="([\d.]+)"/.exec(attrs) || [])[1] || 0);
      const pad = +((/padding-top:([\d.]+)%/.exec(m[2]) || [])[1] || 0);
      // Album: khung ô nhỏ, chỉ giữ tỉ lệ
      const W = ratio ? 1000 : w;
      const h = ratio ? Math.round(1000 / ratio) : pad ? Math.round((w * pad) / 100) : 0;
      const href = (/href="https:\/\/t\.me\/[\w]+\/(\d+)/.exec(attrs) || [])[1] || num;
      media.push({ id: `${chan}_${href}_p${media.length}`, type: 'photo', url, ext: extOf(url, 'jpg'), thumb: url, w: W, h });
    }
    // Video (kể cả video tròn): chỉ lấy khi trang có link file (video quá lớn thì trang không cho xem)
    const reV = /<a class="tgme_widget_message_video_player[^"]*"([^>]*)>([\s\S]*?)<\/a>/g;
    while ((m = reV.exec(b))) {
      const inner = m[2];
      const src = (/<video[^>]*\ssrc="([^"]+)"/.exec(inner) || [])[1];
      if (!src) continue;
      const url = tgUnesc(src);
      const thumb = tgBg((/message_video_thumb" style="([^"]*)"/.exec(inner) || [])[1]);
      const ws = (/message_video_wrap" style="([^"]*)"/.exec(inner) || [])[1] || '';
      const w = +((/width:(\d+)px/.exec(ws) || [])[1] || 0);
      const pad = +((/padding-top:([\d.]+)%/.exec(ws) || [])[1] || 0);
      const dur = tgDur((/message_video_duration[^>]*>([^<]*)</.exec(inner) || [])[1]);
      const href = (/href="https:\/\/t\.me\/[\w]+\/(\d+)/.exec(m[1]) || [])[1] || num;
      const gif = /tgme_widget_message_video_wrap[^>]*>[\s\S]*?<video[^>]*\bloop\b/.test(inner) || /message_video_duration[^>]*>\s*GIF/i.test(inner);
      media.push({ id: `${chan}_${href}_v${media.length}`, type: gif ? 'gif' : 'video', url, ext: 'mp4', thumb, ...(pad && pad !== 100 ? { w, h: Math.round((w * pad) / 100) } : {}), ...(dur > 0 ? { dur } : {}) });
    }
    const rm = /<video[^>]*class="tgme_widget_message_roundvideo[^"]*"[^>]*src="([^"]+)"|<video[^>]*src="([^"]+)"[^>]*class="tgme_widget_message_roundvideo/.exec(b);
    if (rm) media.push({ id: `${chan}_${num}_r`, type: 'video', url: tgUnesc(rm[1] || rm[2]), ext: 'mp4', w: 400, h: 400 });
    if (!media.length) continue;
    const dt = /tgme_widget_message_date"[^>]*><time datetime="([^"]+)"/.exec(b);
    const fwd = /tgme_widget_message_forwarded_from/.test(b);
    const txt = (/<div class="tgme_widget_message_text[^"]*"[^>]*>([\s\S]*?)<\/div>/.exec(b) || [])[1];
    out.push({
      platform: 'tg',
      postId: `${chan}_${num}`,
      user: chan,
      date: (dt && Date.parse(dt[1])) || Date.now(),
      postUrl: `https://t.me/${chan}/${num}`,
      repost: fwd,
      text: clip(tgText(txt)),
      media,
    });
  }
  return out;
}

// ---------- Facebook ----------
// Ảnh trong bảng tin chỉ kèm bản thu nhỏ (photo_image); kích thước gốc nằm ở viewer_image (thường không kèm link).
// Khi đó đánh dấu fbFull = id ảnh để lúc tải lấy bản gốc từ trang ảnh (main/facebook.js).
function fbImgs(o) {
  const list = [];
  for (const k of ['viewer_image', 'photo_image', 'image', 'preferred_thumbnail', 'thumbnailImage', 'blurred_image', 'massive_image', 'large_share_image']) {
    let v = o[k];
    if (v && v.image && v.image.uri) v = v.image;
    if (v && typeof v.uri === 'string' && /^https:/.test(v.uri)) list.push({ uri: v.uri, w: +v.width || 0, h: +v.height || 0, blur: k === 'blurred_image' });
  }
  // Ảnh mờ (blurred_image, nền story) chỉ dùng khi không còn ảnh nào khác
  const sharp = list.filter((i) => !i.blur);
  return sharp.length ? sharp : list;
}
function fbVideoUrl(o) {
  let hd = null;
  let sd = null;
  walk(o, (x) => {
    if (Array.isArray(x.progressive_urls)) {
      for (const p of x.progressive_urls) {
        if (!p || !p.progressive_url) continue;
        const q = (p.metadata && p.metadata.quality) || '';
        if (q === 'HD') hd = hd || p.progressive_url;
        else sd = sd || p.progressive_url;
      }
    }
    for (const k of ['browser_native_hd_url', 'playable_url_quality_hd']) if (typeof x[k] === 'string') hd = hd || x[k];
    for (const k of ['browser_native_sd_url', 'playable_url']) if (typeof x[k] === 'string') sd = sd || x[k];
  }, 20000);
  return hd || sd || null;
}
function fbMediaOf(node) {
  const out = [];
  const seen = new Set();
  walk(node, (o) => {
    if (o.attached_story && typeof o.attached_story === 'object') o.attached_story.__skip = true;
    if (o.__skip) return;
    const tn = o.__typename;
    if ((tn !== 'Photo' && tn !== 'Video') || !o.id || seen.has(o.id)) return;
    const imgs = fbImgs(o);
    if (tn === 'Photo') {
      if (!imgs.length) return;
      seen.add(o.id);
      imgs.sort((a, b) => b.w - a.w);
      const best = imgs[0];
      const small = imgs.slice().reverse().find((i) => i.w >= 320) || best;
      const vi = o.viewer_image || {};
      const fullW = +vi.width || best.w;
      const fullH = +vi.height || best.h;
      out.push({ id: String(o.id), type: 'photo', url: best.uri, ext: 'jpg', thumb: small.uri, w: fullW, h: fullH, ...(fullW > best.w ? { fbFull: String(o.id) } : {}) });
    } else {
      const url = fbVideoUrl(o);
      const thumb = imgs.sort((a, b) => a.w - b.w).find((i) => i.w >= 320) || imgs[imgs.length - 1];
      if (!url && !thumb) return;
      seen.add(o.id);
      const dur = o.playable_duration_in_ms > 0 ? o.playable_duration_in_ms / 1000 : o.length_in_second > 0 ? +o.length_in_second : 0;
      out.push({ id: String(o.id), type: 'video', url: url || null, ext: 'mp4', thumb: thumb ? thumb.uri : null, w: +o.width || 0, h: +o.height || 0, fbVideo: String(o.videoId || o.id), ...(dur > 0 ? { dur } : {}) });
    }
  }, 200000);
  return out;
}
function fbUserOf(actor) {
  if (!actor) return 'unknown';
  const url = String(actor.url || actor.profile_url || '');
  const m = /facebook\.com\/(?:people\/[^/]+\/(\d+)|profile\.php\?id=(\d+)|([A-Za-z0-9.]{3,}))/.exec(url);
  return (m && (m[1] || m[2] || m[3])) || actor.id || actor.name || 'unknown';
}
function fbPost(o) {
  // Ưu tiên phần đính kèm của chính bài; bài được chia sẻ lại (attached_story) đọc riêng như một bài repost
  const src = o.attachments && o.attachments.length ? o.attachments : o.comet_sections && o.comet_sections.content ? o.comet_sections.content : null;
  if (!src) return null;
  // Bỏ quảng cáo (bài được tài trợ)
  let ad = false;
  walk(o, (x) => { if (!ad && ((x.sponsored_data && typeof x.sponsored_data === 'object') || (typeof x.ad_id === 'string' && x.ad_id))) ad = true; }, 60000);
  if (ad) return null;
  const media = fbMediaOf(src);
  if (!media.length) return null;
  const actor = (o.actors && o.actors[0]) || (o.comet_sections && o.comet_sections.context_layout && null);
  let date = o.creation_time ? o.creation_time * 1000 : 0;
  if (!date) walk(o.comet_sections || {}, (x) => { if (!date && x.creation_time > 1e9) date = x.creation_time * 1000; }, 20000);
  const user = fbUserOf(actor);
  let text = '';
  walk(o.comet_sections || {}, (x) => { if (!text && x.message && typeof x.message.text === 'string') text = x.message.text; }, 20000);
  if (!text && o.message && typeof o.message.text === 'string') text = o.message.text;
  return {
    platform: 'fb',
    postId: String(o.post_id),
    user,
    ...(actor && actor.name ? { userName: actor.name } : {}),
    date: date || Date.now(),
    postUrl: o.permalink_url || `https://www.facebook.com/${o.post_id}`,
    repost: !!o.__repost,
    text: clip(text),
    media,
  };
}

// Mục "Nổi bật" (Highlights) trên trang cá nhân: bài đăng được ghim, dữ liệu không mang __typename 'Story'
function fbHighlight(unit) {
  const st = unit.if_has_active_content_for_viewer.story;
  if (!st || typeof st !== 'object') return null;
  let postId = st.post_id || null;
  let actor = null;
  let created = st.creation_time || 0;
  walk(st, (x) => {
    if (!postId && x.post_id) postId = x.post_id;
    if (!created && x.creation_time > 1e9) created = x.creation_time;
    if (!actor && Array.isArray(x.actors)) actor = x.actors.find((a) => a && (a.url || a.profile_url)) || null;
  }, 40000);
  if (!postId) return null;
  const p = fbPost({ ...st, post_id: postId, actors: actor ? [actor] : st.actors, creation_time: created, permalink_url: st.url });
  // Bài được ghim lên đầu trang: id giống bài thường nên không bị tải trùng
  if (!p) return null;
  p.pinned = true;
  // Ảnh trong thẻ "Nổi bật" là bản cắt nhỏ, không kèm kích thước: lúc tải lấy bản gốc từ trang ảnh
  p.media.forEach((m) => m.type === 'photo' && !m.w && (m.fbFull = m.id));
  return p;
}

// ---------- Bộ rút trích chung ----------
function extractPosts(platform, data) {
  const posts = [];
  walk(data, (o) => {
    let p = null;
    if (platform === 'x') {
      // Bài gốc nằm trong retweet / quote: đánh dấu là repost (không phải bài của chủ trang)
      if (o.legacy && typeof o.legacy === 'object') {
        for (const r of [o.legacy.retweeted_status_result, o.retweeted_status_result, o.quoted_status_result, o.legacy.quoted_status_result]) {
          const inner = r && r.result && (r.result.tweet || r.result);
          if (inner && typeof inner === 'object') inner.__repost = true;
        }
      }
      if (o.rest_id && o.legacy && typeof o.legacy === 'object' && (o.legacy.extended_entities || o.legacy.entities || o.media_entities2)) p = xPostFromTweet(o);
      else if (o.id_str && o.mediaDetails) p = xPostFromSyndication(o);
    } else if (platform === 'ig' || platform === 'threads') {
      // Cần có username: ảnh con trong bài nhiều ảnh cũng có "code" nhưng không có username, bỏ qua để không tải trùng
      const uname = (o.user && o.user.username) || (o.owner && o.owner.username);
      if (typeof o.code === 'string' && uname && (o.image_versions2 || o.carousel_media || o.video_versions)) p = metaPost(o, platform);
    } else if (platform === 'tumblr') {
      if ((o.idString || o.id_string) && (o.content || o.trail || o.photos)) p = tumblrPost(o);
    } else if (platform === 'bsky') {
      // Bài được repost trong feed: đánh dấu trước khi duyệt tới bài con
      if (o.post && o.reason && /reasonRepost/.test(o.reason.$type || '')) o.post.__repost = true;
      if (typeof o.uri === 'string' && o.author && o.record && o.uri.startsWith('at://')) p = bskyPost(o);
    } else if (platform === 'fb') {
      if (o.attached_story && typeof o.attached_story === 'object') o.attached_story.__repost = true;
      // Đang xem story trong tab Facebook: khay story (bucket) → post story, các story con không đọc lại như bài thường
      const usn = o.unified_stories_with_notes;
      if (usn && Array.isArray(usn.edges) && o.id && usn.edges.some((e) => e && e.node && e.node.attachments)) {
        usn.edges.forEach((e) => e && e.node && (e.node.__fbStory = true));
        require('./fbstories').bucketPosts(o, String(o.id)).posts.forEach((x) => posts.push(x));
      } else if (o.__typename === 'Story' && o.post_id && !o.__fbStory) p = fbPost(o);
      else if (o.__isHighlightUnit && o.if_has_active_content_for_viewer) p = fbHighlight(o);
    }
    if (p) posts.push(p);
  });
  return posts;
}

// Đọc body (JSON, nhiều dòng JSON, hoặc HTML có <script> chứa JSON)
function parseBody(body) {
  const out = [];
  if (!body) return out;
  let s = body.trim();
  if (s.startsWith('for (;;);')) s = s.slice(9);
  if (s[0] === '{' || s[0] === '[') {
    try {
      out.push(JSON.parse(s));
      return out;
    } catch {}
    for (const line of s.split('\n')) {
      const l = line.trim();
      if (l[0] === '{') {
        try {
          out.push(JSON.parse(l));
        } catch {}
      }
    }
    return out;
  }
  if (s[0] === '<') {
    const re = /<script[^>]*>([\s\S]*?)<\/script>/gi;
    let m;
    while ((m = re.exec(s))) {
      const c = m[1].trim();
      if (c.length < 50) continue;
      if (c[0] === '{' || c[0] === '[') {
        try {
          out.push(JSON.parse(c));
        } catch {}
      } else if (c.includes('___INITIAL_STATE___')) {
        const a = c.indexOf('{');
        const b = c.lastIndexOf('}');
        if (a >= 0 && b > a) {
          try {
            out.push(JSON.parse(c.slice(a, b + 1)));
          } catch {}
        }
      } else if (c.includes('value:"{')) {
        // X (2026): dữ liệu Relay nhúng trong HTML dạng chuỗi JS: value:"{\"data\":...}"
        const re2 = /value:"((?:[^"\\]|\\.)*)"/g;
        let v;
        while ((v = re2.exec(c))) {
          if (v[1].length < 100) continue;
          try {
            out.push(JSON.parse(JSON.parse('"' + v[1] + '"')));
          } catch {}
        }
      }
    }
  }
  return out;
}

module.exports = { platformOfUrl, extractPosts, parseBody, tgPosts, fbVideoUrl, fbMediaOf, fbUserOf, walk, extOf, xPhotoUrl, PLATFORM_NAMES, metaItemMedia };

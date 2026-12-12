// Story Facebook.
// Giống Story Instagram: không gọi API riêng, chỉ tải trang như trình duyệt rồi đọc dữ liệu Facebook nhúng sẵn.
//  1. Trang cá nhân (facebook.com/<tên>) có "story_bucket" = mã khay story của người đó (khác mã người dùng).
//  2. Trang facebook.com/stories/<mã khay>/ nhúng sẵn từng story: ảnh gốc (1080×1920) hoặc video có bản HD.
// Chỉ tải trang (không chạy script của Facebook) nên không đánh dấu "đã xem" story.
// Facebook không còn Highlights kiểu Instagram: mục "Nổi bật" trên trang cá nhân là bài đăng được ghim,
// được đọc như bài thường trong extract.js (HighlightPostUnit).
const { parseBody, walk, fbMediaOf, fbUserOf } = require('./extract');

const CACHE_MS = 2 * 60 * 1000;
const BUCKET_MS = 30 * 60 * 1000;
const cache = new Map(); // `${acc}|${id}` -> { at, data }
const buckets = new Map(); // `${acc}|${user}` -> { at, id }

async function loadPage(ses, path) {
  const ac = new AbortController();
  const tm = setTimeout(() => ac.abort(), 20000);
  try {
    const r = await ses.fetch('https://www.facebook.com' + path, {
      headers: { Accept: 'text/html,application/xhtml+xml', 'Sec-Fetch-Mode': 'navigate', 'Sec-Fetch-Dest': 'document' },
      signal: ac.signal,
    });
    return { status: r.status, url: r.url || '', html: await r.text() };
  } finally {
    clearTimeout(tm);
  }
}

const isLoginUrl = (u) => /facebook\.com\/(login|checkpoint)|\/login\.php/.test(u || '');
const profilePath = (user) => (/^\d+$/.test(user) ? `/profile.php?id=${user}` : `/${encodeURIComponent(user)}`);

// Mã khay story trong trang cá nhân: ưu tiên đối tượng đúng là chủ trang (url / id khớp)
function bucketOfProfile(html, user) {
  const objs = parseBody(html);
  const want = String(user).toLowerCase();
  let best = null;
  const count = new Map();
  walk(objs, (o) => {
    const nodes = o.story_bucket && Array.isArray(o.story_bucket.nodes) ? o.story_bucket.nodes : null;
    if (!nodes || !nodes.length || !nodes[0] || !nodes[0].id) return;
    const id = String(nodes[0].id);
    count.set(id, (count.get(id) || 0) + 1);
    if (best) return;
    const url = String(o.url || o.profile_url || '').toLowerCase();
    const slug = (/facebook\.com\/([^/?#]+)/.exec(url) || [])[1] || '';
    if ((o.id && String(o.id) === want) || (slug && slug === want) || (/[?&]id=(\d+)/.exec(url) || [])[1] === want) best = id;
  }, 400000);
  if (best) return best;
  // Không khớp được chủ trang: khay xuất hiện nhiều nhất (thường là của chủ trang)
  let top = null;
  for (const [id, n] of count) if (!top || n > count.get(top)) top = id;
  return top;
}

// Độ dài video từ DASH manifest (PT12.3S)
function manifestDur(o) {
  let d = 0;
  walk(o, (x) => {
    if (d || typeof x.manifest_xml !== 'string') return;
    const m = /mediaPresentationDuration="PT(?:(\d+)H)?(?:(\d+)M)?(?:([\d.]+)S)?"/.exec(x.manifest_xml);
    if (m) d = (+m[1] || 0) * 3600 + (+m[2] || 0) * 60 + (+m[3] || 0);
  }, 20000);
  return d;
}

// DASH manifest: hình chất lượng cao nhất + tiếng (Facebook tách riêng; bản tải sẵn có tiếng chỉ tới 720p)
const unesc = (u) => u.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#039;/g, "'");
function dashOf(o) {
  let xml = '';
  walk(o, (x) => {
    if (!xml && typeof x.manifest_xml === 'string') xml = x.manifest_xml;
  }, 20000);
  if (!xml) return null;
  let v = null;
  let a = null;
  for (const m of xml.matchAll(/<Representation\b([^>]*)>([\s\S]*?)<\/Representation>/g)) {
    const attr = m[1];
    const url = (/<BaseURL>([^<]+)<\/BaseURL>/.exec(m[2]) || [])[1];
    if (!url) continue;
    const mime = (/mimeType="([^"]+)"/.exec(attr) || [])[1] || '';
    const bw = +((/bandwidth="(\d+)"/.exec(attr) || [])[1] || 0);
    if (mime.startsWith('video/')) {
      const h = +((/\sheight="(\d+)"/.exec(attr) || [])[1] || 0);
      const w = +((/\swidth="(\d+)"/.exec(attr) || [])[1] || 0);
      if (!v || h > v.h || (h === v.h && bw > v.bw)) v = { url: unesc(url), w, h, bw };
    } else if (mime.startsWith('audio/') && (!a || bw > a.bw)) a = { url: unesc(url), bw };
  }
  return v ? { v, a } : null;
}

function storyPosts(html, bucketId) {
  const objs = parseBody(html);
  let bucket = null;
  walk(objs, (o) => {
    if (bucket || !o.unified_stories_with_notes || String(o.id) !== bucketId) return;
    const ed = o.unified_stories_with_notes.edges;
    if (Array.isArray(ed) && ed.some((e) => e && e.node && e.node.attachments)) bucket = o;
  }, 600000);
  if (!bucket) return { owner: null, posts: [] };
  return bucketPosts(bucket, bucketId);
}

// Một khay story (bucket) → các post story. Dùng cho cửa sổ Story và cho tab Facebook đang xem story.
function bucketPosts(bucket, bucketId) {
  const owner = bucket.story_bucket_owner || bucket.owner || null;
  const user = fbUserOf(owner);
  const posts = [];
  for (const e of bucket.unified_stories_with_notes.edges || []) {
    const n = e && e.node;
    if (!n || !Array.isArray(n.attachments)) continue;
    const media = fbMediaOf(n.attachments);
    if (!media.length) continue;
    const m = media[0];
    if (m.type === 'video' && !m.dur) {
      const d = manifestDur(n.attachments);
      if (d > 0) m.dur = d;
    }
    // Bản tải sẵn có tiếng chỉ tới 720p; DASH có hình nét hơn: khi tải sẽ lấy hình + tiếng DASH rồi ghép (main/mp4mux.js)
    if (m.type === 'video') {
      const dash = dashOf(n.attachments);
      if (dash && dash.a && Math.min(dash.v.w, dash.v.h) > 720) {
        m.dashV = dash.v.url;
        m.dashA = dash.a.url;
        m.w = dash.v.w;
        m.h = dash.v.h;
      }
    }
    const info = n.story_card_info || {};
    const date = n.creation_time ? n.creation_time * 1000 : Date.now();
    const exp = +info.reply_thread_expiration_time || 0;
    const id = String(n.post_id || info.story_card_id || m.id);
    posts.push({
      platform: 'fb',
      postId: id,
      user,
      ...(owner && owner.name ? { userName: owner.name } : {}),
      date,
      expires: exp > 1e9 ? exp * 1000 : date + 24 * 3600 * 1000,
      postUrl: String(n.url || `https://www.facebook.com/stories/${bucketId}/`).replace(/[?&]view_single=[^&]*/, '').replace(/\?$/, ''),
      text: (n.message && typeof n.message.text === 'string' && n.message.text.slice(0, 500)) || '',
      story: true,
      media: [m],
    });
  }
  return { owner, posts };
}

/**
 * id = tên trang / mã người dùng Facebook. Trả về { ok, error?, user, userName, posts }
 */
async function fetchStories(ses, acc, id) {
  const ck = `${acc}|${id.toLowerCase()}`;
  const hit = cache.get(ck);
  if (hit && Date.now() - hit.at < CACHE_MS) return hit.data;

  const cookies = await ses.cookies.get({ url: 'https://www.facebook.com/' }).catch(() => []);
  if (!cookies.some((c) => c.name === 'c_user' && c.value)) return { ok: false, error: 'login' };

  let bid = null;
  const b = buckets.get(ck);
  if (b && Date.now() - b.at < BUCKET_MS) bid = b.id;
  else {
    const pg = await loadPage(ses, profilePath(id));
    if (isLoginUrl(pg.url)) return { ok: false, error: 'login' };
    if (pg.status === 429) return { ok: false, error: 'limit' };
    if (pg.status === 404) return { ok: false, error: 'nouser' };
    if (pg.status >= 400) return { ok: false, error: 'http' };
    bid = bucketOfProfile(pg.html, id);
    buckets.set(ck, { at: Date.now(), id: bid });
  }
  let data = { ok: true, user: id, posts: [] };
  if (bid) {
    const pg = await loadPage(ses, `/stories/${bid}/`);
    if (isLoginUrl(pg.url)) return { ok: false, error: 'login' };
    if (pg.status === 429) return { ok: false, error: 'limit' };
    if (pg.status >= 400) return { ok: false, error: 'http' };
    const r = storyPosts(pg.html, bid);
    // Tên trong link của chủ trang khi có, để story nằm chung nhóm với bài của người đó
    const user = r.posts.length ? r.posts[0].user : id;
    r.posts.forEach((p) => (p.user = /^\d+$/.test(p.user) && !/^\d+$/.test(id) ? id : p.user));
    data = { ok: true, user: /^\d+$/.test(user) && !/^\d+$/.test(id) ? id : user, userName: r.owner && r.owner.name, posts: r.posts };
  }
  cache.set(ck, { at: Date.now(), data });
  return data;
}

module.exports = { fetchStories, storyPosts, bucketPosts, bucketOfProfile, dashOf };

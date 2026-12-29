export const config = { runtime: 'edge' };

const NOX_ORIGIN = 'https://silent-lynx-9669.a.tuna.free';
const RELAY_ORIGIN = 'https://nox-tg-relay.vercel.app';
const ALLOWED_FILE_PREFIXES = [
  NOX_ORIGIN + '/api/tg_file/',
  'https://jointly-endorsing-grison.cloudpub.ru/api/tg_file/',
];
const NOX_HEADERS = {
  'User-Agent': 'NoxRelay/1.4',
  'tuna-skip-browser-warning': '1',
};
const SC_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const CORS_HDRS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, HEAD, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Range',
  'Access-Control-Expose-Headers': 'Content-Length, Content-Range, Accept-Ranges',
};

let _scClientId = '';
let _scClientIdTs = 0;

async function getScClientId(force = false) {
  const now = Date.now();
  if (!force && _scClientId && now - _scClientIdTs < 6 * 3600 * 1000) {
    return _scClientId;
  }
  const hr = await fetch('https://soundcloud.com', { headers: { 'User-Agent': SC_UA } });
  if (!hr.ok) return '';
  const html = await hr.text();
  const scripts = html.match(/https:\/\/a-v2\.sndcdn\.com\/assets\/[^"']+\.js/g) || [];
  for (let i = scripts.length - 1; i >= Math.max(0, scripts.length - 12); i--) {
    try {
      const jr = await fetch(scripts[i], { headers: { 'User-Agent': SC_UA } });
      if (!jr.ok) continue;
      const js = await jr.text();
      const m = js.match(/client_id\s*[:=]\s*["']([a-zA-Z0-9_-]{20,})["']/);
      if (m && m[1]) {
        _scClientId = m[1];
        _scClientIdTs = Date.now();
        return _scClientId;
      }
    } catch (_) {}
  }
  return '';
}

function isAllowedScMediaHost(rawUrl) {
  try {
    const u = new URL(String(rawUrl || ''));
    if (u.protocol !== 'https:') return false;
    const h = u.hostname.toLowerCase();
    return h === 'sndcdn.com' || h.endsWith('.sndcdn.com') || h === 'soundcloud.cloud' || h.endsWith('.soundcloud.cloud');
  } catch (_) {
    return false;
  }
}

async function resolveScStreamUrl(raw, cid) {
  let transUrl = raw.startsWith('https://api-v2.soundcloud.com/') ? raw : '';
  if (!transUrl) {
    const resR = await fetch(
      'https://api-v2.soundcloud.com/resolve?' + new URLSearchParams({ url: raw, client_id: cid }),
      { headers: { 'User-Agent': SC_UA } }
    );
    if (!resR.ok) return { status: resR.status, url: '', isHls: false };
    const trk = await resR.json();
    const trans = (trk && trk.media && trk.media.transcodings) || [];
    // Предпочитаем HLS (audio/mpeg или aac/mp4) для мгновенного старта в iOS AVPlayer/ExoPlayer, или progressive
    const valid = trans.filter((t) => t && t.url && !t.snipped && !String(t.url).includes('/preview/') && t.format);
    let chosen =
      valid.find((t) => t.format.protocol === 'hls' && /mpeg|mp4|aac/i.test(String(t.format.mime_type || ''))) ||
      valid.find((t) => t.format.protocol === 'progressive') ||
      valid.find((t) => t.format.protocol === 'hls');
    transUrl = chosen ? String(chosen.url) : '';
  }
  if (!transUrl) return { status: 404, url: '', isHls: false };
  const sep = transUrl.includes('?') ? '&' : '?';
  const mr = await fetch(`${transUrl}${sep}client_id=${encodeURIComponent(cid)}`, { headers: { 'User-Agent': SC_UA } });
  if (!mr.ok) return { status: mr.status, url: '', isHls: false };
  const md = await mr.json();
  const finalUrl = String((md && md.url) || '');
  const isHls = finalUrl.includes('.m3u8') || transUrl.includes('/hls');
  return { status: 200, url: finalUrl, isHls };
}

function isAllowedFileUrl(u) {
  const s = String(u || '');
  return ALLOWED_FILE_PREFIXES.some((p) => s.startsWith(p));
}

async function execAction(botToken, act) {
  const method = String(act.method || '').replace(/[^a-zA-Z0-9_]/g, '');
  if (!method) return;
  const tgUrl = 'https://api.telegram.org/bot' + botToken + '/' + method;
  if (act.file_url && (method === 'sendAudio' || method === 'sendDocument')) {
    if (!isAllowedFileUrl(act.file_url)) return;
    const fResp = await fetch(act.file_url, { headers: NOX_HEADERS });
    if (!fResp.ok) return;
    const blob = await fResp.blob();
    const form = new FormData();
    const fields = act.fields || {};
    for (const [k, v] of Object.entries(fields)) {
      if (v !== undefined && v !== null && v !== '') {
        form.append(k, typeof v === 'string' ? v : JSON.stringify(v));
      }
    }
    const fieldName = method === 'sendDocument' ? 'document' : 'audio';
    form.append(fieldName, blob, act.filename || 'track.mp3');
    await fetch(tgUrl, { method: 'POST', body: form });
    return;
  }
  await fetch(tgUrl, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(act.payload || {}),
  });
}

export default async function handler(req) {
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: CORS_HDRS });
  }
  const url = new URL(req.url);
  const path = url.searchParams.get('p') ? '/' + url.searchParams.get('p') : url.pathname;

  if (path === '/health' || path === '/') {
    return new Response('ok', { status: 200, headers: CORS_HDRS });
  }

  // SoundCloud Search Edge Proxy
  if (path === '/sc-search') {
    const q = (url.searchParams.get('q') || '').trim();
    const limit = Math.min(40, Math.max(5, Number(url.searchParams.get('limit') || 25)));
    if (!q) {
      return new Response(JSON.stringify({ ok: false, collection: [] }), {
        status: 400,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
    try {
      let cid = await getScClientId(false);
      if (!cid) {
        return new Response(JSON.stringify({ ok: false, error: 'no_client_id', collection: [] }), {
          status: 502,
          headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
        });
      }
      const doSearch = (id) =>
        fetch(
          'https://api-v2.soundcloud.com/search/tracks?' +
            new URLSearchParams({ q, client_id: id, limit: String(limit) }),
          { headers: { 'User-Agent': SC_UA } }
        );
      let r = await doSearch(cid);
      if (r.status === 401 || r.status === 403) {
        cid = await getScClientId(true);
        if (cid) r = await doSearch(cid);
      }
      if (!r.ok) {
        return new Response(JSON.stringify({ ok: false, status: r.status, collection: [] }), {
          status: 502,
          headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
        });
      }
      const data = await r.json();
      return new Response(JSON.stringify({ ok: true, collection: data.collection || [] }), {
        status: 200,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'public, max-age=180' },
      });
    } catch (e) {
      return new Response(JSON.stringify({ ok: false, err: String(e), collection: [] }), {
        status: 502,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
  }

  // SoundCloud Resolve Edge Proxy
  if (path === '/sc-resolve') {
    const raw = (url.searchParams.get('url') || '').trim();
    if (!raw || (!raw.startsWith('https://soundcloud.com/') && !raw.startsWith('https://api-v2.soundcloud.com/'))) {
      return new Response(JSON.stringify({ ok: false, error: 'invalid_url' }), {
        status: 400,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
    try {
      let cid = await getScClientId(false);
      if (!cid) {
        return new Response(JSON.stringify({ ok: false, error: 'no_client_id' }), {
          status: 502,
          headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
        });
      }
      let res = await resolveScStreamUrl(raw, cid);
      if (res.status === 401 || res.status === 403) {
        cid = await getScClientId(true);
        if (cid) res = await resolveScStreamUrl(raw, cid);
      }
      return new Response(JSON.stringify({ ok: Boolean(res.url), url: res.url || '', isHls: res.isHls }), {
        status: res.url ? 200 : 502,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    } catch (e) {
      return new Response(JSON.stringify({ ok: false, err: String(e) }), {
        status: 502,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
  }

  // SoundCloud HLS Playlist / Stream Edge Proxy (~500мс в РФ без VPN и без Termux!)
  if (path === '/sc-m3u8') {
    const raw = (url.searchParams.get('url') || '').trim();
    if (!raw || (!raw.startsWith('https://soundcloud.com/') && !raw.startsWith('https://api-v2.soundcloud.com/'))) {
      return new Response('Bad Request', { status: 400, headers: CORS_HDRS });
    }
    try {
      let cid = await getScClientId(false);
      if (!cid) return new Response('No client_id', { status: 502, headers: CORS_HDRS });
      let res = await resolveScStreamUrl(raw, cid);
      if (res.status === 401 || res.status === 403) {
        cid = await getScClientId(true);
        if (cid) res = await resolveScStreamUrl(raw, cid);
      }
      if (!res.url || !isAllowedScMediaHost(res.url)) {
        return new Response('Stream unavailable', { status: 502, headers: CORS_HDRS });
      }
      const upHdrs = { 'User-Agent': SC_UA };
      const rng = req.headers.get('range');
      if (rng && !res.isHls) upHdrs['Range'] = rng;
      const up = await fetch(res.url, { headers: upHdrs });
      if (!up.ok && up.status !== 206) {
        return new Response('Upstream error', { status: 502, headers: CORS_HDRS });
      }
      const ct = (up.headers.get('content-type') || '').toLowerCase();
      if (res.isHls || ct.includes('mpegurl') || res.url.includes('.m3u8')) {
        const m3u8Text = await up.text();
        const baseForRel = new URL(res.url);
        const rewritten = m3u8Text
          .split('\n')
          .map((ln) => {
            const s = ln.trim();
            if (!s) return ln;
            if (s.startsWith('#')) {
              return ln.replace(/URI="([^"]+)"/g, (_, uRel) => {
                const abs = new URL(uRel, baseForRel).toString();
                return `URI="${RELAY_ORIGIN}/api/relay?p=sc-seg&u=${encodeURIComponent(abs)}"`;
              });
            }
            const abs = new URL(s, baseForRel).toString();
            return `${RELAY_ORIGIN}/api/relay?p=sc-seg&u=${encodeURIComponent(abs)}`;
          })
          .join('\n');
        return new Response(req.method === 'HEAD' ? null : rewritten, {
          status: 200,
          headers: {
            ...CORS_HDRS,
            'Content-Type': 'application/vnd.apple.mpegurl',
            'Cache-Control': 'no-cache',
          },
        });
      }
      const outHdrs = new Headers(CORS_HDRS);
      outHdrs.set('Content-Type', ct || 'audio/mpeg');
      for (const hk of ['content-length', 'content-range', 'accept-ranges']) {
        const hv = up.headers.get(hk);
        if (hv) outHdrs.set(hk, hv);
      }
      return new Response(req.method === 'HEAD' ? null : up.body, { status: up.status, headers: outHdrs });
    } catch (e) {
      return new Response('Edge error: ' + String(e), { status: 502, headers: CORS_HDRS });
    }
  }

  // SoundCloud Audio Segment Edge Proxy (SSRF-безопасный: только sndcdn.com / soundcloud.cloud!)
  if (path === '/sc-seg') {
    const segUrl = (url.searchParams.get('u') || '').trim();
    if (!isAllowedScMediaHost(segUrl)) {
      return new Response('Forbidden', { status: 403, headers: CORS_HDRS });
    }
    try {
      const upHdrs = { 'User-Agent': SC_UA };
      const rng = req.headers.get('range');
      if (rng) upHdrs['Range'] = rng;
      const up = await fetch(segUrl, { headers: upHdrs });
      const outHdrs = new Headers(CORS_HDRS);
      outHdrs.set('Content-Type', up.headers.get('content-type') || 'audio/mpeg');
      outHdrs.set('Cache-Control', 'public, max-age=3600');
      for (const hk of ['content-length', 'content-range', 'accept-ranges']) {
        const hv = up.headers.get(hk);
        if (hv) outHdrs.set(hk, hv);
      }
      return new Response(req.method === 'HEAD' ? null : up.body, { status: up.status, headers: outHdrs });
    } catch (_) {
      return new Response('Segment error', { status: 502, headers: CORS_HDRS });
    }
  }

  if (path === '/ping-nox') {
    try {
      const r = await fetch(NOX_ORIGIN + '/api/health', { headers: NOX_HEADERS });
      const txt = await r.text();
      const hasEnvTok = Boolean(typeof process !== 'undefined' && process.env && process.env.TG_BOT_TOKEN);
      return new Response(JSON.stringify({ ok: r.ok, status: r.status, has_env_token: hasEnvTok, body: txt.slice(0, 120) }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    } catch (e) {
      return new Response(JSON.stringify({ ok: false, err: String(e) }), { status: 502 });
    }
  }

  if (path === '/webhook' && req.method === 'POST') {
    const secret = req.headers.get('x-telegram-bot-api-secret-token') || '';
    if (!secret) return new Response('Forbidden', { status: 403 });
    const rawBody = await req.text();
    try {
      const noxResp = await fetch(NOX_ORIGIN + '/api/tg_webhook', {
        method: 'POST',
        headers: {
          ...NOX_HEADERS,
          'Content-Type': 'application/json',
          'X-Telegram-Bot-Api-Secret-Token': secret,
        },
        body: rawBody,
      });
      if (!noxResp.ok) {
        return new Response('ok', { status: 200 });
      }
      const data = await noxResp.json();
      const envTok = (typeof process !== 'undefined' && process.env && process.env.TG_BOT_TOKEN) ? String(process.env.TG_BOT_TOKEN) : '';
      const botToken = envTok || String(data.token || '');
      const actions = Array.isArray(data.actions) ? data.actions : [];
      if (botToken.startsWith('9175328050:') && actions.length) {
        for (const act of actions) {
          try { await execAction(botToken, act); } catch (_) {}
        }
      }
    } catch (_) {}
    return new Response('ok', { status: 200 });
  }

  if (!path.startsWith('/bot9175328050:')) {
    return new Response('Forbidden', { status: 403 });
  }
  url.searchParams.delete('p');
  const qs = url.searchParams.toString();
  const target = 'https://api.telegram.org' + path + (qs ? '?' + qs : '');
  const headers = new Headers(req.headers);
  headers.delete('host');
  headers.delete('x-forwarded-host');
  headers.delete('x-forwarded-for');
  headers.delete('x-vercel-id');
  const resp = await fetch(target, {
    method: req.method,
    headers,
    body: req.method === 'GET' || req.method === 'HEAD' ? undefined : req.body,
  });
  return new Response(resp.body, { status: resp.status, headers: resp.headers });
}

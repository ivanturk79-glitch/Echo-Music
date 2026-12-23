export const config = { runtime: 'edge' };

const NOX_ORIGINS = [
  'https://jointly-endorsing-grison.cloudpub.ru',
  'https://silent-lynx-9669.a.tuna.free',
];
const NOX_ORIGIN = NOX_ORIGINS[0];
const ALLOWED_FILE_PREFIXES = [
  'https://silent-lynx-9669.a.tuna.free/api/tg_file/',
  'https://jointly-endorsing-grison.cloudpub.ru/api/tg_file/',
];
const ALLOWED_CORS_ORIGINS = new Set([
  'https://ivanturk79-glitch.github.io',
  'http://127.0.0.1:8765',
  'http://localhost:8765',
]);
const NOX_HEADERS = {
  'User-Agent': 'NoxRelay/1.3',
  'tuna-skip-browser-warning': '1',
};

function isAllowedFileUrl(u) {
  const s = String(u || '');
  return ALLOWED_FILE_PREFIXES.some((p) => s.startsWith(p));
}

function corsHeaders(req) {
  const origin = (req.headers.get('origin') || '').replace(/\/$/, '');
  const h = { 'Content-Type': 'application/json' };
  if (ALLOWED_CORS_ORIGINS.has(origin)) {
    h['Access-Control-Allow-Origin'] = origin;
    h['Access-Control-Allow-Methods'] = 'POST, OPTIONS';
    h['Access-Control-Allow-Headers'] = 'Content-Type';
    h['Vary'] = 'Origin';
  }
  return h;
}

async function fetchNoxWithFallback(path, init) {
  let lastResp = null;
  for (const base of NOX_ORIGINS) {
    try {
      const r = await fetch(base + path, init);
      if (r.ok || r.status === 404 || r.status === 403 || r.status === 400) return r;
      lastResp = r;
    } catch (_) {}
  }
  if (lastResp) return lastResp;
  throw new Error('nox_unreachable');
}

async function sendAudioToTelegram(botToken, fileUrl, filename, fields) {
  if (!isAllowedFileUrl(fileUrl)) return { ok: false, error: 'forbidden_file_url' };
  const fResp = await fetch(fileUrl, { headers: NOX_HEADERS });
  if (!fResp.ok) return { ok: false, error: 'file_fetch_failed' };
  const blob = await fResp.blob();
  const form = new FormData();
  for (const [k, v] of Object.entries(fields || {})) {
    if (v !== undefined && v !== null && v !== '') {
      form.append(k, typeof v === 'string' ? v : JSON.stringify(v));
    }
  }
  form.append('audio', blob, filename || 'track.mp3');
  const tgResp = await fetch('https://api.telegram.org/bot' + botToken + '/sendAudio', { method: 'POST', body: form });
  try {
    const j = await tgResp.json();
    if (j && j.ok) return { ok: true };
    const desc = String((j && j.description) || '').toLowerCase();
    if (desc.includes('initiate') || desc.includes('blocked') || desc.includes('chat not found')) {
      return { ok: false, error: 'start_bot_first' };
    }
    return { ok: false, error: 'tg_send_failed' };
  } catch (_) {
    return { ok: false, error: 'tg_bad_json' };
  }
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
  const url = new URL(req.url);
  const path = url.searchParams.get('p') ? '/' + url.searchParams.get('p') : url.pathname;

  if (path === '/health' || path === '/') {
    return new Response('ok', { status: 200 });
  }

  if (path === '/send-audio' && req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders(req) });
  }

  // 1-tap доставка трека прямо в ЛС из Telegram Mini App (chat_id залочен на сервере по HMAC initData!)
  if (path === '/send-audio' && req.method === 'POST') {
    const hdrs = corsHeaders(req);
    const botToken = (typeof process !== 'undefined' && process.env && process.env.TG_BOT_TOKEN) ? String(process.env.TG_BOT_TOKEN) : '';
    if (!botToken.startsWith('9175328050:')) {
      return new Response(JSON.stringify({ ok: false, error: 'no_bot_token' }), { status: 503, headers: hdrs });
    }
    let body = {};
    try { body = await req.json(); } catch (_) {}
    const fid = String(body.fid || '').replace(/[^0-9a-f]/g, '');
    if (fid.length < 20 || fid.length > 32) {
      return new Response(JSON.stringify({ ok: false, error: 'invalid_fid' }), { status: 400, headers: hdrs });
    }
    try {
      const mResp = await fetchNoxWithFallback('/api/tg_file_meta/' + fid, { headers: NOX_HEADERS });
      if (!mResp.ok) {
        return new Response(JSON.stringify({ ok: false, error: 'meta_not_found' }), { status: 404, headers: hdrs });
      }
      const meta = await mResp.json();
      if (!meta || !meta.ok || !meta.file_url) {
        return new Response(JSON.stringify({ ok: false, error: 'meta_invalid' }), { status: 404, headers: hdrs });
      }
      const res = await sendAudioToTelegram(botToken, meta.file_url, meta.filename, meta.fields);
      return new Response(JSON.stringify(res), { status: res.ok ? 200 : 502, headers: hdrs });
    } catch (_) {
      return new Response(JSON.stringify({ ok: false, error: 'relay_failed' }), { status: 502, headers: hdrs });
    }
  }

  if (path === '/ping-nox') {
    try {
      const r = await fetchNoxWithFallback('/api/health', { headers: NOX_HEADERS });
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

  // Telegram Reverse-Webhook: Telegram -> Vercel -> Android Nox Server -> Vercel -> Telegram!
  if (path === '/webhook' && req.method === 'POST') {
    const secret = req.headers.get('x-telegram-bot-api-secret-token') || '';
    if (!secret) return new Response('Forbidden', { status: 403 });
    const rawBody = await req.text();
    try {
      const noxResp = await fetchNoxWithFallback('/api/tg_webhook', {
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

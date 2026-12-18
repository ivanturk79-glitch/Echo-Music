export const config = { runtime: 'edge' };

const NOX_ORIGIN = 'https://silent-lynx-9669.a.tuna.free';

async function execAction(botToken, act) {
  const method = String(act.method || '').replace(/[^a-zA-Z0-9_]/g, '');
  if (!method) return;
  const tgUrl = 'https://api.telegram.org/bot' + botToken + '/' + method;
  if (act.file_url && (method === 'sendAudio' || method === 'sendDocument')) {
    const fResp = await fetch(act.file_url);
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

  if (path === '/ping-nox') {
    try {
      const r = await fetch(NOX_ORIGIN + '/api/health');
      const txt = await r.text();
      return new Response(JSON.stringify({ ok: r.ok, status: r.status, body: txt.slice(0, 120) }), {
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
      const noxResp = await fetch(NOX_ORIGIN + '/api/tg_webhook', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Telegram-Bot-Api-Secret-Token': secret,
        },
        body: rawBody,
      });
      if (!noxResp.ok) {
        return new Response('ok', { status: 200 });
      }
      const data = await noxResp.json();
      const botToken = String(data.token || '');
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

export const config = { runtime: 'edge' };

export default async function handler(req) {
  const url = new URL(req.url);
  const path = url.searchParams.get('p') ? '/' + url.searchParams.get('p') : url.pathname;
  if (path === '/health' || path === '/') {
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

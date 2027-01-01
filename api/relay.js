export const config = { runtime: 'edge' };

const NOX_ORIGIN = 'https://silent-lynx-9669.a.tuna.free';
const RELAY_ORIGIN = 'https://nox-tg-relay.vercel.app';
const ALLOWED_FILE_PREFIXES = [
  NOX_ORIGIN + '/api/tg_file/',
  'https://jointly-endorsing-grison.cloudpub.ru/api/tg_file/',
];
const NOX_HEADERS = {
  'User-Agent': 'NoxRelay/1.6.2',
  'tuna-skip-browser-warning': '1',
};
const SC_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const SC_FALLBACK_CID = 'EIaYzZALUWVfppZ7Y5MXb70vtNM4b2D3';
const CORS_HDRS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, HEAD, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Range',
  'Access-Control-Expose-Headers': 'Content-Length, Content-Range, Accept-Ranges',
};

let _scClientId = '';
let _scClientIdTs = 0;
const _m3u8Cache = new Map();
const _M3U8_TTL_MS = 120 * 1000;

async function getScClientId(force = false) {
  const now = Date.now();
  if (!force && _scClientId && now - _scClientIdTs < 6 * 3600 * 1000) {
    return _scClientId;
  }
  // Мгновенный старт на холодном Edge без 3-секундного скачивания 12 JS-бандлов:
  if (!force && !_scClientId) {
    _scClientId = SC_FALLBACK_CID;
    _scClientIdTs = now;
    return _scClientId;
  }
  const hr = await fetch('https://soundcloud.com', { headers: { 'User-Agent': SC_UA } });
  if (!hr.ok) return _scClientId || SC_FALLBACK_CID;
  const html = await hr.text();
  const scripts = (html.match(/https:\/\/a-v2\.sndcdn\.com\/assets\/[^"']+\.js/g) || []).slice(-12).reverse();
  // Параллельный поиск по 4 бандла за раз (вместо последовательного цикла for)
  for (let i = 0; i < scripts.length; i += 4) {
    const batch = scripts.slice(i, i + 4);
    try {
      const found = await Promise.any(
        batch.map(async (sUrl) => {
          const jr = await fetch(sUrl, { headers: { 'User-Agent': SC_UA } });
          if (!jr.ok) throw new Error('not ok');
          const js = await jr.text();
          const m = js.match(/client_id\s*[:=]\s*["']([a-zA-Z0-9_-]{20,})["']/);
          if (m && m[1]) return m[1];
          throw new Error('no cid');
        })
      );
      if (found) {
        _scClientId = found;
        _scClientIdTs = Date.now();
        return _scClientId;
      }
    } catch (_) {}
  }
  return _scClientId || SC_FALLBACK_CID;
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

function pickBestScTranscoding(trans) {
  if (!Array.isArray(trans)) return null;
  // Строго исключаем snipped, /preview/, DRM (cbc/ctr-encrypted-hls), ogg/opus и сломанный 502 audio/mpegurl (abr_sq)!
  const valid = trans.filter((t) => {
    if (!t || !t.url || t.snipped) return false;
    const u = String(t.url);
    if (u.includes('/preview/')) return false;
    const proto = String((t.format && t.format.protocol) || '').toLowerCase();
    if (proto !== 'hls' && proto !== 'progressive') return false;
    const mime = String((t.format && t.format.mime_type) || '').toLowerCase();
    if (/ogg|opus|mpegurl/.test(mime)) return false;
    return true;
  });
  return (
    valid.find((t) => t.format.protocol === 'hls' && /^audio\/mpeg\b/i.test(String(t.format.mime_type || ''))) ||
    valid.find((t) => t.format.protocol === 'hls' && /mp4|aac/i.test(String(t.format.mime_type || '')) && String(t.preset || '') === 'aac_160k') ||
    valid.find((t) => t.format.protocol === 'hls' && /mp4|aac/i.test(String(t.format.mime_type || ''))) ||
    valid.find((t) => t.format.protocol === 'progressive') ||
    valid[0] ||
    null
  );
}

async function resolveScStreamUrl(raw, cid, fallbackPageUrl = '') {
  let transUrl = raw.startsWith('https://api-v2.soundcloud.com/') ? raw : '';
  const resolveFromPage = async (pageUrl) => {
    const resR = await fetch(
      'https://api-v2.soundcloud.com/resolve?' + new URLSearchParams({ url: pageUrl, client_id: cid }),
      { headers: { 'User-Agent': SC_UA } }
    );
    if (!resR.ok) return { status: resR.status, transUrl: '' };
    const trk = await resR.json();
    const chosen = pickBestScTranscoding((trk && trk.media && trk.media.transcodings) || []);
    return { status: chosen ? 200 : 404, transUrl: chosen ? String(chosen.url) : '' };
  };

  if (!transUrl && raw.startsWith('https://soundcloud.com/')) {
    const r = await resolveFromPage(raw);
    if (r.status !== 200 || !r.transUrl) return { status: r.status, url: '', isHls: false };
    transUrl = r.transUrl;
  }
  if (!transUrl) return { status: 404, url: '', isHls: false };

  const fetchMedia = async (tu) => {
    const sep = tu.includes('?') ? '&' : '?';
    return fetch(`${tu}${sep}client_id=${encodeURIComponent(cid)}`, { headers: { 'User-Agent': SC_UA } });
  };

  let mr = await fetchMedia(transUrl);
  // Если прямой transUrl устарел (404/410) — мгновенно переполучаем через fallbackPageUrl
  if ((mr.status === 404 || mr.status === 410) && fallbackPageUrl && fallbackPageUrl.startsWith('https://soundcloud.com/')) {
    const r = await resolveFromPage(fallbackPageUrl);
    if (r.status === 200 && r.transUrl) {
      transUrl = r.transUrl;
      mr = await fetchMedia(transUrl);
    }
  }
  if (!mr.ok) return { status: mr.status, url: '', isHls: false };
  const md = await mr.json();
  const finalUrl = String((md && md.url) || '');
  const isHls = finalUrl.includes('.m3u8') || transUrl.includes('/hls');
  return { status: 200, url: finalUrl, isHls };
}

async function buildScM3u8Response(raw, fallbackPageUrl, directMode, method, rangeHdr) {
  const cacheKey = `${raw}|${fallbackPageUrl}|${directMode ? '1' : '0'}`;
  const now = Date.now();
  const hit = _m3u8Cache.get(cacheKey);
  if (hit && now - hit.ts < _M3U8_TTL_MS) {
    const bodyBytes = new TextEncoder().encode(hit.body);
    return {
      ok: true,
      isHls: true,
      body: method === 'HEAD' ? null : bodyBytes,
      firstSegs: hit.firstSegs,
      headers: {
        ...CORS_HDRS,
        'Content-Type': 'application/vnd.apple.mpegurl',
        'Content-Length': String(bodyBytes.byteLength),
        'Cache-Control': 'public, max-age=90, s-maxage=90',
        'X-Nox-Cache': 'HIT',
      },
    };
  }

  let cid = await getScClientId(false);
  if (!cid) return { ok: false, status: 502, msg: 'No client_id' };
  let res = await resolveScStreamUrl(raw, cid, fallbackPageUrl);
  if (res.status === 401 || res.status === 403) {
    cid = await getScClientId(true);
    if (cid) res = await resolveScStreamUrl(raw, cid, fallbackPageUrl);
  }
  if (!res.url || !isAllowedScMediaHost(res.url)) {
    return { ok: false, status: 502, msg: 'Stream unavailable' };
  }

  const upHdrs = { 'User-Agent': SC_UA, 'Accept-Encoding': 'identity' };
  if (rangeHdr && !res.isHls) upHdrs['Range'] = rangeHdr;
  const up = await fetch(res.url, { headers: upHdrs });
  if (!up.ok && up.status !== 206) {
    return { ok: false, status: 502, msg: 'Upstream error' };
  }

  const ct = (up.headers.get('content-type') || '').toLowerCase();
  if (res.isHls || ct.includes('mpegurl') || res.url.includes('.m3u8')) {
    const m3u8Text = await up.text();
    const baseForRel = new URL(res.url);
    const firstSegs = [];
    const segExtHint = (absUrl, isMap) => {
      if (isMap || /\.mp4(?:[?#]|$)/i.test(absUrl)) return '&ext=.mp4';
      if (/\.m4s(?:[?#]|$)/i.test(absUrl)) return '&ext=.m4s';
      if (/\.ts(?:[?#]|$)/i.test(absUrl)) return '&ext=.ts';
      if (/\.mp3(?:[?#]|$)/i.test(absUrl)) return '&ext=.mp3';
      return '&ext=.m4s';
    };
    const hasIndep = /^#EXT-X-INDEPENDENT-SEGMENTS\b/m.test(m3u8Text);
    const hasStart = /^#EXT-X-START:/m.test(m3u8Text);
    let insertedIndep = hasIndep;
    let insertedStart = hasStart;
    const outLines = [];
    for (const ln of m3u8Text.split('\n')) {
      const s = ln.trim();
      if (!s) {
        outLines.push(ln);
        continue;
      }
      if (s.startsWith('#')) {
        const mapped = ln.replace(/URI="([^"]+)"/g, (_, uRel) => {
          const abs = new URL(uRel, baseForRel).toString();
          const target = directMode
            ? abs
            : `${RELAY_ORIGIN}/api/relay?p=sc-seg&u=${encodeURIComponent(abs)}${segExtHint(abs, true)}`;
          if (firstSegs.length < 3) firstSegs.push(target);
          return `URI="${target}"`;
        });
        outLines.push(mapped);
        if (!insertedIndep && /^#EXT-X-VERSION:/i.test(s)) {
          outLines.push('#EXT-X-INDEPENDENT-SEGMENTS');
          insertedIndep = true;
        }
        if (!insertedStart && /^#EXT-X-PLAYLIST-TYPE:VOD/i.test(s)) {
          outLines.push('#EXT-X-START:TIME-OFFSET=0,PRECISE=YES');
          insertedStart = true;
        }
        continue;
      }
      const abs = new URL(s, baseForRel).toString();
      const target = directMode
        ? abs
        : `${RELAY_ORIGIN}/api/relay?p=sc-seg&u=${encodeURIComponent(abs)}${segExtHint(abs, false)}`;
      if (firstSegs.length < 3) firstSegs.push(target);
      outLines.push(target);
    }
    const rewritten = outLines.join('\n');

    if (_m3u8Cache.size > 100) {
      _m3u8Cache.delete(_m3u8Cache.keys().next().value);
    }
    _m3u8Cache.set(cacheKey, { body: rewritten, firstSegs, ts: now });
    const bodyBytes = new TextEncoder().encode(rewritten);

    return {
      ok: true,
      isHls: true,
      body: method === 'HEAD' ? null : bodyBytes,
      firstSegs,
      headers: {
        ...CORS_HDRS,
        'Content-Type': 'application/vnd.apple.mpegurl',
        'Content-Length': String(bodyBytes.byteLength),
        'Cache-Control': 'public, max-age=90, s-maxage=90',
        'X-Nox-Cache': 'MISS',
      },
    };
  }

  const outHdrs = new Headers(CORS_HDRS);
  outHdrs.set('Content-Type', ct || 'audio/mpeg');
  for (const hk of ['content-length', 'content-range', 'accept-ranges']) {
    const hv = up.headers.get(hk);
    if (hv) outHdrs.set(hk, hv);
  }
  return { ok: true, isHls: false, status: up.status, body: method === 'HEAD' ? null : up.body, headers: outHdrs };
}

// === Lyrics Engine on Vercel Edge (EU/US, 0 RU blocks, ~350-600ms without VPN!) ===
const _RU2LAT = {
  а:'a',б:'b',в:'v',г:'g',д:'d',е:'e',ё:'e',ж:'zh',з:'z',и:'i',й:'y',к:'k',л:'l',м:'m',
  н:'n',о:'o',п:'p',р:'r',с:'s',т:'t',у:'u',ф:'f',х:'h',ц:'ts',ч:'ch',ш:'sh',щ:'sch',
  ъ:'',ы:'y',ь:'',э:'e',ю:'yu',я:'ya',
};
const _REMIX_RE = /\b(remix|slowed|reverb|nightcore|sped\s*up|speed\s*up|8d|bass\s*boost|live|cover|karaoke|instrumental|acoustic|ремикс|кавер)\b/i;

function cleanMetaTitle(t) {
  return String(t || '')
    .replace(/^\s*\d+(?:\.\d+)?\s*[-–—.)]\s*/, '')
    .replace(/\s*[\(\[](?:(?:feat\.?|ft\.?|prod\.?|produced\s+by|official|audio|video|lyric\w*|hq|hd|4k|explicit|clean|full|single|ep|version|remaster\w*)[^\)\]]*)[\)\]]/gi, '')
    .replace(/\s*[-–—]\s*(?:single|ep|official\s+audio|official\s+video)\s*$/i, '')
    .replace(/\s*\+{2,}\s*/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function cleanMetaArtist(a) {
  return String(a || '')
    .replace(/\s*-\s*Topic$/i, '')
    .split(/[,&×]|(?:\bfeat\.?|\bft\.?|\bпри\s+уч\.?)/i)[0]
    .replace(/\s+/g, ' ')
    .trim();
}

function normMusic(s) {
  return String(s || '')
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/ё/g, 'е')
    .replace(/(?<=[a-zа-я0-9])!(?=[a-zа-я0-9])/gi, 'i')
    .replace(/\$/g, 's')
    .replace(/[а-я]/g, (c) => _RU2LAT[c] ?? c)
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

function matchArtistScore(candArtist, reqArtist) {
  const caRaw = String(candArtist || '').trim();
  if (!caRaw || /\bvarious\s+artists\b/i.test(caRaw)) return 0;
  const na = normMusic(reqArtist);
  if (!na) return 25;
  const naC = na.replace(/\s+/g, '');
  const parts = [normMusic(caRaw)];
  for (const m of caRaw.matchAll(/\(([^)]{2,40})\)/g)) {
    const nm = normMusic(m[1]);
    if (nm) parts.push(nm);
  }
  const noBr = normMusic(caRaw.replace(/\([^)]*\)/g, ''));
  if (noBr && !parts.includes(noBr)) parts.push(noBr);

  for (const p of parts) {
    const pc = p.replace(/\s+/g, '');
    if (p === na || (naC.length >= 2 && pc === naC)) return 60;
  }
  for (const p of parts) {
    if (na.length >= 3 && (p.split(' ').includes(na) || na.split(' ').includes(p))) return 45;
    const pc = p.replace(/\s+/g, '');
    if (naC.length >= 4 && (pc.includes(naC) || (pc.length >= 4 && naC.includes(pc)))) return 35;
  }
  return 0;
}

function matchTitleScore(candTitle, reqTitle, wantRemix) {
  const ctRaw = String(candTitle || '').trim();
  if (!ctRaw) return 0;
  if (!wantRemix && _REMIX_RE.test(ctRaw)) return 0;
  const nt = normMusic(cleanMetaTitle(reqTitle));
  if (!nt) return 0;
  const ntC = nt.replace(/\s+/g, '');
  const variants = [...new Set([
    normMusic(cleanMetaTitle(ctRaw)),
    normMusic(ctRaw.replace(/\([^)]*\)|\[[^\]]*\]/g, '')),
    normMusic(ctRaw),
  ].filter(Boolean))];

  for (const v of variants) {
    const vc = v.replace(/\s+/g, '');
    if (v === nt || (ntC.length >= 2 && vc === ntC)) return 100;
  }
  const words = nt.split(' ').filter((w) => w.length >= 2);
  for (const v of variants) {
    if (ntC.length >= 4 && (v.includes(nt) || nt.includes(v))) return 82;
    if (words.length) {
      const vw = new Set(v.split(' '));
      const hits = words.filter((w) => vw.has(w) || (w.length >= 3 && v.includes(w))).length;
      if (hits === words.length) return 80;
      if (words.length >= 3 && hits / words.length >= 0.75) return 65;
    }
  }
  return 0;
}

function decodeHtmlEntities(str) {
  return String(str || '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#x27;|&#39;|&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCharCode(parseInt(h, 16)));
}

function parseGeniusHtmlLyrics(pageHtml) {
  // Надёжное извлечение всех data-lyrics-container="true" с корректной обработкой вложенных <div> и удалением data-exclude-from-selection="true"
  const out = [];
  const openRe = /<div\b[^>]*data-lyrics-container="true"[^>]*>/gi;
  let m;
  while ((m = openRe.exec(pageHtml)) !== null) {
    let pos = m.index + m[0].length;
    let depth = 1;
    const tagRe = /<\/?div\b[^>]*>/gi;
    tagRe.lastIndex = pos;
    let endPos = pageHtml.length;
    let tm;
    while ((tm = tagRe.exec(pageHtml)) !== null) {
      if (tm[0].startsWith('</')) depth--;
      else depth++;
      if (depth === 0) {
        endPos = tm.index;
        break;
      }
    }
    let chunk = pageHtml.slice(pos, endPos);
    // Вырезаем служебные блоки data-exclude-from-selection="true" (шапка "29 Contributors ... Lyrics")
    const exRe = /<div\b[^>]*data-exclude-from-selection="true"[^>]*>/gi;
    let em;
    let cleaned = '';
    let last = 0;
    while ((em = exRe.exec(chunk)) !== null) {
      cleaned += chunk.slice(last, em.index);
      let d2 = 1;
      const t2 = /<\/?div\b[^>]*>/gi;
      t2.lastIndex = em.index + em[0].length;
      let exEnd = chunk.length;
      let tm2;
      while ((tm2 = t2.exec(chunk)) !== null) {
        if (tm2[0].startsWith('</')) d2--;
        else d2++;
        if (d2 === 0) {
          exEnd = tm2.index + tm2[0].length;
          break;
        }
      }
      last = exEnd;
      exRe.lastIndex = exEnd;
    }
    cleaned += chunk.slice(last);
    cleaned = cleaned.replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]+>/g, '');
    const txt = decodeHtmlEntities(cleaned)
      .split(/\r?\n/)
      .map((ln) => ln.replace(/[ \t]+/g, ' ').trim())
      .join('\n')
      .replace(/\n{3,}/g, '\n\n')
      .trim();
    if (txt) out.push(txt);
  }
  return out.join('\n\n').replace(/\n{3,}/g, '\n\n').trim();
}

async function edgeFetchLyrics(artist, title, dur) {
  const cleanA = cleanMetaArtist(artist);
  const cleanT = cleanMetaTitle(title);
  if (!cleanT) return { found: false, synced: '', plain: '', lrcDur: 0, source: '', instrumental: false };
  const wantRemix = _REMIX_RE.test(title);
  // Если трек с SoundCloud/альбома начинается с номера дорожки через пробел ("13 Nuyork Nights At 21"),
  // пробуем параллельно и исходное название (чтобы не сломать "21 Questions" / "7 Rings"), и без номера!
  const altT = /^\s*(?:0?[1-9]|[1-9]\d)\s+(?=[a-zа-яё]{2,})/i.test(cleanT)
    ? cleanT.replace(/^\s*(?:0?[1-9]|[1-9]\d)\s+/, '').trim()
    : '';
  const qStr = `${cleanA} ${cleanT}`.trim();
  const qAlt = altT ? `${cleanA} ${altT}`.trim() : '';

  // 1. LRCLIB (get + search параллельно из Европы/США ~150-300мс!)
  const lrcReqs = [
    fetch('https://lrclib.net/api/search?' + new URLSearchParams({ q: qStr }), { headers: { 'User-Agent': 'NoxMusic/7.44' } })
      .then((r) => (r.ok ? r.json() : []))
      .catch(() => []),
  ];
  if (qAlt && qAlt !== qStr) {
    lrcReqs.push(
      fetch('https://lrclib.net/api/search?' + new URLSearchParams({ q: qAlt }), { headers: { 'User-Agent': 'NoxMusic/7.44' } })
        .then((r) => (r.ok ? r.json() : []))
        .catch(() => [])
    );
  }
  if (cleanA) {
    const gp = new URLSearchParams({ artist_name: cleanA, track_name: cleanT });
    if (dur > 30) gp.set('duration', String(Math.round(dur)));
    lrcReqs.push(
      fetch('https://lrclib.net/api/get?' + gp.toString(), { headers: { 'User-Agent': 'NoxMusic/7.44' } })
        .then((r) => (r.ok ? r.json() : null))
        .then((d) => (d ? [d] : []))
        .catch(() => [])
    );
    if (altT) {
      const gp2 = new URLSearchParams({ artist_name: cleanA, track_name: altT });
      if (dur > 30) gp2.set('duration', String(Math.round(dur)));
      lrcReqs.push(
        fetch('https://lrclib.net/api/get?' + gp2.toString(), { headers: { 'User-Agent': 'NoxMusic/7.44' } })
          .then((r) => (r.ok ? r.json() : null))
          .then((d) => (d ? [d] : []))
          .catch(() => [])
      );
    }
  }
  const lrcBatches = await Promise.all(lrcReqs);
  const lrcCands = lrcBatches.flat().filter(Boolean);
  let bestLrc = null;
  let bestLrcSc = -999;
  for (const c of lrcCands) {
    const synced = String(c.syncedLyrics || '').trim();
    const plain = String(c.plainLyrics || '').trim();
    if (!synced && !plain && !c.instrumental) continue;
    const rawTSc = matchTitleScore(c.trackName || c.name || '', cleanT, wantRemix);
    const altTSc = altT ? matchTitleScore(c.trackName || c.name || '', altT, wantRemix) : 0;
    const tSc = Math.max(rawTSc, altTSc);
    if (tSc <= 0) continue;
    const aSc = matchArtistScore(c.artistName || '', cleanA);
    if (cleanA && aSc <= 0) continue;
    // Лёгкий приоритет (+12) точному совпадению с цифрой (для "21 Questions", "7 Rings"),
    // но synced караоке (+130 vs +25) уверенно выигрывает у обрывочного plain-текста ("13 nuyork nights at 21")!
    let sc = tSc + (rawTSc >= altTSc && rawTSc > 0 ? 12 : 0) + aSc + (synced ? 130 : plain ? 25 : 0);
    const cd = Number(c.duration || 0);
    if (dur > 30 && cd > 20) {
      const diff = Math.abs(cd - dur);
      if (diff <= 2.0) sc += 90;
      else if (diff <= 4.5) sc += 65;
      else if (diff <= 8) sc += 35;
      else if (diff <= 15) sc += 10;
      else if (synced && tSc === 100 && diff <= 45) sc -= 15;
      else sc -= 45;
    }
    if (sc > bestLrcSc) {
      bestLrcSc = sc;
      bestLrc = c;
    }
  }
  if (bestLrc && bestLrcSc > 0) {
    const synced = String(bestLrc.syncedLyrics || '').trim();
    const plain = String(bestLrc.plainLyrics || '').trim();
    if (synced || plain) {
      return { found: true, synced, plain, lrcDur: Number(bestLrc.duration || 0), source: 'lrclib', instrumental: false };
    }
    if (bestLrc.instrumental) {
      return { found: false, synced: '', plain: '', lrcDur: Number(bestLrc.duration || 0), source: 'lrclib', instrumental: true };
    }
  }

  // 2. Резерв параллельно: Genius + Lyrics.ovh
  const genQ = qAlt || qStr;
  const genProm = (async () => {
    try {
      const r = await fetch('https://genius.com/api/search/song?' + new URLSearchParams({ q: genQ }), {
        headers: { 'User-Agent': SC_UA, Accept: 'application/json' },
      });
      if (!r.ok) return null;
      const d = await r.json();
      const hits = ((d.response && d.response.sections) || []).flatMap((s) => s.hits || []);
      let bestUrl = '';
      let bestSc = 0;
      for (const h of hits.slice(0, 8)) {
        const res = h.result || {};
        const u = String(res.url || '');
        if (!u.startsWith('https://genius.com/')) continue;
        const tSc = Math.max(
          matchTitleScore(res.title || '', cleanT, wantRemix),
          altT ? matchTitleScore(res.title || '', altT, wantRemix) : 0
        );
        if (tSc <= 0) continue;
        const aSc = matchArtistScore((res.primary_artist && res.primary_artist.name) || '', cleanA);
        if (cleanA && aSc <= 0) continue;
        if (tSc + aSc > bestSc) {
          bestSc = tSc + aSc;
          bestUrl = u;
        }
      }
      if (!bestUrl) return null;
      const pr = await fetch(bestUrl, { headers: { 'User-Agent': SC_UA, 'Accept-Language': 'ru-RU,ru;q=0.9,en;q=0.8' } });
      if (!pr.ok) return null;
      const plain = parseGeniusHtmlLyrics(await pr.text());
      if (plain.length >= 30) {
        return { found: true, synced: '', plain, lrcDur: 0, source: 'genius', instrumental: false };
      }
    } catch (_) {}
    return null;
  })();

  const ovhProm = (async () => {
    if (!cleanA) return null;
    try {
      const r = await fetch(`https://api.lyrics.ovh/v1/${encodeURIComponent(cleanA)}/${encodeURIComponent(cleanT)}`, {
        headers: { 'User-Agent': SC_UA },
      });
      if (!r.ok) return null;
      const d = await r.json();
      const plain = String((d && d.lyrics) || '').trim();
      if (plain.length >= 30) {
        return { found: true, synced: '', plain, lrcDur: 0, source: 'lyrics.ovh', instrumental: false };
      }
    } catch (_) {}
    return null;
  })();

  const [genRes, ovhRes] = await Promise.all([genProm, ovhProm]);
  if (genRes && genRes.found) return genRes;
  if (ovhRes && ovhRes.found) return ovhRes;
  return { found: false, synced: '', plain: '', lrcDur: 0, source: '', instrumental: false };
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

  // Тексты песен на Vercel Edge (LRCLIB караоке + Genius + Lyrics.ovh — 0 блокировок РКН!)
  if (path === '/lyrics') {
    const artist = (url.searchParams.get('artist') || '').trim();
    const title = (url.searchParams.get('title') || '').trim();
    const dur = Number(url.searchParams.get('dur') || 0) || 0;
    if (!title) {
      return new Response(JSON.stringify({ found: false }), {
        status: 400,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
    const res = await edgeFetchLyrics(artist, title, dur);
    // Кэшируем на 6ч только синхронное караоке; plain/не найдено кэшируем на 5 мин, чтобы не залипало в NSURLCache/CDN!
    const ttl = (res.found && res.synced) ? 21600 : 300;
    return new Response(JSON.stringify(res), {
      status: 200,
      headers: {
        ...CORS_HDRS,
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': `public, max-age=${ttl}, s-maxage=${ttl}`,
      },
    });
  }

  // Быстрый Edge-прокси обложек SoundCloud (i1.sndcdn.com -> Vercel Edge CDN 30 дней, ~150-250мс без VPN!)
  if (path === '/sc-img') {
    const imgU = (url.searchParams.get('u') || '').trim();
    if (!isAllowedScMediaHost(imgU)) {
      return new Response('Forbidden', { status: 403, headers: CORS_HDRS });
    }
    try {
      const r = await fetch(imgU, { headers: { 'User-Agent': SC_UA } });
      if (!r.ok) return new Response('Not Found', { status: 404, headers: CORS_HDRS });
      const ct = r.headers.get('content-type') || 'image/jpeg';
      if (!ct.toLowerCase().startsWith('image/')) {
        return new Response('Bad Media', { status: 403, headers: CORS_HDRS });
      }
      return new Response(r.body, {
        status: 200,
        headers: {
          ...CORS_HDRS,
          'Content-Type': ct,
          'Cache-Control': 'public, max-age=2592000, s-maxage=2592000, immutable',
        },
      });
    } catch (_) {
      return new Response('Image error', { status: 502, headers: CORS_HDRS });
    }
  }

  // Быстрый Deezer Edge Proxy для обложек и фото артистов (без РФ-блокировок api.deezer.com!)
  if (path === '/dz-cover') {
    const q = (url.searchParams.get('q') || '').trim();
    const kind = url.searchParams.get('kind') === 'artist' ? 'artist' : 'track';
    const limit = Math.min(10, Math.max(1, Number(url.searchParams.get('limit') || (kind === 'artist' ? 4 : 6))));
    if (!q) {
      return new Response(JSON.stringify({ data: [] }), {
        status: 400,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
    try {
      const dr = await fetch(
        `https://api.deezer.com/search/${kind}?` + new URLSearchParams({ q, limit: String(limit) }),
        { headers: { 'User-Agent': SC_UA } }
      );
      if (!dr.ok) {
        return new Response(JSON.stringify({ data: [] }), {
          status: 502,
          headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
        });
      }
      const txt = await dr.text();
      return new Response(txt, {
        status: 200,
        headers: {
          ...CORS_HDRS,
          'Content-Type': 'application/json; charset=utf-8',
          'Cache-Control': 'public, max-age=43200, s-maxage=43200',
        },
      });
    } catch (_) {
      return new Response(JSON.stringify({ data: [] }), {
        status: 502,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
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
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'public, max-age=180, s-maxage=180' },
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
    const rawTrans = (url.searchParams.get('trans') || '').trim();
    const rawUrl = (url.searchParams.get('url') || '').trim();
    const raw = rawTrans.startsWith('https://api-v2.soundcloud.com/') ? rawTrans : rawUrl;
    if (!raw || (!raw.startsWith('https://soundcloud.com/') && !raw.startsWith('https://api-v2.soundcloud.com/'))) {
      return new Response(JSON.stringify({ ok: false, error: 'invalid_url' }), {
        status: 400,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
    try {
      let cid = await getScClientId(false);
      let res = await resolveScStreamUrl(raw, cid, rawUrl);
      if (res.status === 401 || res.status === 403) {
        cid = await getScClientId(true);
        if (cid) res = await resolveScStreamUrl(raw, cid, rawUrl);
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

  // SoundCloud Warm-up (прогревает .m3u8 + init.mp4 + data000 в Edge CDN на pointerdown / prefetchNext!)
  if (path === '/sc-warm') {
    const rawTrans = (url.searchParams.get('trans') || '').trim();
    const rawUrl = (url.searchParams.get('url') || '').trim();
    const directMode = url.searchParams.get('direct') === '1';
    const raw = rawTrans.startsWith('https://api-v2.soundcloud.com/') ? rawTrans : rawUrl;
    if (!raw || (!raw.startsWith('https://soundcloud.com/') && !raw.startsWith('https://api-v2.soundcloud.com/'))) {
      return new Response(JSON.stringify({ ok: false }), { status: 400, headers: { ...CORS_HDRS, 'Content-Type': 'application/json' } });
    }
    try {
      const built = await buildScM3u8Response(raw, rawUrl, directMode, 'GET', null);
      if (built.ok && built.isHls && !directMode && Array.isArray(built.firstSegs) && built.firstSegs.length) {
        // Прогреваем init.mp4 и первый сегмент параллельно в Edge CDN
        await Promise.allSettled(
          built.firstSegs.slice(0, 2).map((segU) =>
            fetch(segU, { headers: { 'User-Agent': SC_UA, 'Accept-Encoding': 'identity' } }).then((r) => r.arrayBuffer()).catch(() => null)
          )
        );
      }
      return new Response(JSON.stringify({ ok: Boolean(built.ok), segsWarmed: (built.firstSegs || []).length }), {
        status: 200,
        headers: { ...CORS_HDRS, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
      });
    } catch (_) {
      return new Response(JSON.stringify({ ok: false }), { status: 200, headers: { ...CORS_HDRS, 'Content-Type': 'application/json' } });
    }
  }

  // SoundCloud HLS Playlist / Stream Edge Proxy (поддержка прямого transUrl, Edge-кэша 90с и &direct=1 для VPN!)
  if (path === '/sc-m3u8') {
    const rawTrans = (url.searchParams.get('trans') || '').trim();
    const rawUrl = (url.searchParams.get('url') || '').trim();
    const directMode = url.searchParams.get('direct') === '1';
    const raw = rawTrans.startsWith('https://api-v2.soundcloud.com/') ? rawTrans : rawUrl;
    if (!raw || (!raw.startsWith('https://soundcloud.com/') && !raw.startsWith('https://api-v2.soundcloud.com/'))) {
      return new Response('Bad Request', { status: 400, headers: CORS_HDRS });
    }
    try {
      const built = await buildScM3u8Response(raw, rawUrl, directMode, req.method, req.headers.get('range'));
      if (!built.ok) {
        return new Response(built.msg || 'Stream unavailable', { status: built.status || 502, headers: CORS_HDRS });
      }
      return new Response(built.body, { status: built.status || 200, headers: built.headers });
    } catch (e) {
      return new Response('Edge error: ' + String(e), { status: 502, headers: CORS_HDRS });
    }
  }

  // SoundCloud Audio Segment Edge Proxy (чистый Content-Length, честный 206 Range + Accept-Encoding: identity)
  if (path === '/sc-seg') {
    const segUrl = (url.searchParams.get('u') || '').trim();
    if (!isAllowedScMediaHost(segUrl)) {
      return new Response('Forbidden', { status: 403, headers: CORS_HDRS });
    }
    try {
      const upHdrs = { 'User-Agent': SC_UA, 'Accept-Encoding': 'identity' };
      const rng = req.headers.get('range');
      if (rng) upHdrs['Range'] = rng;
      const up = await fetch(segUrl, { headers: upHdrs });
      const outHdrs = new Headers(CORS_HDRS);
      outHdrs.set('Content-Type', up.headers.get('content-type') || 'audio/mp4');
      outHdrs.set('Accept-Ranges', up.headers.get('accept-ranges') || 'bytes');
      outHdrs.set('Vary', 'Range');
      // Для Range (206) отключаем Edge CDN кэш, чтобы Vercel никогда не подменял 206 на кэшированный 200!
      if (rng || up.status === 206) {
        outHdrs.set('Cache-Control', 'private, no-store');
      } else {
        outHdrs.set('Cache-Control', 'public, max-age=3600, s-maxage=3600');
      }
      const cr = up.headers.get('content-range');
      if (cr) outHdrs.set('Content-Range', cr);
      const upLen = Number(up.headers.get('content-length') || 0);
      // Буферизуем fMP4-сегмент (init.mp4 ~761B, data*.m4s ~200KB), чтобы Vercel Edge не резал Content-Length на chunked!
      if (req.method === 'GET' && (up.status === 200 || up.status === 206) && (!upLen || upLen <= 1048576)) {
        const buf = await up.arrayBuffer();
        outHdrs.set('Content-Length', String(buf.byteLength));
        return new Response(buf, { status: up.status, headers: outHdrs });
      }
      if (upLen > 0) outHdrs.set('Content-Length', String(upLen));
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

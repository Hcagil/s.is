export type SalesStep = 'page' | 'action' | 'report' | 'shops' | 'shop';
export type SalesErrorCode = 'login' | 'timeout' | 'shape' | 'config' | 'other';
export class SalesError extends Error { constructor(readonly code: SalesErrorCode, readonly step?: SalesStep) { super(code); } }

/**
 * The one place that talks to the sales source; base URL from secret SALES_SOURCE_URL (so a fake server can stand in), SALES_SOURCE_USER / SALES_SOURCE_PASSWORD;
 * returns the sum of all shops' totals as "1.234.567,50". Any shop that fails fails the whole ask.
 */
async function readCapped(res: Response): Promise<string> {
  const reader = res.body?.getReader();
  if (!reader) throw new SalesError('shape');
  let total = 0;
  const chunks: Uint8Array[] = [];
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > 1048576) {
      await reader.cancel();
      throw new SalesError('shape'); // a reply over 1 MiB is not the page we expect
    }
    chunks.push(value);
  }
  const decoder = new TextDecoder();
  return chunks.map((c) => decoder.decode(c, { stream: true })).join('') + decoder.decode();
}

// Plain string search and JSON.parse only: no pattern runs over the page.
function shopIds(html: string): string[] {
  const at = html.indexOf('branches: [');
  const block = at < 0 ? '' : html.slice(at + 'branches: '.length, at + 8192);
  const end = block.indexOf('}]');
  if (end < 0) throw new SalesError('shape');
  let list: unknown;
  try {
    list = JSON.parse(block.slice(0, end + 2));
  } catch {
    throw new SalesError('shape');
  }
  if (!Array.isArray(list) || list.length === 0 || list.length > 20) throw new SalesError('shape');
  const ids = list.map((s) => (s as { id?: unknown } | null)?.id);
  if (!ids.every((id): id is string => typeof id === 'string' && /^[0-9]{1,10}$/.test(id))) throw new SalesError('shape');
  if (new Set(ids).size !== ids.length) throw new SalesError('shape'); // a shop twice would count twice
  return ids;
}

export async function fetchSalesTotal(day: string, prev: boolean): Promise<string> {
  void day; // shortcut: durum picks the day on the source's side; tarihBaslangic/tarihBitis not sent, add if the real call shows durum alone is not enough
  const baseUrl = Deno.env.get('SALES_SOURCE_URL');
  const username = Deno.env.get('SALES_SOURCE_USER');
  const password = Deno.env.get('SALES_SOURCE_PASSWORD');
  if (!baseUrl || !username || !password) {
    throw new SalesError('config');
  }
  const base = baseUrl.replace(/\/+$/, '');
  const signal = AbortSignal.timeout(15000);
  const durum = prev ? 'dun' : 'bugun';
  let step: SalesStep = 'page';
  try {
    // the site rejects a login without the anti-forgery token (hidden field + matching cookie from the login page)
    const page = await fetch(`${base}/Authentication/Login`, { redirect: 'manual', signal });
    const jar = new Map<string, string>(); // one cookie per name, the newest one, as a browser does
    const keep = (r: Response) => { for (const c of r.headers.getSetCookie()) { const pair = c.split(';')[0]; jar.set(pair.split('=')[0], pair); } };
    const cookies = () => [...jar.values()].join('; ');
    keep(page);
    const pageHtml = page.status === 200 ? await readCapped(page) : (await page.body?.cancel(), '');
    // bounded window against regex backtracking
    const ti = pageHtml.indexOf('name="__RequestVerificationToken"');
    let field: string | undefined;
    if (ti >= 0) {
      const start = pageHtml.lastIndexOf('<input', ti);
      const end = pageHtml.indexOf('>', ti);
      if (start >= 0 && end >= 0) {
        const tag = pageHtml.slice(start, Math.min(end, start + 1024));
        field = tag.match(/value="([^"]*)"/)?.[1];
      }
    }
    if (!field || !jar.has('__RequestVerificationToken')) throw new SalesError('login', step);
    step = 'action';
    const res = await fetch(`${base}/Authentication/LoginAction`, {
      method: 'POST', redirect: 'manual', signal,
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Cookie: cookies() },
      body: new URLSearchParams({ UygulamaTipi: '3', UserName: username, Password: password, __RequestVerificationToken: field })
    });
    await res.body?.cancel();
    const set = res.headers.getSetCookie();
    if (res.status >= 400 || set.length === 0) throw new SalesError('login', step);
    keep(res);
    step = 'report';
    const res2 = await fetch(`${base}/OzetRaporlar/List?durum=${durum}`, { redirect: 'manual', signal, headers: { Cookie: cookies() } });
    keep(res2);
    if (res2.status !== 200) {
      await res2.body?.cancel();
      throw new SalesError('login', step); // a wrong login also answers 302: only 200 means the session is accepted
    }
    step = 'shops';
    const ids = shopIds(await readCapped(res2));
    step = 'shop';
    let kurus = 0; // whole kurus: no rounding errors in the sum
    for (const id of ids) {
      const r = await fetch(`${base}/BranchReportData/SummaryBranch?durum=${durum}&branchId=${id}`, { redirect: 'manual', signal, headers: { Cookie: cookies() } });
      if (r.status !== 200) {
        await r.body?.cancel();
        const signedOut = (r.status >= 300 && r.status < 400) || r.status === 401 || r.status === 403;
        throw new SalesError(signedOut ? 'login' : 'other', step);
      }
      const text = await readCapped(r); // outside the try: a timeout stays a timeout
      let body: { id?: unknown; ok?: unknown; ciro?: unknown } | null;
      try {
        body = JSON.parse(text);
      } catch {
        throw new SalesError('shape', step);
      }
      const ciro = body?.ciro;
      if (body?.id !== id || body.ok !== true || typeof ciro !== 'number' || !Number.isFinite(ciro) || ciro < 0) throw new SalesError('shape', step);
      kurus += Math.round(ciro * 100);
    }
    const lira = String(Math.floor(kurus / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, '.');
    return `${lira},${String(kurus % 100).padStart(2, '0')}`;
  } catch (e) {
    if (e instanceof SalesError) throw e.step ? e : new SalesError(e.code, step);
    const n = (e as { name?: string }).name;
    if (n === 'TimeoutError' || n === 'AbortError') throw new SalesError('timeout', step);
    throw new SalesError('other', step); // a plain network error: its message is never read or logged
  }
}

// Supabase Edge Function: waitlist
// Deploy: supabase functions deploy waitlist --project-ref sxryytppppbxyiwsqsft --no-verify-jwt
//
// Keeps the service-role key server-side, validates input, rate-limits by IP,
// and writes to public.waitlist.

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const SUPABASE_URL = Deno.env.get('SUPABASE_URL') ?? '';
const SERVICE_KEY =
  Deno.env.get('WAITLIST_SERVICE_KEY') ??
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ??
  '';

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const RATE_LIMIT = 5;
const RATE_WINDOW_SECONDS = 600;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, 'Content-Type': 'application/json' },
  });
}

async function rest(path: string, init: RequestInit = {}): Promise<Response> {
  return fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      'Content-Type': 'application/json',
      ...(init.headers ?? {}),
    },
  });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (req.method !== 'POST') {
    return json({ error: 'method_not_allowed' }, 405);
  }
  if (!SUPABASE_URL || !SERVICE_KEY) {
    return json({ error: 'server_not_configured' }, 500);
  }

  let body: { email?: unknown; source?: unknown; platform?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: 'invalid_json' }, 400);
  }

  const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
  if (!email || email.length > 254 || !EMAIL_RE.test(email)) {
    return json({ error: 'invalid_email' }, 400);
  }

  const source =
    typeof body.source === 'string' && body.source.trim()
      ? body.source.trim().slice(0, 64)
      : 'highlightmoment-landing';
  const platform =
    typeof body.platform === 'string' && body.platform.trim()
      ? body.platform.trim().slice(0, 64)
      : 'macOS';

  // Best-effort IP rate limit (5 requests / 10 minutes). Never blocks on RPC errors.
  const ip =
    (req.headers.get('x-forwarded-for') ?? req.headers.get('cf-connecting-ip') ?? '')
      .split(',')[0]
      .trim() || 'unknown';
  try {
    const rl = await rest('rpc/claim_waitlist_rate_limit', {
      method: 'POST',
      body: JSON.stringify({
        p_ip: ip,
        p_limit: RATE_LIMIT,
        p_window_seconds: RATE_WINDOW_SECONDS,
      }),
    });
    if (rl.ok) {
      const allowed = await rl.json();
      if (allowed === false) {
        return json({ error: 'rate_limited' }, 429);
      }
    }
  } catch {
    // Rate limiting is best-effort; continue with the signup.
  }

  try {
    const res = await rest('waitlist', {
      method: 'POST',
      headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({ email, source, platform }),
    });
    if (res.status === 201) {
      return json({ ok: true, status: 'joined' }, 201);
    }
    if (res.status === 409) {
      return json({ ok: true, status: 'duplicate' }, 409);
    }
    return json({ error: 'insert_failed' }, 502);
  } catch {
    return json({ error: 'upstream_unreachable' }, 502);
  }
});

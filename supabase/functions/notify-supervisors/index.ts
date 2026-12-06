// =====================================================================
// ToolRequest - Edge Function "notify-supervisors"
// Sends a push notification to every supervisor phone when a new
// request is created. It is called by the database trigger in
// supabase/03_push.sql (never by the web page).
//
// Secrets (Supabase > Edge Functions > Secrets):
//   VAPID_PRIVATE_KEY  the private key (JWK, one line of JSON)
//   VAPID_SUBJECT      mailto:your-email
//   WEBHOOK_SECRET     same value saved in Vault as "push_webhook_secret"
// =====================================================================
import { buildPushHTTPRequest } from "npm:@pushforge/builder@2.0.4";

const PRIVATE_JWK = Deno.env.get("VAPID_PRIVATE_KEY") ?? "";
const CONTACT = Deno.env.get("VAPID_SUBJECT") ?? "";
const SECRET = Deno.env.get("WEBHOOK_SECRET") ?? "";

const TEXT: Record<string, { newReq: string; urgent: string }> = {
  en: { newReq: "New tool request", urgent: "URGENT - WORK STOPPED" },
  es: { newReq: "Nuevo pedido de herramienta", urgent: "URGENTE - TRABAJO PARADO" },
  ht: { newReq: "Nouvo demann zouti", urgent: "IJAN - TRAVAY LA KANPE" },
  fr: { newReq: "Nouvelle demande d'outil", urgent: "URGENT - TRAVAIL ARRÊTÉ" },
};

type Sub = { endpoint: string; keys: { p256dh: string; auth: string }; lang?: string };
type Req = { id: number; tool: string; name: string; dept: string; urg: string; station?: string | null };

Deno.serve(async (req) => {
  // Only the database trigger knows this secret
  if (!SECRET || req.headers.get("x-webhook-secret") !== SECRET) {
    return new Response("forbidden", { status: 403 });
  }
  if (!PRIVATE_JWK || !CONTACT) {
    return new Response("missing VAPID secrets", { status: 500 });
  }

  let data: { request: Req; subscriptions: Sub[] };
  try {
    data = await req.json();
  } catch {
    return new Response("bad json", { status: 400 });
  }
  const r = data.request;
  const subs = Array.isArray(data.subscriptions) ? data.subscriptions : [];
  const urgent = r.urg === "URGENT - WORK STOPPED";

  const results = await Promise.allSettled(subs.map(async (sub) => {
    const t = TEXT[sub.lang ?? "en"] ?? TEXT.en;
    const payload = {
      title: urgent ? `🚨 ${t.urgent}` : `🔧 ${t.newReq}`,
      body: `${r.tool} - ${r.name}${r.station ? ` · ${r.station}` : ""}`,
      url: "/",
      tag: `request-${r.id}`,
      urgent,
    };
    const { endpoint, headers, body } = await buildPushHTTPRequest({
      privateJWK: PRIVATE_JWK,
      subscription: { endpoint: sub.endpoint, keys: sub.keys },
      message: {
        payload,
        adminContact: CONTACT,
        options: { ttl: 3600, urgency: urgent ? "high" : "normal" },
      },
    });
    const res = await fetch(endpoint, { method: "POST", headers, body });
    if (res.ok) return res.status;
    // Keep the push service's reason (Apple/Google) so problems are easy to see
    const why = (await res.text().catch(() => "")).slice(0, 200);
    return `${res.status} ${why}`.trim();
  }));

  const summary = results.map((x) => (x.status === "fulfilled" ? x.value : String(x.reason)));
  console.log(JSON.stringify({ request: r.id, sent: summary }));
  return Response.json({ sent: summary });
});

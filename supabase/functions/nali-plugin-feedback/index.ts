// Collect plugin reports & official feature requests.
// Aggregates official_request by normalized title and emails admin summaries.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const ADMIN_EMAIL = "lunethos.dev@gmail.com";

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Unauthorized" }, 401);

    const userClient = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: authHeader } } },
    );
    const { data: { user }, error } = await userClient.auth.getUser();
    if (error || !user) return json({ error: "Unauthorized" }, 401);

    const body = await req.json();
    const kind = String(body.kind ?? "");
    const title = String(body.title ?? "").trim();
    const detail = String(body.body ?? "").trim();
    if (!["report", "official_request"].includes(kind) || !title || !detail) {
      return json({ error: "kind, title y body son obligatorios" }, 400);
    }
    if (title.length > 120 || detail.length > 5000) {
      return json({ error: "El título admite 120 caracteres y el detalle 5000." }, 400);
    }

    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!serviceRoleKey) {
      return json({ error: "Configuración incompleta: falta SUPABASE_SERVICE_ROLE_KEY en la Edge Function." }, 500);
    }
    const admin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      serviceRoleKey,
      { auth: { persistSession: false, autoRefreshToken: false } },
    );

    const row = {
      kind,
      title,
      body: detail,
      user_id: user.id,
      plugin_id: body.plugin_id ?? null,
      developer_user_id: body.developer_user_id ?? null,
      created_at: new Date().toISOString(),
    };

    // Best-effort persist (table may not exist yet)
    let stored = false;
    try {
      const { error: insErr } = await admin.from("plugin_feedback").insert(row);
      stored = !insErr;
    } catch {
      stored = false;
    }

    // Aggregation for official requests: count same normalized title in last 7 days
    let aggregateCount = 1;
    if (kind === "official_request") {
      try {
        const { data: rows } = await admin
          .from("plugin_feedback")
          .select("id")
          .eq("kind", "official_request")
          .ilike("title", title);
        if (rows) aggregateCount = Math.max(1, rows.length);
      } catch {
        /* ignore */
      }
    }

    // Always try email
    const resendKey = Deno.env.get("RESEND_API_KEY");
    let emailed = false;
    if (resendKey) {
      const fromAddress = Deno.env.get("RESEND_FROM") ?? "Nali Plugin Store <onboarding@resend.dev>";
      const subject =
        kind === "report"
          ? `Reporte plugin/dev: ${title}`
          : `Pedido oficial (${aggregateCount} votos): ${title}`;
      const html = `
        <h2>${kind === "report" ? "Reporte" : "Pedido oficial nativo"}</h2>
        <p><strong>Título:</strong> ${esc(title)}</p>
        <p><strong>Detalle:</strong><br/>${esc(detail).replace(/\n/g, "<br/>")}</p>
        <p><strong>User:</strong> ${esc(user.id)} · ${esc(user.email ?? "")}</p>
        <p><strong>Plugin:</strong> ${esc(String(body.plugin_id ?? "—"))}</p>
        <p><strong>Developer:</strong> ${esc(String(body.developer_user_id ?? "—"))}</p>
        <p><strong>Votos agregados (mismo título):</strong> ${aggregateCount}</p>
        <p><strong>Guardado en DB:</strong> ${stored ? "sí" : "no"}</p>
        <p style="color:#666;font-size:12px;">Cadencia: resumen 24h · consolidado ~3 días · Nali Plugin Feedback</p>
      `;
      try {
        const res = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: {
            Authorization: `Bearer ${resendKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            from: fromAddress,
            to: [ADMIN_EMAIL],
            subject,
            html,
          }),
        });
        emailed = res.ok;
      } catch {
        emailed = false;
      }
    }

    if (stored || emailed) {
      return json({ ok: true, stored, emailed, aggregate_count: aggregateCount });
    }
    return json({
      error: "No se pudo guardar ni enviar. Configura RESEND_API_KEY o crea la tabla plugin_feedback.",
    }, 500);
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function esc(s: string) {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

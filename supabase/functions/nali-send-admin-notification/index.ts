// Nali Admin Notifications — sends email to lunethos.dev@gmail.com via Resend
// Requires RESEND_API_KEY secret. From address must be a verified domain in Resend.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const ADMIN_EMAIL = "lunethos.dev@gmail.com";

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (!resendKey) {
      return json({
        error: "RESEND_API_KEY not configured",
        hint: "Set the secret in Supabase Dashboard → Edge Functions → Secrets",
      }, 500);
    }

    const body = await req.json();
    const {
      type = "generic",
      plugin_id,
      version_id,
      user_id,
      public_name,
      risk_level,
      findings = [],
      summary,
      rejection_reason,
    } = body;

    let subject = "Nali Plugin Store — Notificación";
    let html = "";

    switch (type) {
      case "developer_application":
        subject = `Nueva solicitud de desarrollador: ${public_name ?? "Usuario"}`;
        html = `
          <h2>Nueva solicitud de desarrollador</h2>
          <p><strong>Nombre público:</strong> ${escapeHtml(public_name ?? "—")}</p>
          <p><strong>User ID:</strong> ${escapeHtml(user_id ?? "—")}</p>
          <p>Revisa y aprueba/rechaza desde el panel de administración.</p>
          <p style="color:#666;font-size:12px;">Nali Plugin Store · ${new Date().toISOString()}</p>
        `;
        break;

      case "plugin_needs_review":
        subject = `Plugin requiere revisión humana — ${plugin_id ?? "desconocido"} (${risk_level ?? "?"})`;
        html = `
          <h2>Nali Guardian — Revisión humana requerida</h2>
          <p><strong>Plugin:</strong> ${escapeHtml(plugin_id ?? "—")}</p>
          <p><strong>Versión ID:</strong> ${escapeHtml(version_id ?? "—")}</p>
          <p><strong>Nivel de riesgo:</strong> ${escapeHtml(risk_level ?? "—")}</p>
          <p><strong>Resumen:</strong> ${escapeHtml(summary ?? "—")}</p>
          <h3>Hallazgos</h3>
          <ul>${(findings as string[]).map((f) => `<li>${escapeHtml(f)}</li>`).join("") || "<li>Ninguno</li>"}</ul>
          <p style="color:#666;font-size:12px;">Nali Guardian · ${new Date().toISOString()}</p>
        `;
        break;

      case "plugin_submitted":
        subject = `Nuevo plugin enviado a revisión: ${plugin_id ?? "—"}`;
        html = `
          <h2>Plugin enviado</h2>
          <p><strong>Plugin ID:</strong> ${escapeHtml(plugin_id ?? "—")}</p>
          <p><strong>Versión:</strong> ${escapeHtml(version_id ?? "—")}</p>
          <p>El análisis automático de Nali Guardian se ejecutará a continuación.</p>
        `;
        break;

      case "developer_rejected":
        subject = `Solicitud de desarrollador rechazada`;
        html = `
          <h2>Solicitud rechazada</h2>
          <p><strong>User ID:</strong> ${escapeHtml(user_id ?? "—")}</p>
          <p><strong>Motivo:</strong> ${escapeHtml(rejection_reason ?? "No especificado")}</p>
        `;
        break;

      default:
        subject = summary ? `Nali: ${summary.slice(0, 60)}` : "Nali Plugin Store — Notificación";
        html = `<p>${escapeHtml(summary ?? JSON.stringify(body))}</p>`;
    }

    // Resend requires a verified domain for the "from" address.
    // Replace with your verified sender, e.g. "Nali <noreply@tudominio.com>"
    const fromAddress = Deno.env.get("RESEND_FROM") ?? "Nali Plugin Store <onboarding@resend.dev>";

    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${resendKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: fromAddress,
        to: [ADMIN_EMAIL],
        subject,
        html,
      }),
    });

    const result = await res.json();
    if (!res.ok) {
      return json({ error: "Resend failed", details: result }, 502);
    }

    return json({ ok: true, id: result.id, to: ADMIN_EMAIL });
  } catch (err) {
    return json({ error: String(err) }, 500);
  }
});

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function escapeHtml(s: string) {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

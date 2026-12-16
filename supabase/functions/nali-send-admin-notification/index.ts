// Internal Nali mail relay. Only trusted Edge Functions holding the service-role key may call it.
const cors = {
  "Access-Control-Allow-Origin": "null",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), {
  status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
});
const esc = (value: unknown) => String(value ?? "").replace(/[&<>"']/g, c =>
  ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const authorization = req.headers.get("Authorization") ?? "";
  if (!service || authorization !== `Bearer ${service}`) return json({ error: "forbidden_internal_only" }, 403);
  const apiKey = Deno.env.get("RESEND_API_KEY") ?? "";
  const from = Deno.env.get("NALI_EMAIL_FROM") ?? "";
  const to = Deno.env.get("NALI_ADMIN_EMAIL") ?? "";
  if (!apiKey || !from || !to) return json({
    error: "mail_configuration_missing",
    missing: [!apiKey && "RESEND_API_KEY", !from && "NALI_EMAIL_FROM", !to && "NALI_ADMIN_EMAIL"].filter(Boolean),
  }, 503);
  try {
    const body = await req.json();
    const type = String(body.type ?? "generic");
    const plugin = esc(body.plugin_id ?? "—");
    const version = esc(body.version_id ?? "—");
    const risk = esc(body.risk_level ?? "—");
    const summary = esc(String(body.summary ?? "").slice(0, 1500));
    const findings = Array.isArray(body.findings) ? body.findings.slice(0, 10).map(esc) : [];
    let subject = "Nali · Notificación";
    let html = "";
    if (type === "plugin_needs_review") {
      subject = `Nali Guardian · Revisión requerida · ${String(body.plugin_id ?? "plugin").slice(0, 80)}`;
      html = `<h2>Revisión humana requerida</h2><p><b>Plugin:</b> ${plugin}</p><p><b>Versión:</b> ${version}</p><p><b>Riesgo:</b> ${risk}</p><p>${summary}</p><ul>${findings.map(x => `<li>${x}</li>`).join("")}</ul>`;
    } else if (type === "developer_application") {
      subject = "Nali · Nueva solicitud de desarrollador";
      html = `<h2>Nueva solicitud</h2><p><b>Nombre:</b> ${esc(body.public_name)}</p><p><b>Cuenta:</b> ${esc(body.user_id)}</p><p>${summary}</p>`;
    } else if (type === "plugin_submitted") {
      subject = "Nali · Plugin enviado a revisión";
      html = `<p>Plugin: ${plugin}</p><p>Versión: ${version}</p><p>${summary}</p>`;
    } else if (type === "developer_rejected") {
      subject = "Nali · Solicitud de desarrollador rechazada";
      html = `<p>Cuenta: ${esc(body.user_id)}</p><p>Motivo: ${esc(body.rejection_reason)}</p>`;
    } else {
      return json({ error: "unsupported_notification_type" }, 400);
    }
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from, to: [to], subject, html }),
      signal: AbortSignal.timeout(12000),
    });
    const result = await response.json().catch(() => ({}));
    if (!response.ok) return json({ error: "resend_failed", status: response.status, details: result }, 502);
    return json({ ok: true, id: result.id, to });
  } catch (error) {
    console.error("nali_admin_notification_error", String(error));
    return json({ error: "notification_failed" }, 500);
  }
});

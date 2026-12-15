import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const esc = (v: unknown) => String(v ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
async function send(key: string, from: string, to: string, subject: string, html: string) {
  const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" }, body: JSON.stringify({ from, to: [to], subject, html }), signal: AbortSignal.timeout(12000) });
  const detail = await r.text(); if (!r.ok) throw new Error(`Resend ${r.status}: ${detail.slice(0, 300)}`); return true;
}
Deno.serve(async req => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const authorization = req.headers.get("Authorization"); if (!authorization) return json({ error: "unauthorized" }, 401);
    const url = Deno.env.get("SUPABASE_URL") ?? "", anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "", service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!url || !anon || !service) return json({ error: "server_configuration_missing" }, 503);
    const auth = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
    const { data: { user }, error: authError } = await auth.auth.getUser(); if (authError || !user) return json({ error: "unauthorized" }, 401);
    const body = await req.json(), publicName = String(body.public_name ?? "").trim(), email = String(body.email ?? "").trim(), intent = String(body.intent ?? "").trim(), experience = body.previous_experience == null ? null : String(body.previous_experience);
    if (!publicName || !intent || !/^\S+@\S+\.\S+$/.test(email)) return json({ error: "Nombre público, correo válido e intención son obligatorios." }, 400);
    const db = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: existing, error: lookupError } = await db.from("plugin_developer_applications").select("id,status").eq("user_id", user.id).eq("status", "pending").maybeSingle();
    if (lookupError) return json({ error: "application_lookup_failed", details: lookupError.message }, 500);
    let applicationId = existing?.id;
    if (!existing) {
      const { data, error } = await db.from("plugin_developer_applications").insert({ user_id: user.id, public_name: publicName, email, intent, previous_experience: experience, status: "pending" }).select("id").single();
      if (error) return json({ error: "application_save_failed", details: error.message }, 500);
      applicationId = data.id;
    }
    const key = Deno.env.get("RESEND_API_KEY"), from = Deno.env.get("NALI_EMAIL_FROM"), adminEmail = Deno.env.get("NALI_ADMIN_EMAIL");
    const emailResults: Record<string, unknown> = { configured: Boolean(key && from && adminEmail), admin_sent: false, applicant_confirmation_sent: false };
    if (key && from && adminEmail) {
      const html = `<h2>Nueva solicitud de desarrollador</h2><p><b>Nombre:</b> ${esc(publicName)}</p><p><b>Email:</b> ${esc(email)}</p><p><b>Cuenta Nali:</b> ${esc(user.id)}</p><p><b>Objetivo:</b> ${esc(intent)}</p><p><b>Experiencia:</b> ${esc(experience ?? "—")}</p><p><b>ID:</b> ${esc(applicationId)}</p>`;
      try { emailResults.admin_sent = await send(key, from, adminEmail, `Solicitud de desarrollador: ${publicName}`, html); } catch (e) { emailResults.admin_error = String(e).slice(0, 350); }
      try { emailResults.applicant_confirmation_sent = await send(key, from, email, "Recibimos tu solicitud de desarrollador · Nali", `<p>Hola ${esc(publicName)}, recibimos tu solicitud. Te avisaremos cuando sea revisada.</p>`); } catch (e) { emailResults.applicant_error = String(e).slice(0, 350); }
    } else emailResults.missing_secrets = [!key && "RESEND_API_KEY", !from && "NALI_EMAIL_FROM", !adminEmail && "NALI_ADMIN_EMAIL"].filter(Boolean);
    return json({ ok: true, stored: true, application_id: applicationId, email: emailResults, message: existing ? "Ya tenías una solicitud pendiente." : "Solicitud registrada correctamente." });
  } catch (error) { console.error("developer_apply_error", String(error)); return json({ error: "developer_application_failed", details: String(error).slice(0, 400) }, 500); }
});

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const esc = (value: unknown) => String(value ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
async function sendEmail(key: string, from: string, to: string, subject: string, html: string) {
  const response = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" }, body: JSON.stringify({ from, to: [to], subject, html }), signal: AbortSignal.timeout(12000) });
  const body = await response.text();
  if (!response.ok) throw new Error(`Resend ${response.status}: ${body.slice(0, 300)}`);
  return true;
}
Deno.serve(async req => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return json({ error: "unauthorized" }, 401);
    const url = Deno.env.get("SUPABASE_URL") ?? "", anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "", service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!url || !anon || !service) return json({ error: "server_configuration_missing", missing: [!url && "SUPABASE_URL", !anon && "SUPABASE_ANON_KEY", !service && "SUPABASE_SERVICE_ROLE_KEY"].filter(Boolean) }, 503);
    const auth = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
    const { data: { user }, error: authError } = await auth.auth.getUser();
    if (authError || !user) return json({ error: "unauthorized" }, 401);
    const adminEmail = (Deno.env.get("NALI_ADMIN_EMAIL") ?? "").trim().toLowerCase();
    if (!adminEmail || (user.email ?? "").toLowerCase() !== adminEmail) return json({ error: "forbidden", hint: "NALI_ADMIN_EMAIL debe coincidir exactamente con el correo de la cuenta administradora." }, 403);
    const db = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
    const body = await req.json();
    if (body.action === "list") {
      const { data, error } = await db.from("plugin_developer_applications").select("*").order("created_at", { ascending: false }).limit(100);
      if (error) return json({ error: "applications_query_failed", details: error.message }, 500);
      return json({ ok: true, applications: data ?? [] });
    }
    if (body.action !== "review" || typeof body.id !== "string" || !["approved", "rejected"].includes(body.decision)) return json({ error: "invalid_request" }, 400);
    const { data: application, error: readError } = await db.from("plugin_developer_applications").select("*").eq("id", body.id).maybeSingle();
    if (readError) return json({ error: "application_read_failed", details: readError.message }, 500);
    if (!application) return json({ error: "application_not_found" }, 404);
    if (application.status !== "pending") return json({ error: "application_already_reviewed", status: application.status }, 409);
    const decision = body.decision as "approved" | "rejected", now = new Date().toISOString();
    if (decision === "approved") {
      const { data: existing, error: lookupError } = await db.from("plugin_developers").select("id").eq("user_id", application.user_id).maybeSingle();
      if (lookupError) return json({ error: "developer_lookup_failed", details: lookupError.message }, 500);
      const record: Record<string, unknown> = { user_id: application.user_id, public_name: application.public_name, status: "approved", is_verified: false, joined_at: now, updated_at: now };
      const { data: authUser } = await db.auth.admin.getUserById(application.user_id);
      const username = authUser?.user?.user_metadata?.username ?? authUser?.user?.user_metadata?.user_name ?? authUser?.user?.email?.split("@")[0];
      if (username) record.username = String(username).toLowerCase().replace(/[^a-z0-9_.]/g, "").slice(0, 30) || null;
      const write = existing
        ? await db.from("plugin_developers").update(record).eq("id", existing.id)
        : await db.from("plugin_developers").insert(record);
      if (write.error) return json({ error: "developer_record_provision_failed", details: write.error.message }, 500);
    }
    const { data: updated, error: updateError } = await db.from("plugin_developer_applications").update({ status: decision, rejection_reason: decision === "rejected" ? (String(body.reason ?? "").slice(0, 1000) || null) : null, reviewed_by: user.id, reviewed_at: now, updated_at: now }).eq("id", body.id).eq("status", "pending").select("id,status").maybeSingle();
    if (updateError) return json({ error: "application_update_failed", details: updateError.message }, 500);
    if (!updated) return json({ error: "application_already_reviewed" }, 409);
    const subject = decision === "approved" ? "Tu solicitud de desarrollador fue aprobada · Nali" : "Actualización de tu solicitud de desarrollador · Nali";
    const message = decision === "approved" ? "¡Tu solicitud fue aprobada! Ya puedes acceder al Developer Center y comenzar a crear plugins para Nali." : `Tu solicitud no fue aprobada en esta ocasión.${body.reason ? ` Motivo: ${String(body.reason).slice(0, 1000)}` : " Puedes volver a solicitarlo después de revisar los requisitos."}`;
    const key = Deno.env.get("RESEND_API_KEY"), from = Deno.env.get("NALI_EMAIL_FROM");
    const emailResults: Record<string, unknown> = { configured: Boolean(key && from), applicant_sent: false, admin_sent: false };
    if (key && from) {
      if (application.email) { try { emailResults.applicant_sent = await sendEmail(key, from, application.email, subject, `<main style="font-family:Arial;background:#101014;color:#fff;padding:28px"><h2>${esc(subject)}</h2><p>${esc(message)}</p><p style="color:#aaa">Nali Developer Program</p></main>`); } catch (e) { emailResults.applicant_error = String(e).slice(0, 350); } }
      try { emailResults.admin_sent = await sendEmail(key, from, adminEmail, `Nali · Solicitud ${decision === "approved" ? "aprobada" : "rechazada"}`, `<h2>Revisión completada</h2><p>Solicitud: ${esc(application.public_name)}</p><p>Correo solicitante: ${esc(application.email)}</p><p>Estado: ${esc(decision)}</p><p>ID: ${esc(application.id)}</p>`); } catch (e) { emailResults.admin_error = String(e).slice(0, 350); }
    } else emailResults.missing_secrets = [!key && "RESEND_API_KEY", !from && "NALI_EMAIL_FROM"].filter(Boolean);
    const { error: notificationError } = await db.from("app_notifications").insert({ user_id: application.user_id, title: subject, body: message, type: "developer_application", data: { application_id: application.id, status: decision } });
    return json({ ok: true, status: decision, email: emailResults, in_app_notification: !notificationError, notification_error: notificationError?.message ?? null });
  } catch (error) { console.error("developer_review_error", String(error)); return json({ error: "developer_review_failed", details: String(error).slice(0, 400) }, 500); }
});

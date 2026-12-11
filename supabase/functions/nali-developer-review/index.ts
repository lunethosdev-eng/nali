import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const esc = (s: string) => s.replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const authHeader = req.headers.get("Authorization"); if (!authHeader) return json({ error: "unauthorized" }, 401);
  const url = Deno.env.get("SUPABASE_URL") ?? "", anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "", serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!url || !anon || !serviceKey) return json({ error: "server_configuration_missing" }, 503);
  const auth = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: { user }, error: authError } = await auth.auth.getUser(); if (authError || !user) return json({ error: "unauthorized" }, 401);
  const adminEmail = (Deno.env.get("NALI_ADMIN_EMAIL") ?? "lunethos.dev@gmail.com").toLowerCase();
  if ((user.email ?? "").toLowerCase() !== adminEmail) return json({ error: "forbidden" }, 403);
  const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const body = await req.json();
    if (body.action === "list") {
      const { data, error } = await db.from("plugin_developer_applications").select("*").order("created_at", { ascending: false }).limit(100);
      if (error) throw error; return json({ ok: true, applications: data ?? [] });
    }
    if (body.action !== "review" || typeof body.id !== "string" || !["approved", "rejected"].includes(body.decision)) return json({ error: "invalid_request" }, 400);
    const { data: application, error: readError } = await db.from("plugin_developer_applications").select("*").eq("id", body.id).maybeSingle();
    if (readError) throw readError; if (!application) return json({ error: "application_not_found" }, 404);
    if (application.status !== "pending") return json({ error: "application_already_reviewed", status: application.status }, 409);
    const decision = body.decision as "approved" | "rejected", now = new Date().toISOString();
    const { error: updateError } = await db.from("plugin_developer_applications").update({ status: decision, rejection_reason: decision === "rejected" ? String(body.reason ?? "").slice(0, 1000) || null : null, reviewed_by: user.id, reviewed_at: now, updated_at: now }).eq("id", body.id).eq("status", "pending");
    if (updateError) throw updateError;
    if (decision === "approved") {
      const { data: existing, error: findError } = await db.from("plugin_developers").select("id").eq("user_id", application.user_id).maybeSingle();
      if (findError) throw findError;
      if (existing) { const { error } = await db.from("plugin_developers").update({ public_name: application.public_name, status: "approved", updated_at: now }).eq("id", existing.id); if (error) throw error; }
      else { const { error } = await db.from("plugin_developers").insert({ user_id: application.user_id, public_name: application.public_name, status: "approved", is_verified: false, joined_at: now }); if (error) throw error; }
    }
    let emailSent = false; const key = Deno.env.get("RESEND_API_KEY"), from = Deno.env.get("NALI_EMAIL_FROM");
    if (key && from && application.email) {
      const subject = decision === "approved" ? "Tu solicitud de desarrollador fue aprobada · Nali" : "Actualización de tu solicitud de desarrollador · Nali";
      const message = decision === "approved" ? "¡Tu solicitud fue aprobada! Ya puedes acceder al Developer Center y comenzar a crear plugins para Nali." : `Tu solicitud no fue aprobada en esta ocasión.${body.reason ? ` Motivo: ${String(body.reason).slice(0, 1000)}` : " Puedes volver a solicitarlo después de revisar los requisitos."}`;
      try { const response = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" }, body: JSON.stringify({ from, to: [application.email], subject, html: `<div style="font-family:Arial,sans-serif;background:#101014;color:#fff;padding:28px;border-radius:16px"><h2>${esc(subject)}</h2><p>${esc(message)}</p><p style="color:#999">Nali Developer Program</p></div>` }) }); emailSent = response.ok; } catch { emailSent = false; }
    }
    return json({ ok: true, status: decision, email_sent: emailSent, email_configured: Boolean(key && from) });
  } catch (error) { return json({ error: String(error).slice(0, 500) }, 500); }
});

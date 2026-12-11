// Accept developer applications even before full SQL migration is applied.
// - Verifies JWT
// - Tries insert into plugin_developer_applications (service role)
// - Always attempts admin email via Resend when configured

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const ADMIN_EMAIL = Deno.env.get("NALI_ADMIN_EMAIL") ?? "lunethos.dev@gmail.com";

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Unauthorized" }, 401);

    const supabaseUser = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: authHeader } } },
    );
    const { data: { user }, error: userError } = await supabaseUser.auth.getUser();
    if (userError || !user) return json({ error: "Unauthorized" }, 401);

    const body = await req.json();
    const publicName = String(body.public_name ?? "").trim();
    const email = String(body.email ?? "").trim();
    const intent = String(body.intent ?? "").trim();
    const previousExperience = body.previous_experience != null
      ? String(body.previous_experience)
      : null;

    if (!publicName || !email || !intent) {
      return json({ error: "Nombre público, correo e intención son obligatorios." }, 400);
    }
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return json({ error: "El correo electrónico no tiene un formato válido." }, 400);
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

    let stored = false;
    let storeError: string | null = null;
    try {
      const { data: existing, error: lookupError } = await admin
        .from("plugin_developer_applications")
        .select("id")
        .eq("user_id", user.id)
        .eq("status", "pending")
        .maybeSingle();
      if (lookupError) throw lookupError;
      if (existing) {
        stored = true; // Existing pending application is already registered.
      } else {
        const { error } = await admin.from("plugin_developer_applications").insert({
          user_id: user.id,
          public_name: publicName,
          email,
          intent,
          previous_experience: previousExperience,
          status: "pending",
          created_at: new Date().toISOString(),
        });
        if (error) storeError = error.message;
        else stored = true;
      }
    } catch (e) {
      storeError = String(e);
    }

    // Email admin (best effort)
    let emailed = false;
    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (resendKey) {
      const fromAddress = Deno.env.get("NALI_EMAIL_FROM");
      if (!fromAddress) { /* database registration remains successful; email is reported as unavailable */ }
      const html = `
        <h2>Nueva solicitud de desarrollador</h2>
        <p><strong>Nombre:</strong> ${escapeHtml(publicName)}</p>
        <p><strong>Email:</strong> ${escapeHtml(email)}</p>
        <p><strong>User ID:</strong> ${escapeHtml(user.id)}</p>
        <p><strong>Intent:</strong> ${escapeHtml(intent)}</p>
        <p><strong>Experiencia:</strong> ${escapeHtml(previousExperience ?? "—")}</p>
        <p><strong>Guardado en DB:</strong> ${stored ? "sí" : `no (${escapeHtml(storeError ?? "unknown")})`}</p>
        <p style="color:#666;font-size:12px;">Nali Developer Program · ${new Date().toISOString()}</p>
      `;
      try {
        if (!fromAddress) throw new Error("NALI_EMAIL_FROM not configured");
        const res = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: {
            Authorization: `Bearer ${resendKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            from: fromAddress,
            to: [ADMIN_EMAIL],
            subject: `Solicitud desarrollador: ${publicName}`,
            html,
          }),
        });
        emailed = res.ok;
      } catch {
        emailed = false;
      }
    }

    if (stored || emailed) {
      return json({
        ok: true,
        stored,
        emailed,
        message: stored
          ? "Solicitud registrada"
          : "Solicitud enviada por correo al administrador (tabla aún no disponible)",
      });
    }

    return json({
      error:
        "No se pudo guardar ni notificar. Aplica la migración SQL y configura RESEND_API_KEY, o revisa SERVICE_ROLE.",
      store_error: storeError,
    }, 500);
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
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

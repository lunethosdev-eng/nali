import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), {
  status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
});

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return json({ error: "unauthorized" }, 401);
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!url || !anon || !service) return json({ error: "server_configuration_missing" }, 503);
    const userClient = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
    const { data: { user }, error: authError } = await userClient.auth.getUser();
    if (authError || !user) return json({ error: "unauthorized" }, 401);
    const adminEmail = (Deno.env.get("NALI_ADMIN_EMAIL") ?? "").trim().toLowerCase();
    if (!adminEmail || (user.email ?? "").toLowerCase() !== adminEmail) return json({ error: "forbidden" }, 403);
    const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
    const body = await req.json();

    if (body.action === "list") {
      const { data: versions, error } = await admin.from("plugin_versions")
        .select("id,plugin_id,version,status,risk_level,requires_human_review,created_at,changelog,sha256,package_size_bytes")
        .eq("status", "pending_human_review").order("created_at", { ascending: true }).limit(100);
      if (error) return json({ error: "review_queue_failed", details: error.message }, 500);
      const queue = [];
      for (const version of versions ?? []) {
        const { data: plugin } = await admin.from("plugins").select("id,name,description,developer_id").eq("id", version.plugin_id).maybeSingle();
        const { data: developer } = plugin?.developer_id
          ? await admin.from("plugin_developers").select("user_id,public_name").eq("id", plugin.developer_id).maybeSingle()
          : { data: null };
        const { data: scan } = await admin.from("plugin_security_scans").select("confidence,findings,recommendations,model_used,scanned_at")
          .eq("plugin_version_id", version.id).order("scanned_at", { ascending: false }).limit(1).maybeSingle();
        queue.push({ ...version, plugin_name: plugin?.name ?? version.plugin_id, plugin_description: plugin?.description ?? "", developer_name: developer?.public_name ?? "Desarrollador", developer_user_id: developer?.user_id ?? null, scan: scan ?? null });
      }
      return json({ ok: true, queue });
    }

    if (body.action === "review") {
      const versionId = String(body.version_id ?? "");
      const decision = String(body.decision ?? "");
      const reason = String(body.reason ?? "").trim().slice(0, 1000);
      if (!versionId || !["approved", "rejected"].includes(decision)) return json({ error: "invalid_request" }, 400);
      const { data: version, error: versionError } = await admin.from("plugin_versions")
        .select("id,plugin_id,status,version").eq("id", versionId).maybeSingle();
      if (versionError) return json({ error: "version_lookup_failed", details: versionError.message }, 500);
      if (!version) return json({ error: "version_not_found" }, 404);
      if (version.status !== "pending_human_review") return json({ error: "version_already_reviewed", status: version.status }, 409);
      const { data: plugin } = await admin.from("plugins").select("id,name,developer_id").eq("id", version.plugin_id).maybeSingle();
      const { data: developer } = plugin?.developer_id
        ? await admin.from("plugin_developers").select("user_id").eq("id", plugin.developer_id).maybeSingle()
        : { data: null };
      const now = new Date().toISOString();
      const { error: updateVersionError } = await admin.from("plugin_versions").update({ status: decision, requires_human_review: false }).eq("id", versionId);
      if (updateVersionError) return json({ error: "version_update_failed", details: updateVersionError.message }, 500);
      const { data: previouslyPublished } = await admin.from("plugin_versions").select("id")
        .eq("plugin_id", version.plugin_id).eq("status", "published").limit(1).maybeSingle();
      const pluginStatus = previouslyPublished ? "published" : decision;
      const { error: updatePluginError } = await admin.from("plugins").update({ status: pluginStatus, updated_at: now }).eq("id", version.plugin_id);
      if (updatePluginError) return json({ error: "plugin_update_failed", details: updatePluginError.message }, 500);
      if (developer?.user_id) {
        const title = decision === "approved" ? "Tu plugin fue aprobado · Nali" : "Tu plugin necesita cambios · Nali";
        const message = decision === "approved"
          ? `La versión ${version.version} de ${plugin?.name ?? version.plugin_id} fue aprobada. Ya puedes publicarla desde Developer Center.`
          : `La versión ${version.version} de ${plugin?.name ?? version.plugin_id} fue rechazada. ${reason}`;
        await admin.from("app_notifications").insert({ user_id: developer.user_id, title, body: message, type: "plugin_review", data: { plugin_id: version.plugin_id, version_id: versionId, status: decision, reason } });
      }
      return json({ ok: true, status: decision, plugin_id: version.plugin_id, version_id: versionId });
    }
    return json({ error: "invalid_action" }, 400);
  } catch (error) {
    console.error("nali_plugin_review_error", String(error));
    return json({ error: "plugin_review_failed", details: String(error).slice(0, 400) }, 500);
  }
});

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
type RiskLevel = "low" | "moderate" | "high" | "critical";
interface AnalyzeRequest {
  plugin_id: string;
  version_id?: string;
  manifest?: Record<string, unknown>;
  package_meta?: { sha256?: string; size_bytes?: number; file_count?: number };
  permissions?: string[];
  capabilities?: string[];
}
const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), {
  status, headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
});

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return json({ error: "unauthorized" }, 401);
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anonKey || !serviceKey) return json({ error: "server_configuration_missing" }, 503);

    const userClient = createClient(url, anonKey, { global: { headers: { Authorization: authorization } } });
    const { data: { user }, error: authError } = await userClient.auth.getUser();
    if (authError || !user) return json({ error: "unauthorized" }, 401);
    const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const body = await req.json() as AnalyzeRequest;
    if (!body.plugin_id || !body.version_id) return json({ error: "plugin_id_and_version_id_required" }, 400);

    const findings: string[] = [];
    let technicalBlocked = false;
    let packageVerified = false;
    let actualPackageSize = 0;

    // Confirm ownership and approved developer status before using the service role.
    const { data: plugin, error: pluginError } = await admin.from("plugins")
      .select("id,developer_id,manifest").eq("id", body.plugin_id).maybeSingle();
    if (pluginError) return json({ error: "plugin_lookup_failed" }, 500);
    if (!plugin) return json({ error: "plugin_not_found" }, 404);
    const { data: developer } = await admin.from("plugin_developers")
      .select("id,user_id,status").eq("id", plugin.developer_id).maybeSingle();
    if (!developer || developer.user_id !== user.id || developer.status !== "approved") {
      return json({ error: "forbidden_plugin_owner" }, 403);
    }

    // Verify the private ZIP path, its real size, ZIP signature and SHA-256.
    if (plugin) {
      const { data: version, error: versionError } = await admin.from("plugin_versions")
        .select("id,plugin_id,package_url,sha256,package_size_bytes")
        .eq("id", body.version_id).eq("plugin_id", body.plugin_id).maybeSingle();
      if (versionError || !version?.package_url) {
        findings.push("La versión no tiene un paquete privado asociado.");
        technicalBlocked = true;
      } else {
        const expectedPrefix = `${plugin.developer_id}/${body.plugin_id}/`;
        if (!String(version.package_url).startsWith(expectedPrefix)) {
          findings.push("La ruta del paquete no corresponde al desarrollador propietario.");
          technicalBlocked = true;
        } else {
          const { data: blob, error: downloadError } = await admin.storage.from("plugin-packages").download(String(version.package_url));
          if (downloadError || !blob) {
            findings.push("No se pudo descargar el paquete privado para verificar su integridad.");
            technicalBlocked = true;
          } else {
            const bytes = new Uint8Array(await blob.arrayBuffer());
            actualPackageSize = bytes.byteLength;
            if (actualPackageSize === 0 || actualPackageSize > 25 * 1024 * 1024) {
              findings.push("El paquete está vacío o supera el límite de 25 MB.");
              technicalBlocked = true;
            }
            const zipSignature = bytes.length >= 4 && bytes[0] === 0x50 && bytes[1] === 0x4b &&
              (bytes[2] === 0x03 || bytes[2] === 0x05 || bytes[2] === 0x07);
            if (!zipSignature) {
              findings.push("El archivo no tiene una firma ZIP válida.");
              technicalBlocked = true;
            }
            const digest = await crypto.subtle.digest("SHA-256", bytes);
            const actualHash = Array.from(new Uint8Array(digest)).map((v) => v.toString(16).padStart(2, "0")).join("");
            if (!version.sha256 || actualHash !== version.sha256 || (body.package_meta?.sha256 && actualHash !== body.package_meta.sha256)) {
              findings.push("El SHA-256 no coincide con los metadatos registrados.");
              technicalBlocked = true;
            }
            if (Number(version.package_size_bytes ?? 0) !== actualPackageSize ||
                (body.package_meta?.size_bytes && body.package_meta.size_bytes !== actualPackageSize)) {
              findings.push("El tamaño real no coincide con el tamaño registrado.");
              technicalBlocked = true;
            }
            packageVerified = zipSignature && actualPackageSize > 0 && actualPackageSize <= 25 * 1024 * 1024 &&
              actualHash === version.sha256 && (!body.package_meta?.sha256 || actualHash === body.package_meta.sha256);
          }
        }
      }
    }

    const allowedCapabilities = new Set([
      "ui.theme", "ui.home_widgets", "ui.icons", "audio.visualizer", "player.extension",
      "lyrics.provider", "music.provider", "social", "utility", "notifications", "limited.storage", "network",
    ]);
    const capabilities = body.capabilities ?? [];
    for (const capability of capabilities) {
      if (!allowedCapabilities.has(capability)) {
        findings.push(`Capability no permitida: ${capability}`);
        technicalBlocked = true;
      }
    }
    const dangerousPermissions = ["passwords", "supabase_keys", "session", "private_files", "full_storage"];
    const permissions = body.permissions ?? [];
    for (const permission of permissions) {
      if (dangerousPermissions.some((term) => permission.toLowerCase().includes(term))) {
        findings.push(`Permiso peligroso detectado: ${permission}`);
        technicalBlocked = true;
      }
    }
    if (body.package_meta?.size_bytes && body.package_meta.size_bytes > 25 * 1024 * 1024) {
      findings.push("El paquete supera el límite de 25 MB.");
      technicalBlocked = true;
    }
    if (body.package_meta?.file_count && body.package_meta.file_count > 256) {
      findings.push("Demasiados archivos declarados en el ZIP (>256).");
      technicalBlocked = true;
    }
    if (body.manifest?.id && body.manifest.id !== body.plugin_id) {
      findings.push("El ID del manifiesto no coincide con el ID del plugin.");
      technicalBlocked = true;
    }
    if (!body.manifest?.name || !body.manifest?.version) {
      findings.push("El manifiesto necesita nombre y versión.");
      technicalBlocked = true;
    }

    let aiRisk: RiskLevel = "moderate";
    let confidence = 0.5;
    let aiFindings: string[] = [];
    let recommendations: string[] = [];
    let requiresHuman = false;
    let modelUsed = "none";
    let providerUsed = "none";
    const groqKey = Deno.env.get("GROQ_API_KEY");
    const openrouterKey = Deno.env.get("OPENROUTER_API_KEY");
    const systemPrompt = `Eres Nali Guardian. Analizas manifiestos y metadatos de plugins declarativos; nunca se ejecuta código comunitario arbitrario. Responde SOLO JSON con risk_level (low|moderate|high|critical), confidence (0..1), findings (string[]), recommendations (string[]), requires_human_review (boolean), summary. No inventes hallazgos. Si faltan datos o no estás seguro, requiere revisión humana.`;
    const userPrompt = JSON.stringify({ plugin_id: body.plugin_id, manifest: body.manifest ?? {}, permissions, capabilities, package_meta: { ...body.package_meta, actual_size_bytes: actualPackageSize, package_verified: packageVerified }, technical_findings: findings }, null, 2);

    async function callProvider(baseUrl: string, key: string, model: string): Promise<string | null> {
      try {
        const response = await fetch(`${baseUrl}/chat/completions`, {
          method: "POST",
          headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json", "HTTP-Referer": "https://nali.app", "X-Title": "Nali Guardian" },
          body: JSON.stringify({ model, messages: [{ role: "system", content: systemPrompt }, { role: "user", content: userPrompt }], temperature: 0.1, max_tokens: 1200, response_format: { type: "json_object" } }),
          signal: AbortSignal.timeout(20_000),
        });
        if (!response.ok) { await response.body?.cancel(); return null; }
        const data = await response.json();
        return data?.choices?.[0]?.message?.content ?? null;
      } catch { return null; }
    }

    let aiRaw: string | null = null;
    if (groqKey) for (const model of ["llama-3.3-70b-versatile", "llama-3.1-70b-versatile"]) {
      aiRaw = await callProvider("https://api.groq.com/openai/v1", groqKey, model);
      if (aiRaw) { modelUsed = model; providerUsed = "groq"; break; }
    }
    if (!aiRaw && openrouterKey) for (const model of ["meta-llama/llama-3.3-70b-instruct", "google/gemini-flash-1.5", "openai/gpt-4o-mini"]) {
      aiRaw = await callProvider("https://openrouter.ai/api/v1", openrouterKey, model);
      if (aiRaw) { modelUsed = model; providerUsed = "openrouter"; break; }
    }
    if (aiRaw) {
      try {
        const parsed = JSON.parse(aiRaw);
        aiRisk = (["low", "moderate", "high", "critical"].includes(parsed.risk_level) ? parsed.risk_level : "moderate") as RiskLevel;
        confidence = typeof parsed.confidence === "number" ? Math.max(0, Math.min(1, parsed.confidence)) : 0.5;
        aiFindings = Array.isArray(parsed.findings) ? parsed.findings.map(String) : [];
        recommendations = Array.isArray(parsed.recommendations) ? parsed.recommendations.map(String) : [];
        requiresHuman = Boolean(parsed.requires_human_review);
      } catch { requiresHuman = true; aiFindings.push("No se pudo interpretar la respuesta de la IA."); }
    } else {
      requiresHuman = true;
      aiFindings.push("No hubo proveedor de IA disponible; se requiere revisión humana.");
    }
    if (technicalBlocked) { aiRisk = "critical"; requiresHuman = true; }
    if (aiRisk === "critical" || aiRisk === "high" || confidence < 0.55) requiresHuman = true;

    const allFindings = [...findings, ...aiFindings];
    const newStatus = technicalBlocked || aiRisk === "critical" ? "rejected" : requiresHuman ? "pending_human_review" : "approved";
    await admin.from("plugin_security_scans").insert({
      plugin_version_id: body.version_id, risk_level: aiRisk, confidence, findings: allFindings,
      recommendations, requires_human_review: requiresHuman, model_used: `${providerUsed}:${modelUsed}`, scanned_at: new Date().toISOString(),
    });
    await admin.from("plugin_versions").update({ status: newStatus, risk_level: aiRisk, requires_human_review: requiresHuman }).eq("id", body.version_id).eq("plugin_id", body.plugin_id);
    const { data: previouslyPublished } = await admin.from("plugin_versions").select("id")
      .eq("plugin_id", body.plugin_id).eq("status", "published").limit(1).maybeSingle();
    const pluginStatus = previouslyPublished ? "published" : newStatus;
    await admin.from("plugins").update({ status: pluginStatus, updated_at: new Date().toISOString() }).eq("id", body.plugin_id);

    if (requiresHuman) {
      try {
        await fetch(`${url}/functions/v1/nali-send-admin-notification`, {
          method: "POST", headers: { Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" },
          body: JSON.stringify({ type: "plugin_needs_review", plugin_id: body.plugin_id, version_id: body.version_id, risk_level: aiRisk, findings: allFindings.slice(0, 8), summary: `Plugin ${body.plugin_id} requiere revisión humana (riesgo: ${aiRisk})` }),
        });
      } catch { /* notification failure is non-fatal */ }
    }
    return json({ risk_level: aiRisk, confidence, findings: allFindings, recommendations, requires_human_review: requiresHuman, technical_blocked: technicalBlocked, package_verified: packageVerified, package_size_bytes: actualPackageSize, provider: providerUsed, model: modelUsed, status: newStatus, auto_approvable: !requiresHuman && !technicalBlocked && (aiRisk === "low" || aiRisk === "moderate") });
  } catch (error) {
    console.error("nali_guardian_error", String(error));
    return json({ error: "guardian_analysis_failed", details: String(error).slice(0, 400) }, 500);
  }
});

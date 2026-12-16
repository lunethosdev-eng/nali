import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (v: unknown, status = 200) => new Response(JSON.stringify(v), { status, headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" } });
type ProviderName = "groq" | "openrouter" | "gemini";
const DEFAULT_MODELS: Record<ProviderName, string[]> = {
  groq: ["llama-3.3-70b-versatile", "llama-3.1-8b-instant"],
  openrouter: ["openai/gpt-4o-mini", "meta-llama/llama-3.3-70b-instruct"],
  gemini: ["gemini-3.5-flash-lite"],
};
const ENDPOINTS: Record<ProviderName, string> = {
  groq: "https://api.groq.com/openai/v1/chat/completions",
  openrouter: "https://openrouter.ai/api/v1/chat/completions",
  gemini: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
};
const SECRET_NAMES: Record<ProviderName, string> = { groq: "GROQ_API_KEY", openrouter: "OPENROUTER_API_KEY", gemini: "GEMINI_API_KEY" };
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return json({ error: "unauthorized" }, 401);
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    if (!url || !anon) return json({ error: "supabase_configuration_missing" }, 503);
    const authClient = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
    const { data: { user }, error: authError } = await authClient.auth.getUser();
    if (authError || !user) return json({ error: "unauthorized" }, 401);
    const body = await req.json();
    if (!Array.isArray(body.messages) || body.messages.length === 0) return json({ error: "messages_required" }, 400);
    if (body.messages.length > 30) return json({ error: "too_many_messages" }, 413);
    // Multimodal requests must stay on Gemini. Never forward an image payload to
    // text-only fallback providers when Gemini is unavailable or rejects a key.
    const hasImageInput = body.messages.some((message: any) =>
      Array.isArray(message?.content) && message.content.some((part: any) =>
        part?.type === "image_url" || part?.type === "input_image" || part?.inline_data || part?.inlineData
      )
    );
    if (hasImageInput && body.force_provider && String(body.force_provider).toLowerCase() !== "gemini") {
      return json({ error: "image_requests_require_gemini", code: "MULTIMODAL_PROVIDER_REQUIRED", hint: "Selecciona Gemini para analizar imágenes." }, 400);
    }

    // Provider keys are ONLY read from Edge Function secrets, never from client payloads or public tables.
    const definitions: Record<ProviderName, { key: string | undefined; models: string[]; enabled: boolean; primary: boolean; profiles: Record<string, string[]> }> = {
      groq: { key: Deno.env.get("GROQ_API_KEY")?.trim(), models: DEFAULT_MODELS.groq, enabled: true, primary: false, profiles: {} },
      openrouter: { key: Deno.env.get("OPENROUTER_API_KEY")?.trim(), models: DEFAULT_MODELS.openrouter, enabled: true, primary: false, profiles: {} },
      gemini: { key: Deno.env.get("GEMINI_API_KEY")?.trim(), models: DEFAULT_MODELS.gemini, enabled: true, primary: false, profiles: {} },
    };
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (serviceKey) {
      const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
      const { data: rows, error } = await admin.from("ai_provider_settings").select("provider_name,is_enabled,is_primary,available_models,operation_profiles");
      if (!error && rows?.length) {
        for (const row of rows) {
          const name = String(row.provider_name).toLowerCase() as ProviderName;
          if (!(name in definitions)) continue;
          definitions[name].enabled = row.is_enabled !== false;
          definitions[name].primary = row.is_primary === true;
          if (Array.isArray(row.available_models) && row.available_models.length) {
            const configuredModels = row.available_models.map((x: unknown) => String(x)).filter(Boolean);
            definitions[name].models = (name === "gemini"
              ? configuredModels.map((model) => model === "gemini-2.5-flash" ? "gemini-3.5-flash-lite" : model)
              : configuredModels).filter((model, index, all) => all.indexOf(model) === index).slice(0, 8);
          }
          if (row.operation_profiles && typeof row.operation_profiles === "object" && !Array.isArray(row.operation_profiles)) {
            for (const [profileName, models] of Object.entries(row.operation_profiles as Record<string, unknown>)) {
              if (Array.isArray(models)) {
                definitions[name].profiles[profileName.toLowerCase()] = models.map((x) => String(x)).map((model) =>
                  name === "gemini" && model === "gemini-2.5-flash" ? "gemini-3.5-flash-lite" : model
                ).filter(Boolean).slice(0, 8);
              }
            }
          }
        }
      } else if (error) console.warn("ai_provider_settings_read_failed", error.message);
    }
    const requested = String(body.force_provider ?? "").toLowerCase() as ProviderName;
    const profileName = String(body.profile ?? "balanced").toLowerCase();
    for (const provider of ["groq", "openrouter", "gemini"] as ProviderName[]) {
      const profileModels = definitions[provider].profiles[profileName];
      if (profileModels?.length) definitions[provider].models = profileModels;
    }
    const order: ProviderName[] = ["groq", "openrouter", "gemini"];
    order.sort((a, b) => Number(definitions[b].primary) - Number(definitions[a].primary));
    if (["groq", "openrouter", "gemini"].includes(requested)) order.splice(0, order.length, requested, ...order.filter(x => x !== requested));
    const active = order.filter(name => definitions[name].enabled && definitions[name].key && (!hasImageInput || name === "gemini"));
    const missing = order.filter(name => definitions[name].enabled && !definitions[name].key).map(name => SECRET_NAMES[name]);
    if (!active.length) return json({
      error: hasImageInput ? "Gemini no está disponible para analizar esta imagen" : "No AI provider available",
      code: hasImageInput ? "GEMINI_MULTIMODAL_UNAVAILABLE" : "AI_PROVIDER_SECRETS_MISSING",
      missing_secrets: hasImageInput ? (missing.includes("GEMINI_API_KEY") ? ["GEMINI_API_KEY"] : []) : missing,
      hint: hasImageInput
        ? "Configura GEMINI_API_KEY en Supabase → Edge Function Secrets y comprueba que Gemini esté habilitado. La imagen no se enviará a proveedores alternativos."
        : "Añade al menos una clave como secreto de Edge Functions en Supabase.",
    }, 503);

    const failures: Array<{ provider: string; model: string; status?: number; message: string; retryable?: boolean }> = [];
    for (const provider of active) {
      for (const model of definitions[provider].models) {
        try {
          const response = await fetch(ENDPOINTS[provider], {
            method: "POST",
            headers: { Authorization: `Bearer ${definitions[provider].key}`, "Content-Type": "application/json", ...(provider === "openrouter" ? { "HTTP-Referer": "https://nali.app", "X-Title": "Nali" } : {}) },
            body: JSON.stringify({ model, messages: body.messages, temperature: Math.max(0, Math.min(Number(body.temperature ?? 0.35), 1.5)), max_tokens: Math.max(64, Math.min(Number(body.max_tokens ?? 1200), 4096)) }),
            signal: AbortSignal.timeout(25000),
          });
          const raw = await response.text();
          let data: any; try { data = JSON.parse(raw); } catch { data = { error: raw.slice(0, 240) }; }
          if (!response.ok) {
            const message = typeof data.error === "string" ? data.error : JSON.stringify(data.error ?? data).slice(0, 240);
            const retryable = response.status === 408 || response.status === 409 || response.status === 425 || response.status === 429 || response.status >= 500;
            failures.push({ provider, model, status: response.status, message, retryable });
            console.warn("ai_provider_rejected", provider, model, response.status, message);
            // Credentials/permissions are provider-wide; don't waste requests on other models.
            if (response.status === 401 || response.status === 403) break;
            // A model can be retired or unavailable to this account; try the next configured model.
            continue;
          }
          if (!Array.isArray(data.choices) || !data.choices.length) { failures.push({ provider, model, message: "empty_choices" }); continue; }
          if (serviceKey) {
            const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
            await admin.from("ai_usage_logs").insert({ user_id: user.id, operation: String(body.operation ?? "chat"), provider, model, tokens_in: data.usage?.prompt_tokens ?? 0, tokens_out: data.usage?.completion_tokens ?? 0, success: true }).then(() => {}).catch(() => {});
          }
          return json({ provider, model, profile: body.profile ?? "balanced", choices: data.choices, usage: data.usage ?? {} });
        } catch (error) { failures.push({ provider, model, message: String(error).slice(0, 220) }); }
      }
    }
    if (serviceKey) {
      const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
      await admin.from("ai_usage_logs").insert({ user_id: user.id, operation: String(body.operation ?? "chat"), success: false }).then(() => {}).catch(() => {});
    }
    const authRejected = failures.some((failure) => failure.status === 401 || failure.status === 403);
    return json({
      error: authRejected ? "Uno o más proveedores rechazaron la autenticación" : "No AI provider available",
      code: authRejected ? "AI_PROVIDER_AUTH_FAILED" : "AI_PROVIDER_REQUEST_FAILED",
      configured_providers: active, missing_secrets: missing, attempted_profile: profileName,
      failures: failures.slice(0, 18),
      hint: authRejected
        ? "Actualiza la clave del proveedor indicado en Supabase Edge Function Secrets. No envíes la clave desde el cliente."
        : "Revisa el estado HTTP y el mensaje de cada modelo en failures; el router intentó los proveedores habilitados.",
    }, 503);
  } catch (error) { console.error("nali_ai_router_error", String(error)); return json({ error: "AI router internal error", details: String(error).slice(0, 300) }, 500); }
});

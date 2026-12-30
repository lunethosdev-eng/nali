import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), {
  status,
  headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "private, max-age=30" },
});

type GifResult = { id: string; title: string; preview_url: string; gif_url: string; width: number; height: number; provider: "giphy" };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return json({ error: "unauthorized" }, 401);
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    if (!supabaseUrl || !anonKey) return json({ error: "supabase_configuration_missing" }, 503);
    const auth = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authorization } } });
    const { data: { user }, error: authError } = await auth.auth.getUser();
    if (authError || !user) return json({ error: "unauthorized" }, 401);

    const payload = await req.json().catch(() => ({}));
    const query = String(payload.query ?? "").trim().replace(/[\u0000-\u001f]/g, "").slice(0, 80);
    if (!query) return json({ error: "query_required" }, 400);
    const limit = Math.max(1, Math.min(24, Number(payload.limit) || 18));
    const rating = ["g", "pg", "pg-13"].includes(String(payload.rating)) ? String(payload.rating) : "pg-13";

    // Both keys belong in Supabase Edge Function Secrets. Never accept API keys from clients.
    const keys = [
      Deno.env.get("GIPHY_API_KEY_PRIMARY")?.trim(),
      Deno.env.get("GIPHY_API_KEY_BACKUP")?.trim(),
    ].filter((key, index, all): key is string => Boolean(key) && all.indexOf(key) === index);
    if (!keys.length) return json({ error: "giphy_keys_missing", hint: "Configura GIPHY_API_KEY_PRIMARY y GIPHY_API_KEY_BACKUP en Supabase → Edge Function Secrets." }, 503);

    const failures: Array<{ slot: string; status?: number }> = [];
    for (let index = 0; index < keys.length; index++) {
      const slot = index === 0 ? "primary" : "backup";
      try {
        const endpoint = new URL(`https://api.giphy.com/v1/${payload.type === "stickers" ? "stickers" : "gifs"}/search`);
        endpoint.searchParams.set("api_key", keys[index]);
        endpoint.searchParams.set("q", query);
        endpoint.searchParams.set("limit", String(limit));
        endpoint.searchParams.set("rating", rating);
        endpoint.searchParams.set("lang", "es");
        const response = await fetch(endpoint, { headers: { "Accept": "application/json" }, signal: AbortSignal.timeout(9000) });
        if (!response.ok) {
          failures.push({ slot, status: response.status });
          if (response.status === 401 || response.status === 403 || response.status === 429 || response.status >= 500) continue;
          return json({ error: "giphy_request_failed", status: response.status }, 502);
        }
        const data = await response.json();
        const gifs: GifResult[] = (Array.isArray(data?.data) ? data.data : []).flatMap((item: any) => {
          const images = item?.images ?? {};
          const preview = images.fixed_height_small?.url ?? images.fixed_width_small?.url ?? images.preview_gif?.url;
          const original = images.original?.url ?? images.downsized_large?.url ?? images.fixed_height?.url;
          if (!item?.id || !preview || !original) return [];
          return [{
            id: String(item.id), title: String(item.title ?? "GIF de GIPHY").slice(0, 120),
            preview_url: String(preview), gif_url: String(original),
            width: Number(images.original?.width ?? images.fixed_height?.width ?? 0),
            height: Number(images.original?.height ?? images.fixed_height?.height ?? 0),
            provider: "giphy" as const,
          }];
        });
        return json({ results: gifs, provider: "giphy", key_slot: slot, fallback_used: slot === "backup", attribution: "Powered by GIPHY" });
      } catch (_) {
        failures.push({ slot });
      }
    }
    console.warn("giphy_search_failed", failures);
    return json({ error: "giphy_unavailable", hint: "GIPHY no respondió con ninguna de las dos claves." }, 502);
  } catch (error) {
    console.error("nali_giphy_search_error", error);
    return json({ error: "internal_error" }, 500);
  }
});

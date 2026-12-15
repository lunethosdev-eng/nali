  // Lyra Dynamic speech synthesis proxy.
// Fish Audio credentials remain in Supabase Edge Function Secrets.
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const VOICES: Record<string, string> = {
  "0941b46c8e654b4e8f2d67e2cad9e17b": "Hatsune Miku",
  "0118a35dcb604837abe7961a43e13ba8": "Teto",
  "7a99b10146774a3093447380613ac87f": "Iruma",
  "d140545476384b3e9385f700bc797ce5": "Raphtalia",
  "9cc3fd9eaf7b4523a46183e2a165aaf4": "Hoshino",
  "d4efcc49bf3b4e4da060b23f6d9e5a83": "Siri",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required" }, 405);

  const apiKey = Deno.env.get("FISH_AUDIO_API_KEY")?.trim();
  if (!apiKey) return json({ error: "Fish Audio is not configured. Add FISH_AUDIO_API_KEY to Supabase Edge Function Secrets." }, 503);

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ error: "Sign in required" }, 401);

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: auth } },
  });
  const { data: { user }, error: authError } = await supabase.auth.getUser();
  if (authError || !user) return json({ error: "Invalid session" }, 401);

  let body: { text?: string; voice_id?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "JSON body required" }, 400);
  }

  const text = (body.text ?? "").trim();
  const voiceId = body.voice_id ?? "d4efcc49bf3b4e4da060b23f6d9e5a83";
  if (!text) return json({ error: "Text is required" }, 400);
  if (text.length > 1400) return json({ error: "Text exceeds 1400 characters" }, 413);
  if (!Object.hasOwn(VOICES, voiceId)) return json({ error: "Unsupported voice" }, 400);

  try {
    const upstream = await fetch("https://api.fish.audio/v1/tts", {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${apiKey}`,
        "Content-Type": "application/json",
        "model": "s3-pro",
      },
      body: JSON.stringify({
        text,
        reference_id: voiceId,
        format: "mp3",
      }),
      signal: AbortSignal.timeout(55_000),
    });

    if (!upstream.ok) {
      const detail = (await upstream.text()).slice(0, 500);
      return json({
        error: upstream.status === 401 || upstream.status === 403
          ? "Fish Audio rechazó la clave o los permisos del proveedor"
          : "Fish Audio synthesis failed",
        code: upstream.status === 401 || upstream.status === 403 ? "FISH_AUDIO_AUTH_FAILED" : "FISH_AUDIO_UPSTREAM_FAILED",
        upstream_status: upstream.status,
        detail,
        hint: upstream.status === 401 || upstream.status === 403
          ? "Comprueba FISH_AUDIO_API_KEY en Supabase Edge Function Secrets."
          : "Revisa el detalle devuelto por Fish Audio y el estado de tu cuenta.",
      }, upstream.status === 402 ? 402 : 502);
    }

    const audio = await upstream.arrayBuffer();
    if (audio.byteLength === 0 || audio.byteLength > 12_000_000) {
      return json({ error: "Invalid audio response from Fish Audio" }, 502);
    }

    return new Response(audio, {
      status: 200,
      headers: {
        ...cors,
        "Content-Type": "audio/mpeg",
        "Content-Length": String(audio.byteLength),
        "Cache-Control": "no-store",
        "X-Lyra-Voice-Id": voiceId,
      },
    });
  } catch (error) {
    return json({ error: "Fish Audio request failed", detail: String(error).slice(0, 250) }, 504);
  }
});

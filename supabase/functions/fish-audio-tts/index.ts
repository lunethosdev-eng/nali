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
    const requestTts = (model: "s3-pro" | "s3-pro-free") => fetch("https://api.fish.audio/v1/tts", {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${apiKey}`,
        "Content-Type": "application/json",
        "model": model,
      },
      body: JSON.stringify({ text, reference_id: voiceId, format: "mp3" }),
      signal: AbortSignal.timeout(55_000),
    });

    // Paid S3 Pro returns HTTP 402 when the account has no API credit.
    // Fish Audio offers the same S3 model on its fair-use free tier, so
    // transparently retry there before reporting a billing failure.
    let upstream = await requestTts("s3-pro");
    let usedModel: "s3-pro" | "s3-pro-free" = "s3-pro";
    if (upstream.status === 402) {
      await upstream.body?.cancel();
      upstream = await requestTts("s3-pro-free");
      usedModel = "s3-pro-free";
    }

    if (!upstream.ok) {
      const detail = (await upstream.text()).slice(0, 700);
      const noCredit = upstream.status === 402;
      const authRejected = upstream.status === 401 || upstream.status === 403;
      return json({
        error: authRejected
          ? "Fish Audio rechazó la clave o los permisos del proveedor"
          : noCredit
            ? "Fish Audio no tiene crédito disponible y el modelo gratuito no aceptó la solicitud"
            : "Fish Audio synthesis failed",
        code: authRejected ? "FISH_AUDIO_AUTH_FAILED" : noCredit ? "FISH_AUDIO_CREDIT_REQUIRED" : "FISH_AUDIO_UPSTREAM_FAILED",
        upstream_status: upstream.status,
        attempted_models: ["s3-pro", "s3-pro-free"],
        detail,
        hint: authRejected
          ? "Comprueba FISH_AUDIO_API_KEY en Supabase Edge Function Secrets."
          : noCredit
            ? "La API agotó el crédito de S3 Pro y también rechazó el nivel gratuito. Revisa el saldo/API Billing de Fish Audio."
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
        "X-Lyra-TTS-Model": usedModel,
      },
    });
  } catch (error) {
    return json({ error: "Fish Audio request failed", detail: String(error).slice(0, 250) }, 504);
  }
});

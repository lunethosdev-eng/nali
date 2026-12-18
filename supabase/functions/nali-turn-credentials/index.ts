import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function safeId(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const cleaned = value.replace(/[^A-Za-z0-9_-]/g, "").slice(0, 64);
  return cleaned.length ? cleaned : undefined;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const authHeader = request.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) return json({ error: "unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const turnixToken = Deno.env.get("TURNIX_API_TOKEN");
  if (!supabaseUrl || !anonKey || !turnixToken) {
    console.error("nali-turn-credentials: missing required server environment variables");
    return json({ error: "turn_service_not_configured" }, 503);
  }

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user }, error: authError } = await supabase.auth.getUser();
  if (authError || !user) return json({ error: "unauthorized" }, 401);

  let input: Record<string, unknown> = {};
  try {
    const raw = await request.json();
    if (raw && typeof raw === "object" && !Array.isArray(raw)) input = raw;
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const room = safeId(input.room);
  if (!room) return json({ error: "call_id_required" }, 400);

  // A valid Supabase session is not enough: TURN credentials are issued only
  // for an existing 1:1 call and only to one of its two participants.
  const { data: call, error: callError } = await supabase
    .from("private_calls")
    .select("caller_id,callee_id,status")
    .eq("id", room)
    .maybeSingle();
  if (callError || !call || !["ringing", "accepted"].includes(call.status)) {
    return json({ error: "call_not_available" }, 403);
  }
  const peerId = call.caller_id === user.id ? call.callee_id
    : call.callee_id === user.id ? call.caller_id : null;
  if (!peerId) return json({ error: "not_a_call_participant" }, 403);
  const requestedPeer = safeId(input.receiver_client);
  if (requestedPeer && requestedPeer !== peerId) return json({ error: "peer_mismatch" }, 403);

  const initiator = safeId(user.id);
  const receiver = safeId(peerId);
  const payload: Record<string, unknown> = { ttl: 3600, room };
  if (initiator) payload.initiator_client = initiator;
  if (receiver) payload.receiver_client = receiver;

  // Supabase's edge proxy supplies the caller IP. It is forwarded only to let
  // Turnix choose the closest relay region; it is never returned to the app.
  const forwarded = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  const realIp = request.headers.get("x-real-ip")?.trim();
  const clientIp = forwarded || realIp;
  const headers = new Headers({
    Authorization: `Bearer ${turnixToken}`,
    "Content-Type": "application/json",
  });
  if (clientIp && clientIp.length <= 64) headers.set("X-TURN-CLIENT-IP", clientIp);

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 10_000);
  try {
    const response = await fetch("https://turnix.io/api/v1/credentials/ice", {
      method: "POST",
      headers,
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok) {
      if (response.status === 401) console.error("nali-turn-credentials: Turnix rejected TURNIX_API_TOKEN");
      if (response.status === 429) return json({ error: "turn_usage_limit_reached", message: "Se alcanzó la cuota mensual TURN." }, 503);
      console.error(`nali-turn-credentials: provider returned ${response.status}`);
      return json({ error: "turn_provider_unavailable" }, 502);
    }
    if (!Array.isArray(data?.iceServers)) {
      return json({ error: "invalid_turn_provider_response" }, 502);
    }
    return json({ iceServers: data.iceServers, expiresAt: data.expiresAt ?? null });
  } catch (error) {
    console.error("nali-turn-credentials: request failed", error instanceof Error ? error.name : "unknown");
    return json({ error: "turn_provider_timeout" }, 504);
  } finally {
    clearTimeout(timeout);
  }
});

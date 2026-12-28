import { createClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

async function googleAccessToken(serviceAccount: {
  client_email: string;
  private_key: string;
  token_uri?: string;
}) {
  const tokenUri = serviceAccount.token_uri ?? "https://oauth2.googleapis.com/token";
  const key = await importPKCS8(serviceAccount.private_key, "RS256");
  const assertion = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(serviceAccount.client_email)
    .setSubject(serviceAccount.client_email)
    .setAudience(tokenUri)
    .setIssuedAt()
    .setExpirationTime("1h")
    .sign(key);

  const response = await fetch(tokenUri, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const body = await response.json();
  if (!response.ok || !body.access_token) {
    throw new Error(`Google OAuth failed (${response.status})`);
  }
  return body.access_token as string;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") {
    return Response.json({ error: "Method not allowed" }, { status: 405, headers: cors });
  }

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) {
      return Response.json({ error: "Unauthorized" }, { status: 401, headers: cors });
    }

    const url = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const caller = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false },
    });
    const { data: { user }, error: authError } = await caller.auth.getUser();
    if (authError || !user) {
      return Response.json({ error: "Unauthorized" }, { status: 401, headers: cors });
    }

    const body = await req.json().catch(() => ({}));
    const requesterDeviceId = body.requester_device_id;
    if (typeof requesterDeviceId !== "string" || requesterDeviceId.length < 8 || requesterDeviceId.length > 128) {
      return Response.json({ error: "Invalid requester device" }, { status: 400, headers: cors });
    }

    const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
    const { data: requester, error: requesterError } = await admin
      .from("user_devices")
      .select("device_id")
      .eq("user_id", user.id)
      .eq("device_id", requesterDeviceId)
      .is("revoked_at", null)
      .maybeSingle();
    if (requesterError || !requester) {
      return Response.json({ error: "Device is not registered to this account" }, { status: 403, headers: cors });
    }

    // Prevent a buggy client from repeatedly waking every installation.
    const since = new Date(Date.now() - 30_000).toISOString();
    const { data: recent, error: recentError } = await admin
      .from("nali_e2ee_sync_requests")
      .select("id")
      .eq("user_id", user.id)
      .gte("created_at", since)
      .limit(1);
    if (recentError) throw recentError;
    if (recent?.length) {
      return Response.json({ sent: 0, throttled: true }, { headers: cors });
    }
    const { error: insertError } = await admin.from("nali_e2ee_sync_requests").insert({
      user_id: user.id,
      requester_device_id: requesterDeviceId,
    });
    if (insertError) throw insertError;

    const { data: devices, error: devicesError } = await admin
      .from("user_device_push_tokens")
      .select("device_id,fcm_token")
      .eq("user_id", user.id)
      .neq("device_id", requesterDeviceId);
    if (devicesError) throw devicesError;
    const targets = (devices ?? []).filter((row) => typeof row.fcm_token === "string" && row.fcm_token.length > 20);
    if (targets.length === 0) {
      return Response.json({ sent: 0, reason: "no_other_registered_device_push_token" }, { headers: cors });
    }

    const serviceAccountRaw = Deno.env.get("FCM_SERVICE_ACCOUNT_JSON");
    if (!serviceAccountRaw) throw new Error("FCM_SERVICE_ACCOUNT_JSON is not configured");
    const serviceAccount = JSON.parse(serviceAccountRaw);
    if (!serviceAccount.project_id) throw new Error("Firebase service account has no project_id");
    const accessToken = await googleAccessToken(serviceAccount);

    const results = await Promise.all(targets.map(async (target) => {
      const response = await fetch(
        `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${accessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            message: {
              token: target.fcm_token,
              // Data-only: no conversation IDs, names, plaintext, or key material.
              data: {
                type: "e2ee_sync_request",
                requester_device_id: requesterDeviceId,
              },
              android: { priority: "HIGH", ttl: "90s" },
              apns: {
                headers: { "apns-push-type": "background", "apns-priority": "5", "apns-expiration": `${Math.floor(Date.now() / 1000) + 90}` },
                payload: { aps: { "content-available": 1 } },
              },
            },
          }),
        },
      );
      if (!response.ok) {
        const detail = await response.text();
        console.error("E2EE wake push failed", response.status, detail);
      }
      return response.ok;
    }));

    return Response.json({ sent: results.filter(Boolean).length, targets: targets.length }, { headers: cors });
  } catch (error) {
    console.error("nali-e2ee-sync-request", error);
    return Response.json({ error: "Unable to request secure device synchronization" }, { status: 500, headers: cors });
  }
});

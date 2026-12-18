import { createClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

async function getGoogleAccessToken(serviceAccount: {
  client_email: string; private_key: string; token_uri?: string;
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

Deno.serve(async (req) => {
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
    const callerClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false },
    });
    const { data: { user }, error: authError } = await callerClient.auth.getUser();
    if (authError || !user) {
      return Response.json({ error: "Unauthorized" }, { status: 401, headers: cors });
    }

    const { call_id } = await req.json();
    if (typeof call_id !== "string" || call_id.length > 128) {
      return Response.json({ error: "Invalid call_id" }, { status: 400, headers: cors });
    }

    const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
    const { data: call, error: callError } = await admin
      .from("private_calls")
      .select("id,caller_id,callee_id,media_type,status")
      .eq("id", call_id)
      .eq("caller_id", user.id)
      .eq("status", "ringing")
      .maybeSingle();

    if (callError || !call) {
      return Response.json({ error: "Call not found or not owned by caller" }, { status: 404, headers: cors });
    }

    const { data: callee, error: profileError } = await admin
      .from("user_push_tokens")
      .select("fcm_token")
      .eq("user_id", call.callee_id)
      .maybeSingle();
    if (profileError || !callee?.fcm_token) {
      return Response.json({ sent: false, reason: "callee_has_no_push_token" }, { headers: cors });
    }

    const serviceAccountRaw = Deno.env.get("FCM_SERVICE_ACCOUNT_JSON");
    if (!serviceAccountRaw) throw new Error("FCM_SERVICE_ACCOUNT_JSON is not configured");
    const serviceAccount = JSON.parse(serviceAccountRaw);
    const accessToken = await getGoogleAccessToken(serviceAccount);
    const projectId = serviceAccount.project_id;
    if (!projectId) throw new Error("Firebase service account has no project_id");

    const isVideo = call.media_type === "video";
    const fcmResponse = await fetch(
      `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
      {
        method: "POST",
        headers: {
          "Authorization": `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          message: {
            token: callee.fcm_token,
            notification: {
              title: isVideo ? "Videollamada entrante" : "Llamada entrante",
              body: "Toca para responder en Nali.",
            },
            data: {
              type: "private_call",
              call_id: call.id,
              caller_id: call.caller_id,
              media_type: call.media_type,
            },
            android: {
              priority: "HIGH",
              ttl: "45s",
              notification: {
                channel_id: "nali_calls",
                sound: "default",
                visibility: "PUBLIC",
                tag: `nali-call-${call.id}`,
              },
            },
            apns: {
              headers: { "apns-push-type": "alert", "apns-priority": "10", "apns-expiration": `${Math.floor(Date.now() / 1000) + 45}` },
              payload: { aps: { sound: "default", category: "NALI_CALL", "content-available": 1 } },
            },
          },
        }),
      },
    );

    const fcmBody = await fcmResponse.json();
    if (!fcmResponse.ok) {
      console.error("FCM send failed", fcmResponse.status, fcmBody);
      return Response.json({ error: "FCM delivery failed" }, { status: 502, headers: cors });
    }
    return Response.json({ sent: true, message_id: fcmBody.name ?? null }, { headers: cors });
  } catch (error) {
    console.error("nali-call-push", error);
    return Response.json({ error: "Unable to send call notification" }, { status: 500, headers: cors });
  }
});

// Nali AI Router — central gateway for Groq + OpenRouter
// Secrets: GROQ_API_KEY, OPENROUTER_API_KEY (Supabase Edge Function Secrets)
// Never returns keys to the client.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

type Profile = "economic" | "balanced" | "advanced" | "guardian";

const PROFILE_MODELS: Record<Profile, { groq: string[]; openrouter: string[] }> = {
  economic: {
    groq: ["llama-3.1-8b-instant", "gemma2-9b-it"],
    openrouter: ["google/gemini-flash-1.5", "meta-llama/llama-3.1-8b-instruct"],
  },
  balanced: {
    groq: ["llama-3.3-70b-versatile", "llama-3.1-70b-versatile"],
    openrouter: ["meta-llama/llama-3.3-70b-instruct", "openai/gpt-4o-mini"],
  },
  advanced: {
    groq: ["llama-3.3-70b-versatile"],
    openrouter: ["openai/gpt-4o", "anthropic/claude-3.5-sonnet"],
  },
  guardian: {
    groq: ["llama-3.3-70b-versatile", "llama-3.1-70b-versatile"],
    openrouter: ["meta-llama/llama-3.3-70b-instruct", "openai/gpt-4o-mini"],
  },
};

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Unauthorized" }, 401);

    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: authHeader } } },
    );

    const { data: { user }, error: userError } = await supabase.auth.getUser();
    if (userError || !user) return json({ error: "Unauthorized" }, 401);

    const body = await req.json();
    const {
      messages,
      profile = "balanced",
      operation = "chat",
      temperature = 0.3,
      max_tokens = 2048,
      force_provider,
    } = body;

    if (!Array.isArray(messages) || messages.length === 0) {
      return json({ error: "messages array required" }, 400);
    }

    const prof = (PROFILE_MODELS[profile as Profile] ? profile : "balanced") as Profile;
    const groqKey = Deno.env.get("GROQ_API_KEY");
    const openrouterKey = Deno.env.get("OPENROUTER_API_KEY");

    try {
      const { data: quota } = await supabase
        .from("ai_user_quotas")
        .select("*")
        .eq("user_id", user.id)
        .maybeSingle();
      if (quota && quota.daily_tokens_used >= (quota.daily_limit ?? 50000)) {
        return json({ error: "Daily AI quota exceeded" }, 429);
      }
    } catch {
      // table may not exist yet
    }

    async function callProvider(
      baseUrl: string,
      apiKey: string,
      model: string,
      providerName: string,
    ) {
      const res = await fetch(`${baseUrl}/chat/completions`, {
        method: "POST",
        headers: {
          "Authorization": `Bearer ${apiKey}`,
          "Content-Type": "application/json",
          "HTTP-Referer": "https://nali.app",
          "X-Title": "Nali AI Router",
        },
        body: JSON.stringify({
          model,
          messages,
          temperature,
          max_tokens,
        }),
      });
      const data = await res.json();
      if (!res.ok) {
        throw new Error(`${providerName} ${res.status}: ${JSON.stringify(data).slice(0, 300)}`);
      }
      return { data, model, provider: providerName };
    }

    let result: { data: any; model: string; provider: string } | null = null;
    const errors: string[] = [];

    const tryOrder: Array<"groq" | "openrouter"> =
      force_provider === "openrouter"
        ? ["openrouter", "groq"]
        : force_provider === "groq"
          ? ["groq", "openrouter"]
          : ["groq", "openrouter"];

    for (const provider of tryOrder) {
      if (provider === "groq" && groqKey) {
        for (const model of PROFILE_MODELS[prof].groq) {
          try {
            result = await callProvider(
              "https://api.groq.com/openai/v1",
              groqKey,
              model,
              "groq",
            );
            break;
          } catch (e) {
            errors.push(String(e));
          }
        }
      }
      if (result) break;

      if (provider === "openrouter" && openrouterKey) {
        for (const model of PROFILE_MODELS[prof].openrouter) {
          try {
            result = await callProvider(
              "https://openrouter.ai/api/v1",
              openrouterKey,
              model,
              "openrouter",
            );
            break;
          } catch (e) {
            errors.push(String(e));
          }
        }
      }
      if (result) break;
    }

    if (!result) {
      return json({
        error: "No AI provider available",
        details: errors.slice(0, 3),
        hint: "Configure GROQ_API_KEY and/or OPENROUTER_API_KEY in Supabase Edge Function Secrets",
      }, 503);
    }

    const usage = result.data.usage ?? {};
    const tokensIn = usage.prompt_tokens ?? 0;
    const tokensOut = usage.completion_tokens ?? 0;

    try {
      await supabase.from("ai_usage_logs").insert({
        user_id: user.id,
        operation,
        provider: result.provider,
        model: result.model,
        tokens_in: tokensIn,
        tokens_out: tokensOut,
        success: true,
      });
    } catch {
      // non-fatal
    }

    return json({
      provider: result.provider,
      model: result.model,
      profile: prof,
      choices: result.data.choices,
      usage: result.data.usage,
    });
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

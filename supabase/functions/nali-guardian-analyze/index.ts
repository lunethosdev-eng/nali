// Nali Guardian — Plugin security analysis Edge Function
// Uses Groq / OpenRouter via secrets. Never returns API keys.
// Hybrid approval: auto-approve only when technical checks pass + low/moderate risk.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

type RiskLevel = "low" | "moderate" | "high" | "critical";

interface AnalyzeRequest {
  plugin_id: string;
  version_id?: string;
  manifest?: Record<string, unknown>;
  package_meta?: {
    sha256?: string;
    size_bytes?: number;
    file_count?: number;
  };
  permissions?: string[];
  capabilities?: string[];
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return json({ error: "Unauthorized" }, 401);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "",
    );

    const supabaseUser = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: authHeader } } },
    );

    const { data: { user }, error: userError } = await supabaseUser.auth.getUser();
    if (userError || !user) {
      return json({ error: "Unauthorized" }, 401);
    }

    const body = (await req.json()) as AnalyzeRequest;
    if (!body.plugin_id) {
      return json({ error: "plugin_id required" }, 400);
    }

    // ── Technical checks (independent of AI) ───────────────────────────────
    const technicalFindings: string[] = [];
    let technicalBlocked = false;

    const allowedCapabilities = new Set([
      "ui.theme", "ui.home_widgets", "ui.icons",
      "audio.visualizer", "player.extension",
      "lyrics.provider", "music.provider",
      "social", "utility", "notifications",
      "limited.storage", "network",
    ]);

    const caps = body.capabilities ?? [];
    for (const c of caps) {
      if (!allowedCapabilities.has(c)) {
        technicalFindings.push(`Capability no permitida: ${c}`);
        technicalBlocked = true;
      }
    }

    const dangerousPerms = ["passwords", "supabase_keys", "session", "private_files", "full_storage"];
    const perms = body.permissions ?? [];
    for (const p of perms) {
      if (dangerousPerms.some((d) => p.toLowerCase().includes(d))) {
        technicalFindings.push(`Permiso peligroso detectado: ${p}`);
        technicalBlocked = true;
      }
    }

    if (body.package_meta?.size_bytes && body.package_meta.size_bytes > 25 * 1024 * 1024) {
      technicalFindings.push("Paquete supera el límite de 25 MB");
      technicalBlocked = true;
    }

    if (body.package_meta?.file_count && body.package_meta.file_count > 256) {
      technicalFindings.push("Demasiados archivos en el ZIP (>256)");
      technicalBlocked = true;
    }

    // ── AI analysis (Groq preferred, OpenRouter fallback) ──────────────────
    let aiRisk: RiskLevel = "moderate";
    let confidence = 0.5;
    let aiFindings: string[] = [];
    let recommendations: string[] = [];
    let requiresHuman = false;
    let modelUsed = "none";
    let providerUsed = "none";

    const groqKey = Deno.env.get("GROQ_API_KEY");
    const openrouterKey = Deno.env.get("OPENROUTER_API_KEY");

    const systemPrompt = `Eres Nali Guardian, el sistema de seguridad de plugins de la app musical Nali.
Analizas manifiestos y metadatos de plugins comunitarios (formato declarativo, sin código ejecutable arbitrario).
Responde ÚNICAMENTE con JSON válido de este esquema:
{
  "risk_level": "low" | "moderate" | "high" | "critical",
  "confidence": number between 0 and 1,
  "findings": string[],
  "recommendations": string[],
  "requires_human_review": boolean,
  "summary": string
}
Criterios:
- low: permisos mínimos, capacidades conocidas, sin señales sospechosas.
- moderate: permisos amplios pero coherentes, o falta de información.
- high: permisos inusuales, inconsistencias, o comportamientos ambiguos.
- critical: indicios claros de malicia, acceso a credenciales, o violaciones graves.
Si no estás seguro → requires_human_review = true.
Nunca inventes hallazgos que no estén respaldados por los datos.`;

    const userPrompt = JSON.stringify({
      plugin_id: body.plugin_id,
      manifest: body.manifest ?? {},
      permissions: perms,
      capabilities: caps,
      package_meta: body.package_meta ?? {},
      technical_findings: technicalFindings,
    }, null, 2);

    async function callChat(
      baseUrl: string,
      apiKey: string,
      model: string,
      providerName: string,
    ): Promise<{ ok: boolean; content?: string; error?: string }> {
      try {
        const res = await fetch(`${baseUrl}/chat/completions`, {
          method: "POST",
          headers: {
            "Authorization": `Bearer ${apiKey}`,
            "Content-Type": "application/json",
            "HTTP-Referer": "https://nali.app",
            "X-Title": "Nali Guardian",
          },
          body: JSON.stringify({
            model,
            messages: [
              { role: "system", content: systemPrompt },
              { role: "user", content: userPrompt },
            ],
            temperature: 0.1,
            max_tokens: 1200,
            response_format: { type: "json_object" },
          }),
        });
        if (!res.ok) {
          const t = await res.text();
          return { ok: false, error: `${providerName} ${res.status}: ${t.slice(0, 200)}` };
        }
        const data = await res.json();
        const content = data?.choices?.[0]?.message?.content;
        if (!content) return { ok: false, error: "Empty response" };
        return { ok: true, content };
      } catch (e) {
        return { ok: false, error: String(e) };
      }
    }

    let aiRaw: string | null = null;

    // Prefer Groq (fast), fallback OpenRouter
    if (groqKey) {
      // Common fast models on Groq – adjust if your account has different ones
      const groqModels = ["llama-3.3-70b-versatile", "llama-3.1-70b-versatile", "mixtral-8x7b-32768"];
      for (const m of groqModels) {
        const r = await callChat("https://api.groq.com/openai/v1", groqKey, m, "groq");
        if (r.ok && r.content) {
          aiRaw = r.content;
          modelUsed = m;
          providerUsed = "groq";
          break;
        }
      }
    }

    if (!aiRaw && openrouterKey) {
      const orModels = [
        "meta-llama/llama-3.3-70b-instruct",
        "google/gemini-flash-1.5",
        "openai/gpt-4o-mini",
      ];
      for (const m of orModels) {
        const r = await callChat("https://openrouter.ai/api/v1", openrouterKey, m, "openrouter");
        if (r.ok && r.content) {
          aiRaw = r.content;
          modelUsed = m;
          providerUsed = "openrouter";
          break;
        }
      }
    }

    if (aiRaw) {
      try {
        const parsed = JSON.parse(aiRaw);
        aiRisk = (["low", "moderate", "high", "critical"].includes(parsed.risk_level)
          ? parsed.risk_level
          : "moderate") as RiskLevel;
        confidence = typeof parsed.confidence === "number" ? Math.max(0, Math.min(1, parsed.confidence)) : 0.5;
        aiFindings = Array.isArray(parsed.findings) ? parsed.findings.map(String) : [];
        recommendations = Array.isArray(parsed.recommendations) ? parsed.recommendations.map(String) : [];
        requiresHuman = Boolean(parsed.requires_human_review);
      } catch {
        requiresHuman = true;
        aiFindings.push("No se pudo parsear la respuesta de la IA");
      }
    } else {
      requiresHuman = true;
      aiFindings.push("Ningún proveedor de IA disponible o falló la llamada");
    }

    // Final decision
    if (technicalBlocked) {
      aiRisk = "critical";
      requiresHuman = true;
    }
    if (aiRisk === "critical" || aiRisk === "high") {
      requiresHuman = true;
    }
    if (confidence < 0.55) {
      requiresHuman = true;
    }

    const allFindings = [...technicalFindings, ...aiFindings];

    // Persist scan if version_id provided
    if (body.version_id) {
      await supabaseAdmin.from("plugin_security_scans").insert({
        plugin_version_id: body.version_id,
        risk_level: aiRisk,
        confidence,
        findings: allFindings,
        recommendations,
        requires_human_review: requiresHuman,
        model_used: `${providerUsed}:${modelUsed}`,
        scanned_at: new Date().toISOString(),
      });

      // Update version status
      const newStatus = technicalBlocked || aiRisk === "critical"
        ? "rejected"
        : requiresHuman
          ? "pending_human_review"
          : "approved";

      await supabaseAdmin
        .from("plugin_versions")
        .update({
          status: newStatus,
          risk_level: aiRisk,
          requires_human_review: requiresHuman,
        })
        .eq("id", body.version_id);

      // Notify admin if human review needed
      if (requiresHuman) {
        try {
          await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/nali-send-admin-notification`, {
            method: "POST",
            headers: {
              "Authorization": `Bearer ${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({
              type: "plugin_needs_review",
              plugin_id: body.plugin_id,
              version_id: body.version_id,
              risk_level: aiRisk,
              findings: allFindings.slice(0, 8),
              summary: `Plugin ${body.plugin_id} requiere revisión humana (riesgo: ${aiRisk})`,
            }),
          });
        } catch {
          // non-fatal
        }
      }
    }

    return json({
      risk_level: aiRisk,
      confidence,
      findings: allFindings,
      recommendations,
      requires_human_review: requiresHuman,
      technical_blocked: technicalBlocked,
      provider: providerUsed,
      model: modelUsed,
      auto_approvable: !requiresHuman && !technicalBlocked && (aiRisk === "low" || aiRisk === "moderate"),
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

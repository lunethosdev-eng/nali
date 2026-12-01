import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const USER_AGENT =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
  "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

let cache: { clientId: string; expires: number } | null = null;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

async function extractClientId(): Promise<string> {
  if (cache && cache.expires > Date.now()) return cache.clientId;

  const res = await fetch("https://soundcloud.com/", {
    headers: {
      "User-Agent": USER_AGENT,
      "Accept": "text/html,application/xhtml+xml",
      "Accept-Language": "en-US,en;q=0.9",
    },
    signal: AbortSignal.timeout(15000),
  });
  if (!res.ok) throw new Error(`soundcloud_home_${res.status}`);
  const html = await res.text();

  let match = html.match(/client_id\s*[:=]\s*["']([a-zA-Z0-9]{32})["']/);
  if (match) {
    cache = { clientId: match[1], expires: Date.now() + 3600_000 };
    return match[1];
  }

  const scripts = [...html.matchAll(/<script[^>]+src="([^"]+\.js)"/g)]
    .map((m) => m[1])
    .filter((s) => s.includes("sndcdn.com") || s.startsWith("/"));

  for (const src of scripts) {
    const url = src.startsWith("http") ? src : `https://soundcloud.com${src}`;
    try {
      const jsRes = await fetch(url, {
        headers: { "User-Agent": USER_AGENT },
        signal: AbortSignal.timeout(10000),
      });
      if (!jsRes.ok) continue;
      const js = await jsRes.text();
      const m = js.match(/client_id\s*[:=]\s*["']([a-zA-Z0-9]{32})["']/);
      if (m) {
        cache = { clientId: m[1], expires: Date.now() + 3600_000 };
        return m[1];
      }
    } catch { /* skip */ }
  }

  throw new Error("client_id_not_found");
}

async function resolveTrack(url: string, clientId: string): Promise<any> {
  const apiUrl =
    `https://api-v2.soundcloud.com/resolve?url=${encodeURIComponent(url)}` +
    `&client_id=${clientId}`;
  const res = await fetch(apiUrl, {
    headers: { "Accept": "application/json", "User-Agent": USER_AGENT },
    signal: AbortSignal.timeout(15000),
  });
  if (res.status === 401 || res.status === 403) {
    cache = null;
    throw new Error(`resolve_auth_${res.status}`);
  }
  if (!res.ok) throw new Error(`resolve_${res.status}`);
  return await res.json();
}

async function getStream(track: any, clientId: string) {
  const transcodings = track.media?.transcodings || [];
  if (!transcodings.length) throw new Error("no_transcodings");

  const progressive = transcodings.find(
    (t: any) => t.format?.protocol === "progressive",
  );
  const hls = transcodings.find((t: any) => t.format?.protocol === "hls");
  const target = progressive || hls;
  if (!target) throw new Error("no_playable_transcoding");

  const res = await fetch(`${target.url}?client_id=${clientId}`, {
    headers: { "Accept": "application/json", "User-Agent": USER_AGENT },
    signal: AbortSignal.timeout(15000),
  });
  if (res.status === 401 || res.status === 403) {
    cache = null;
    throw new Error(`stream_auth_${res.status}`);
  }
  if (!res.ok) throw new Error(`stream_${res.status}`);
  const data = await res.json();
  if (!data?.url) throw new Error("stream_url_missing");

  return {
    url: data.url as string,
    is_progressive: !!progressive,
    is_hls: !progressive,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const body = await req.json().catch(() => ({}));
    const raw = String(body?.url ?? "").trim();
    let trackUrl: URL;
    try {
      trackUrl = new URL(raw);
    } catch {
      return json({ error: "invalid_soundcloud_url" }, 400);
    }
    if (
      trackUrl.protocol !== "https:" ||
      !(
        trackUrl.hostname === "soundcloud.com" ||
        trackUrl.hostname.endsWith(".soundcloud.com")
      )
    ) {
      return json({ error: "invalid_soundcloud_url" }, 400);
    }

    let clientId: string;
    try {
      clientId = await extractClientId();
    } catch (e) {
      return json({ error: "client_id_extraction_failed", detail: String(e) }, 502);
    }

    let track: any;
    try {
      track = await resolveTrack(trackUrl.toString(), clientId);
    } catch (e) {
      if (String(e).includes("auth")) {
        try {
          clientId = await extractClientId();
          track = await resolveTrack(trackUrl.toString(), clientId);
        } catch (e2) {
          return json({ error: "resolve_failed", detail: String(e2) }, 502);
        }
      } else {
        return json({ error: "resolve_failed", detail: String(e) }, 502);
      }
    }

    if (track?.kind !== "track") {
      return json(
        { error: "not_a_track", kind: track?.kind, hint: "Pega el enlace de una canción individual, no de un álbum o perfil." },
        400,
      );
    }

    let stream: { url: string; is_progressive: boolean; is_hls: boolean };
    try {
      stream = await getStream(track, clientId);
    } catch (e) {
      if (String(e).includes("auth")) {
        try {
          clientId = await extractClientId();
          stream = await getStream(track, clientId);
        } catch (e2) {
          return json({ error: "stream_failed", detail: String(e2) }, 502);
        }
      } else {
        return json({ error: "stream_failed", detail: String(e) }, 502);
      }
    }

    return json({
      title: String(track?.title ?? "SoundCloud track").slice(0, 180),
      artist: String(track?.user?.username ?? "SoundCloud").slice(0, 120),
      duration: track?.full_duration ?? track?.duration ?? null,
      thumbnail_url:
        track?.artwork_url?.replace("-large", "-t500x500") ??
        track?.user?.avatar_url ??
        null,
      url: track?.permalink_url ?? trackUrl.toString(),
      stream_url: stream.url,
      download_url: stream.is_progressive ? stream.url : null,
      is_hls: stream.is_hls,
      provider: "soundcloud",
      downloadable: stream.is_progressive,
      playback: "direct_stream",
      api_key_required: false,
    });
  } catch (error) {
    return json(
      { error: "soundcloud_catalog_failed", detail: String(error).slice(0, 200) },
      502,
    );
  }
});

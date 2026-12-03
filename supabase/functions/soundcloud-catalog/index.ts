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

async function searchTracks(query: string, limit: number, clientId: string): Promise<any[]> {
  const endpoint = new URL("https://api-v2.soundcloud.com/search/tracks/");
  endpoint.searchParams.set("q", query);
  endpoint.searchParams.set("limit", String(Math.min(40, Math.max(1, limit))));
  endpoint.searchParams.set("client_id", clientId);

  const response = await fetch(endpoint, {
    headers: { "Accept": "application/json", "User-Agent": USER_AGENT },
    signal: AbortSignal.timeout(20000),
  });
  if (response.status === 401 || response.status === 403) {
    cache = null;
    throw new Error(`search_auth_${response.status}`);
  }
  if (!response.ok) throw new Error(`search_${response.status}`);
  const payload = await response.json();
  const collection = Array.isArray(payload)
    ? payload
    : Array.isArray(payload?.collection) ? payload.collection
    : Array.isArray(payload?.tracks) ? payload.tracks
    : [];
  return collection.filter((track: any) =>
    track?.kind === "track" && track?.id && track?.permalink_url
  );
}

function trackResult(track: any, stream: { url: string; is_progressive: boolean; is_hls: boolean }) {
  const durationMs = Number(track?.full_duration ?? track?.duration ?? 0);
  return {
    id: String(track.id),
    title: String(track?.title ?? "SoundCloud track").slice(0, 180),
    artist: String(track?.user?.username ?? "SoundCloud").slice(0, 120),
    duration: durationMs,
    duration_seconds: durationMs > 1000 ? Math.round(durationMs / 1000) : durationMs,
    thumbnail_url:
      track?.artwork_url?.replace("-large", "-t500x500") ??
      track?.user?.avatar_url ?? null,
    permalink_url: track?.permalink_url ?? null,
    url: track?.permalink_url ?? null,
    stream_url: stream.url,
    audio_url: stream.url,
    download_url: stream.is_progressive ? stream.url : null,
    is_hls: stream.is_hls,
    provider: "soundcloud",
    downloadable: stream.is_progressive,
    playback: "direct_stream",
    is_preview: false,
    preview_only: false,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const body = await req.json().catch(() => ({}));
    const rawUrl = String(body?.url ?? "").trim();
    const query = String(body?.query ?? "").trim();
    const limit = Math.min(40, Math.max(1, Number(body?.limit) || 24));
    const isSearch = query.length >= 2;

    if (!isSearch && !rawUrl) {
      return json({ error: "missing_query_or_url" }, 400);
    }

    let trackUrl: URL | null = null;
    if (!isSearch) {
      try {
        trackUrl = new URL(rawUrl);
      } catch {
        return json({ error: "invalid_soundcloud_url" }, 400);
      }
      if (
        trackUrl.protocol !== "https:" ||
        !(trackUrl.hostname === "soundcloud.com" ||
          trackUrl.hostname.endsWith(".soundcloud.com"))
      ) {
        return json({ error: "invalid_soundcloud_url" }, 400);
      }
    }

    let clientId: string;
    try {
      clientId = await extractClientId();
    } catch (error) {
      return json({ error: "client_id_extraction_failed", detail: String(error).slice(0, 220) }, 502);
    }

    if (isSearch) {
      let tracks: any[];
      try {
        tracks = await searchTracks(query, limit, clientId);
      } catch (error) {
        if (!String(error).includes("auth")) {
          return json({ error: "search_failed", detail: String(error).slice(0, 220), results: [] }, 502);
        }
        try {
          clientId = await extractClientId();
          tracks = await searchTracks(query, limit, clientId);
        } catch (retryError) {
          return json({ error: "search_failed", detail: String(retryError).slice(0, 220), results: [] }, 502);
        }
      }

      // Resolve real playable transcodings. Never substitute 30-second previews.
      const results = await Promise.all(tracks.map(async (track) => {
        try {
          const stream = await getStream(track, clientId);
          return trackResult(track, stream);
        } catch (error) {
          console.log("SoundCloud track skipped (no full stream)", {
            id: track?.id,
            reason: String(error).slice(0, 120),
          });
          return null;
        }
      }));
      const playable = results.filter((item): item is NonNullable<typeof item> => item !== null);
      return json({
        results: playable.slice(0, limit),
        count: Math.min(playable.length, limit),
        provider: "soundcloud",
        query,
        preview_only: false,
      });
    }

    let track: any;
    try {
      track = await resolveTrack(trackUrl!.toString(), clientId);
    } catch (error) {
      if (!String(error).includes("auth")) {
        return json({ error: "resolve_failed", detail: String(error).slice(0, 220) }, 502);
      }
      try {
        clientId = await extractClientId();
        track = await resolveTrack(trackUrl!.toString(), clientId);
      } catch (retryError) {
        return json({ error: "resolve_failed", detail: String(retryError).slice(0, 220) }, 502);
      }
    }

    if (track?.kind !== "track") {
      return json({
        error: "not_a_track",
        kind: track?.kind,
        hint: "Pega el enlace de una canción individual, no de un álbum o perfil.",
      }, 400);
    }

    let stream: { url: string; is_progressive: boolean; is_hls: boolean };
    try {
      stream = await getStream(track, clientId);
    } catch (error) {
      if (!String(error).includes("auth")) {
        return json({ error: "stream_failed", detail: String(error).slice(0, 220) }, 502);
      }
      try {
        clientId = await extractClientId();
        stream = await getStream(track, clientId);
      } catch (retryError) {
        return json({ error: "stream_failed", detail: String(retryError).slice(0, 220) }, 502);
      }
    }

    return json(trackResult(track, stream));
  } catch (error) {
    return json({ error: "soundcloud_catalog_failed", detail: String(error).slice(0, 220) }, 502);
  }
});

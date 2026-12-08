import "jsr:@supabase/functions-js/edge-runtime.d.ts";
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36";
let clientCache: { id: string; expires: number } | null = null;

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}
async function clientId(force = false): Promise<string> {
  if (!force && clientCache && clientCache.expires > Date.now()) return clientCache.id;
  const home = await fetch("https://soundcloud.com/", {
    headers: { "User-Agent": UA, "Accept": "text/html,application/xhtml+xml" },
    signal: AbortSignal.timeout(15000),
  });
  if (!home.ok) throw new Error("soundcloud_home_" + home.status);
  const html = (await home.text()).replaceAll("&amp;", "&");
  const pattern = /(?:client_id|clientId)["']?\s*[:=]\s*["']([a-zA-Z0-9]{32})["']/i;
  const direct = html.match(pattern);
  if (direct?.[1]) {
    clientCache = { id: direct[1], expires: Date.now() + 3600000 };
    return direct[1];
  }
  const scripts = [...html.matchAll(/<script\b[^>]*\bsrc\s*=\s*(["'])(.*?)\1/gi)]
    .map((m) => m[2].trim())
    .filter((src) => src && /\.js(?:[?#]|$)/i.test(src))
    .slice(0, 16);
  for (const raw of scripts) {
    const url = raw.startsWith("//") ? "https:" + raw :
      raw.startsWith("/") ? "https://soundcloud.com" + raw : raw;
    try {
      const response = await fetch(url, { headers: { "User-Agent": UA }, signal: AbortSignal.timeout(10000) });
      if (!response.ok) continue;
      const js = await response.text();
      const found = js.match(pattern);
      if (found?.[1]) {
        clientCache = { id: found[1], expires: Date.now() + 3600000 };
        return found[1];
      }
    } catch { /* Continue to the next public bundle. */ }
  }
  throw new Error("client_id_not_found");
}
async function api(url: URL, id: string) {
  url.searchParams.set("client_id", id);
  const response = await fetch(url, {
    headers: { "Accept": "application/json", "User-Agent": UA },
    signal: AbortSignal.timeout(20000),
  });
  if (response.status === 401 || response.status === 403) {
    clientCache = null;
    throw new Error("soundcloud_auth_" + response.status);
  }
  if (!response.ok) throw new Error("soundcloud_http_" + response.status);
  return await response.json();
}
async function resolveTrack(url: string, id: string) {
  const endpoint = new URL("https://api-v2.soundcloud.com/resolve/");
  endpoint.searchParams.set("url", url);
  return await api(endpoint, id);
}
async function streamFor(track: any, id: string) {
  const all = Array.isArray(track?.media?.transcodings)
    ? track.media.transcodings.filter((t: any) => t?.url && t?.format?.protocol) : [];
  if (!all.length) throw new Error("no_full_track_transcodings");
  all.sort((a: any, b: any) => {
    const rank = (t: any) => t.format.protocol === "progressive" ? 0 : t.format.protocol === "hls" ? 1 : 2;
    return rank(a) - rank(b);
  });
  const failures: string[] = [];
  for (const transcoding of all) {
    try {
      const result = await api(new URL(transcoding.url), id);
      if (typeof result?.url === "string" && result.url.startsWith("https://")) {
        return { url: result.url, progressive: transcoding.format.protocol === "progressive", hls: transcoding.format.protocol === "hls" };
      }
      failures.push("stream_url_missing");
    } catch (error) { failures.push(String(error).slice(0, 100)); }
  }
  throw new Error(failures.join("|") || "no_playable_full_stream");
}
async function searchTracks(query: string, limit: number, id: string) {
  const endpoint = new URL("https://api-v2.soundcloud.com/search/tracks/");
  endpoint.searchParams.set("q", query);
  endpoint.searchParams.set("limit", String(limit));
  const payload = await api(endpoint, id);
  const tracks = Array.isArray(payload) ? payload :
    Array.isArray(payload?.collection) ? payload.collection : Array.isArray(payload?.tracks) ? payload.tracks : [];
  return tracks.filter((t: any) => t?.kind === "track" && t?.id && t?.permalink_url);
}
function toResult(track: any, stream: any) {
  const duration = Number(track?.full_duration ?? track?.duration ?? 0);
  return {
    id: String(track.id), title: String(track.title ?? "SoundCloud track").slice(0, 180),
    artist: String(track.user?.username ?? "SoundCloud").slice(0, 120),
    duration, duration_seconds: duration > 1000 ? Math.round(duration / 1000) : duration,
    thumbnail_url: track.artwork_url?.replace("-large", "-t500x500") ?? track.user?.avatar_url ?? null,
    permalink_url: track.permalink_url, url: track.permalink_url,
    stream_url: stream.url, audio_url: stream.url,
    download_url: stream.progressive ? stream.url : null, is_hls: stream.hls,
    provider: "soundcloud", downloadable: stream.progressive, playback: "direct_stream",
    is_preview: false, preview_only: false,
  };
}
async function mapLimited<T, R>(items: T[], max: number, fn: (item: T) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length);
  let cursor = 0;
  await Promise.all(Array.from({ length: Math.min(max, items.length) }, async () => {
    while (cursor < items.length) {
      const index = cursor++;
      out[index] = await fn(items[index]);
    }
  }));
  return out;
}
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return reply({ error: "method_not_allowed" }, 405);
  try {
    const body = await req.json().catch(() => ({}));
    const query = String(body?.query ?? "").trim();
    const rawUrl = String(body?.url ?? "").trim();
    const limit = Math.min(40, Math.max(1, Number(body?.limit) || 24));
    const isSearch = query.length >= 2;
    if (!isSearch && !rawUrl) return reply({ error: "missing_query_or_url" }, 400);
    let trackUrl: URL | null = null;
    if (!isSearch) {
      try { trackUrl = new URL(rawUrl); } catch { return reply({ error: "invalid_soundcloud_url" }, 400); }
      if (trackUrl.protocol !== "https:" || !(trackUrl.hostname === "soundcloud.com" || trackUrl.hostname.endsWith(".soundcloud.com"))) {
        return reply({ error: "invalid_soundcloud_url" }, 400);
      }
    }
    let id: string;
    try { id = await clientId(); }
    catch (error) { return reply({ error: "client_id_extraction_failed", detail: String(error).slice(0, 220) }, 502); }
    if (isSearch) {
      let tracks: any[];
      try { tracks = await searchTracks(query, limit, id); }
      catch (error) {
        if (!String(error).includes("auth")) return reply({ error: "search_failed", detail: String(error).slice(0, 220), results: [] }, 502);
        try { id = await clientId(true); tracks = await searchTracks(query, limit, id); }
        catch (retry) { return reply({ error: "search_failed", detail: String(retry).slice(0, 220), results: [] }, 502); }
      }
      const rows = await mapLimited(tracks, 4, async (track) => {
        try { return toResult(track, await streamFor(track, id)); }
        catch (error) {
          if (String(error).includes("auth")) {
            try { const fresh = await clientId(true); return toResult(track, await streamFor(track, fresh)); }
            catch (retry) { console.log("SoundCloud track has no full stream", { id: track.id, reason: String(retry).slice(0, 120) }); return null; }
          }
          console.log("SoundCloud track has no full stream", { id: track.id, reason: String(error).slice(0, 120) });
          return null;
        }
      });
      const playable = rows.filter((row): row is NonNullable<typeof row> => row !== null);
      return reply({ results: playable.slice(0, limit), count: playable.length, skipped_unplayable: tracks.length - playable.length, provider: "soundcloud", query, preview_only: false });
    }
    let track: any;
    try { track = await resolveTrack(trackUrl!.toString(), id); }
    catch (error) {
      if (!String(error).includes("auth")) return reply({ error: "resolve_failed", detail: String(error).slice(0, 220) }, 502);
      try { id = await clientId(true); track = await resolveTrack(trackUrl!.toString(), id); }
      catch (retry) { return reply({ error: "resolve_failed", detail: String(retry).slice(0, 220) }, 502); }
    }
    if (track?.kind !== "track") return reply({ error: "not_a_track", kind: track?.kind }, 400);
    try { return reply(toResult(track, await streamFor(track, id))); }
    catch (error) {
      if (!String(error).includes("auth")) return reply({ error: "stream_failed", detail: String(error).slice(0, 220) }, 502);
      try { id = await clientId(true); return reply(toResult(track, await streamFor(track, id))); }
      catch (retry) { return reply({ error: "stream_failed", detail: String(retry).slice(0, 220) }, 502); }
    }
  } catch (error) {
    return reply({ error: "soundcloud_catalog_failed", detail: String(error).slice(0, 220) }, 502);
  }
});

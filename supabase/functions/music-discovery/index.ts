import "jsr:@supabase/functions-js/edge-runtime.d.ts";
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
type Track = Record<string, unknown>;

async function appleSearch(query: string, limit: number): Promise<Track[]> {
  const url = new URL("https://itunes.apple.com/search");
  url.searchParams.set("term", query); url.searchParams.set("entity", "song");
  url.searchParams.set("media", "music"); url.searchParams.set("limit", String(limit));
  const response = await fetch(url, { headers: { Accept: "application/json", "User-Agent": "Nali/1.1" }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error(`Apple Search HTTP ${response.status}`);
  const body = await response.json();
  const rows = Array.isArray(body?.results) ? body.results : [];
  return rows.filter((row: Record<string, unknown>) => typeof row.previewUrl === "string").map((row: Record<string, unknown>) => ({
    id: `apple_${row.trackId ?? row.collectionId ?? crypto.randomUUID()}`,
    provider: "apple_music", source: "apple_music", title: String(row.trackName ?? "Apple Music track"),
    artist: String(row.artistName ?? "Apple Music"), album: String(row.collectionName ?? ""),
    cover_url: typeof row.artworkUrl100 === "string" ? row.artworkUrl100.replace("100x100", "600x600") : null,
    audio_url: row.previewUrl, stream_url: row.previewUrl,
    duration: typeof row.trackTimeMillis === "number" ? Math.round(row.trackTimeMillis / 1000) : 30,
    duration_ms: row.trackTimeMillis ?? 30000, permalink_url: row.trackViewUrl ?? null,
    preview_only: true, downloadable: false,
  }));
}

async function deezerSearch(query: string, limit: number): Promise<Track[]> {
  const url = new URL("https://api.deezer.com/search/track");
  url.searchParams.set("q", query); url.searchParams.set("limit", String(limit));
  const response = await fetch(url, { headers: { Accept: "application/json", "User-Agent": "Nali/1.1" }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error(`Deezer HTTP ${response.status}`);
  const body = await response.json();
  const rows = Array.isArray(body?.data) ? body.data : [];
  return rows.filter((row: Record<string, unknown>) => typeof row.preview === "string").map((row: Record<string, unknown>) => {
    const artist = row.artist && typeof row.artist === "object" ? row.artist as Record<string, unknown> : {};
    const album = row.album && typeof row.album === "object" ? row.album as Record<string, unknown> : {};
    return {
      id: `deezer_${row.id ?? crypto.randomUUID()}`, provider: "deezer", source: "deezer",
      title: String(row.title ?? "Deezer track"), artist: String(artist.name ?? "Deezer"),
      album: String(album.title ?? ""), cover_url: album.cover_big ?? album.cover_medium ?? null,
      audio_url: row.preview, stream_url: row.preview,
      duration: typeof row.duration === "number" ? row.duration : 30,
      duration_ms: typeof row.duration === "number" ? row.duration * 1000 : 30000,
      permalink_url: row.link ?? null, preview_only: true, downloadable: false,
    };
  });
}


async function deezerArtistSearch(query: string, limit: number): Promise<Track[]> {
  const url = new URL("https://api.deezer.com/search/artist");
  url.searchParams.set("q", query); url.searchParams.set("limit", String(limit));
  const response = await fetch(url, { headers: { Accept: "application/json", "User-Agent": "Nali/1.1" }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error(`Deezer artist HTTP ${response.status}`);
  const body = await response.json();
  const rows = Array.isArray(body?.data) ? body.data : [];
  return rows.map((row: Record<string, unknown>) => ({
    id: String(row.id ?? ""), type: "artist", provider: "deezer", source: "deezer",
    name: String(row.name ?? "Artist"), title: String(row.name ?? "Artist"),
    image_url: row.picture_big ?? row.picture_medium ?? row.picture ?? null,
    cover_url: row.picture_big ?? row.picture_medium ?? row.picture ?? null,
    fans: row.nb_fan ?? 0, album_count: row.nb_album ?? 0,
    permalink_url: row.link ?? null,
  }));
}

async function deezerRelatedArtists(artistId: string, limit: number): Promise<Track[]> {
  if (!/^\d{1,20}$/.test(artistId)) throw new Error("invalid_deezer_artist_id");
  const url = new URL(`https://api.deezer.com/artist/${artistId}/related`);
  url.searchParams.set("limit", String(limit));
  const response = await fetch(url, { headers: { Accept: "application/json", "User-Agent": "Nali/1.1" }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error(`Deezer related HTTP ${response.status}`);
  const body = await response.json();
  const rows = Array.isArray(body?.data) ? body.data : [];
  return rows.map((row: Record<string, unknown>) => ({ id: String(row.id ?? ""), type: "artist", provider: "deezer", source: "deezer", name: String(row.name ?? "Artist"), title: String(row.name ?? "Artist"), image_url: row.picture_big ?? row.picture_medium ?? row.picture ?? null, cover_url: row.picture_big ?? row.picture_medium ?? row.picture ?? null, fans: row.nb_fan ?? 0, album_count: row.nb_album ?? 0, permalink_url: row.link ?? null }));
}

async function deezerArtistAlbums(artistId: string, limit: number): Promise<Track[]> {
  if (!/^\d{1,20}$/.test(artistId)) throw new Error("invalid_deezer_artist_id");
  const url = new URL(`https://api.deezer.com/artist/${artistId}/albums`);
  url.searchParams.set("limit", String(limit));
  url.searchParams.set("order", "release_date");
  const response = await fetch(url, { headers: { Accept: "application/json", "User-Agent": "Nali/1.1" }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error(`Deezer albums HTTP ${response.status}`);
  const body = await response.json();
  const rows = Array.isArray(body?.data) ? body.data : [];
  return rows.map((row: Record<string, unknown>) => ({
    id: String(row.id ?? ""), type: "album", provider: "deezer", source: "deezer",
    title: String(row.title ?? "Album"), name: String(row.title ?? "Album"),
    artist: "", cover_url: row.cover_xl ?? row.cover_big ?? row.cover_medium ?? null,
    image_url: row.cover_xl ?? row.cover_big ?? row.cover_medium ?? null,
    release_date: row.release_date ?? null, track_count: row.nb_tracks ?? null,
    record_type: row.record_type ?? "album", permalink_url: row.link ?? null,
  }));
}

async function deezerArtistTracks(artistId: string, limit: number): Promise<Track[]> {
  if (!/^\d{1,20}$/.test(artistId)) throw new Error("invalid_deezer_artist_id");
  const url = new URL(`https://api.deezer.com/artist/${artistId}/top`);
  url.searchParams.set("limit", String(limit));
  const response = await fetch(url, { headers: { Accept: "application/json", "User-Agent": "Nali/1.1" }, signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error(`Deezer tracks HTTP ${response.status}`);
  const body = await response.json();
  const rows = Array.isArray(body?.data) ? body.data : [];
  return rows.map((row: Record<string, unknown>) => {
    const artist = row.artist && typeof row.artist === "object" ? row.artist as Record<string, unknown> : {};
    const album = row.album && typeof row.album === "object" ? row.album as Record<string, unknown> : {};
    return { id: `deezer_${row.id ?? crypto.randomUUID()}`, provider: "deezer", source: "deezer",
      title: String(row.title ?? "Track"), artist: String(artist.name ?? "Artist"),
      album: String(album.title ?? ""), cover_url: album.cover_big ?? album.cover_medium ?? null,
      audio_url: row.preview ?? null, stream_url: row.preview ?? null,
      duration: row.duration ?? 30, duration_ms: Number(row.duration ?? 30) * 1000,
      permalink_url: row.link ?? null, preview_only: true, downloadable: false };
  });
}


Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (request.method !== "POST") return Response.json({ error: "method_not_allowed" }, { status: 405, headers: CORS });
  try {
    const body = await request.json();
    const provider = String(body?.provider ?? "").toLowerCase();
    const query = String(body?.query ?? "").trim();
    const limit = Math.max(1, Math.min(30, Number(body?.limit) || 20));
    if (query.length < 2 || query.length > 120 || !["apple", "deezer", "deezer_artists", "deezer_artist_tracks", "deezer_related_artists", "deezer_artist_albums"].includes(provider)) {
      return Response.json({ error: "invalid_request" }, { status: 400, headers: CORS });
    }
    let results: Track[] = [];
    if (provider === "apple") results = await appleSearch(query, limit);
    else if (provider === "deezer") results = await deezerSearch(query, limit);
    else if (provider === "deezer_artists") results = await deezerArtistSearch(query, limit);
    else if (provider === "deezer_related_artists") results = await deezerRelatedArtists(query, limit);
    else if (provider === "deezer_artist_albums") results = await deezerArtistAlbums(query, limit);
    else results = await deezerArtistTracks(query, limit);
    return Response.json({ provider, results, preview_only: provider === "deezer" }, { headers: { ...CORS, "Cache-Control": "public, max-age=60" } });
  } catch (error) {
    return Response.json({ error: "music_provider_unavailable", detail: String(error).slice(0, 180) }, { status: 502, headers: CORS });
  }
});

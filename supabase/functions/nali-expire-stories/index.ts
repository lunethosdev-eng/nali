import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.49.1';

// Publicly callable but narrowly scoped: this endpoint can only hard-delete
// stories whose expires_at is already in the past, plus their own story/ files.
Deno.serve(async (_req: Request) => {
  if (_req.method !== 'POST') return new Response('Method not allowed', { status: 405 });
  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceKey) return Response.json({ error: 'Server configuration missing' }, { status: 500 });

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const now = new Date().toISOString();
  const { data: expired, error: readError } = await admin
    .from('stories')
    .select('id,media_url')
    .lte('expires_at', now)
    .limit(500);
  if (readError) return Response.json({ error: 'Could not load expired stories', detail: readError.message }, { status: 500 });
  if (!expired?.length) return Response.json({ deleted: 0, files: 0 });

  const paths = [...new Set(expired.map((row) => String(row.media_url ?? '')).filter((path) => path.startsWith('story/')))];
  let removedFiles = 0;
  if (paths.length) {
    const { error: storageError } = await admin.storage.from('social-media').remove(paths);
    if (storageError) return Response.json({ error: 'Could not remove expired story media', detail: storageError.message }, { status: 500 });
    removedFiles = paths.length;
  }

  const ids = expired.map((row) => row.id);
  const { error: deleteError } = await admin.from('stories').delete().in('id', ids);
  if (deleteError) return Response.json({ error: 'Could not delete expired story records', detail: deleteError.message }, { status: 500 });
  return Response.json({ deleted: ids.length, files: removedFiles, checked_at: now });
});

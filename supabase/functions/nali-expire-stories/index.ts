import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.49.1';

// Scheduled every minute by the existing nali-expire-stories pg_cron job.
// It only hard-deletes content whose own expiry/consumption window has passed.
Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return new Response('Method not allowed', { status: 405 });
  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceKey) return Response.json({ error: 'Server configuration missing' }, { status: 500 });

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const now = new Date();
  const nowIso = now.toISOString();
  const consumedCutoff = new Date(now.getTime() - 10 * 60 * 1000).toISOString();
  const unopenedCutoff = new Date(now.getTime() - 7 * 24 * 60 * 60 * 1000).toISOString();

  const [storiesResult, legacyThoughtsResult, thoughtsResult, oneTimeResult] = await Promise.all([
    admin.from('stories').select('id,media_url').lte('expires_at', nowIso).limit(500),
    admin.from('nali_thoughts').select('id,media_url').lte('expires_at', nowIso).limit(500),
    admin.from('social_thoughts').select('id').lte('expires_at', nowIso).limit(500),
    admin.from('messages').select('id,media_object_path,media_url,attachment_url')
      .eq('one_time', true)
      .or(`one_time_expires_at.lte.${nowIso},consumed_at.lt.${consumedCutoff},and(one_time_expires_at.is.null,created_at.lt.${unopenedCutoff})`)
      .limit(500),
  ]);

  const readErrors = [storiesResult.error, legacyThoughtsResult.error, thoughtsResult.error, oneTimeResult.error].filter(Boolean);
  if (readErrors.length) {
    return Response.json({ error: 'Could not load expired social content', detail: readErrors.map((e) => e?.message).join('; ') }, { status: 500 });
  }

  const stories = storiesResult.data ?? [];
  const legacyThoughts = legacyThoughtsResult.data ?? [];
  const thoughts = thoughtsResult.data ?? [];
  const oneTimeMessages = oneTimeResult.data ?? [];

  const paths = [...new Set([
    ...stories.map((row) => String(row.media_url ?? '')).filter((path) => path.startsWith('story/')),
    ...legacyThoughts.map((row) => String(row.media_url ?? '')).filter((path) => path.startsWith('thought/') || path.startsWith('thoughts/')),
    ...oneTimeMessages.flatMap((row) => [row.media_object_path, row.media_url, row.attachment_url]
      .map((value) => String(value ?? ''))
      .filter((path) => path.startsWith('chat/'))),
  ])];

  let removedFiles = 0;
  if (paths.length) {
    const { error: storageError } = await admin.storage.from('social-media').remove(paths);
    if (storageError) return Response.json({ error: 'Could not remove expired social media', detail: storageError.message }, { status: 500 });
    removedFiles = paths.length;
  }

  const deleteTasks = await Promise.all([
    stories.length ? admin.from('stories').delete().in('id', stories.map((row) => row.id)) : Promise.resolve({ error: null }),
    legacyThoughts.length ? admin.from('nali_thoughts').delete().in('id', legacyThoughts.map((row) => row.id)) : Promise.resolve({ error: null }),
    thoughts.length ? admin.from('social_thoughts').delete().in('id', thoughts.map((row) => row.id)) : Promise.resolve({ error: null }),
    oneTimeMessages.length ? admin.from('messages').delete().in('id', oneTimeMessages.map((row) => row.id)) : Promise.resolve({ error: null }),
  ]);
  const deleteErrors = deleteTasks.map((task) => task.error).filter(Boolean);
  if (deleteErrors.length) {
    return Response.json({ error: 'Could not delete expired social records', detail: deleteErrors.map((e) => e?.message).join('; ') }, { status: 500 });
  }

  return Response.json({
    stories_deleted: stories.length,
    thoughts_deleted: legacyThoughts.length + thoughts.length,
    one_time_messages_deleted: oneTimeMessages.length,
    files_deleted: removedFiles,
    checked_at: nowIso,
  });
});

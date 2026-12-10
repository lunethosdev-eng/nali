import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type'};
Deno.serve(async(req)=>{if(req.method==='OPTIONS')return new Response('ok',{headers:cors});try{
 const service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,url=Deno.env.get('SUPABASE_URL')!,resend=Deno.env.get('RESEND_API_KEY'),to=Deno.env.get('NALI_ADMIN_EMAIL')??'lunethos.dev@gmail.com',from=Deno.env.get('NALI_EMAIL_FROM');
 const auth=req.headers.get('Authorization')??'';if(auth!==`Bearer ${service}`)return Response.json({error:'Unauthorized'},{status:401,headers:cors});if(!resend||!from)return Response.json({error:'Configura RESEND_API_KEY y NALI_EMAIL_FROM en Secrets.'},{status:503,headers:cors});
 const db=createClient(url,service);const now=Date.now();let sent=0;
 for(const stage of ['24h','3d']){
  const stamp=stage==='24h'?'digest_24h_sent_at':'digest_3d_sent_at';const cutoff=new Date(now-(stage==='24h'?24:72)*3600*1000).toISOString();
  const {data:rows,error}=await db.from('plugin_feature_requests').select('id,request_key,title,details,created_at').is(stamp,null).lte('created_at',cutoff).order('created_at');if(error)throw error;if(!rows?.length)continue;
  const groups=new Map<string,any[]>();for(const r of rows){const g=groups.get(r.request_key)??[];g.push(r);groups.set(r.request_key,g);}
  const ids=rows.map(r=>r.id);const esc=(v:string)=>v.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('\"','&quot;').replaceAll("'",'&#39;');
  const summary=[...groups.entries()].map(([key,items])=>`<li><b>${esc(items[0].title)}</b>: ${items.length} solicitud(es)<br><small>${esc(items[0].details)}</small></li>`).join('');
  const email=await fetch('https://api.resend.com/emails',{method:'POST',headers:{Authorization:`Bearer ${resend}`,'Content-Type':'application/json'},body:JSON.stringify({from,to,subject:`Nali · resumen ${stage==='24h'?'de 24 horas':'final de 3 días'} de solicitudes oficiales`,html:`<h2>Solicitudes oficiales de Nali</h2><p>Resumen ${stage==='24h'?'inicial (24 horas)':'consolidado (3 días)'}.</p><p>Total de votos/registros: <b>${rows.length}</b></p><ul>${summary}</ul>`})});if(!email.ok)throw new Error(`Resend ${email.status}: ${await email.text()}`);
  const {error:updateError}=await db.from('plugin_feature_requests').update({[stamp]:new Date().toISOString()}).in('id',ids);if(updateError)throw updateError;sent+=rows.length;
 }
 return Response.json({ok:true,records_processed:sent},{headers:cors});
}catch(e){return Response.json({error:e instanceof Error?e.message:'Digest failed'},{status:500,headers:cors});}});

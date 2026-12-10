import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type'};
Deno.serve(async(req)=>{if(req.method==='OPTIONS')return new Response('ok',{headers:cors});try{
 const url=Deno.env.get('SUPABASE_URL')!,anon=Deno.env.get('SUPABASE_ANON_KEY')!,service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;const auth=req.headers.get('Authorization')??'';
 const userClient=createClient(url,anon,{global:{headers:{Authorization:auth}}});const {data:{user},error}=await userClient.auth.getUser();if(error||!user)return Response.json({error:'Sesión inválida'},{status:401,headers:cors});
 const b=await req.json(),kind=String(b.kind??''),title=String(b.title??'').trim().slice(0,120),detail=String(b.body??'').trim().slice(0,4000);if(!title||!detail||!['report','official_request'].includes(kind))return Response.json({error:'Datos inválidos'},{status:400,headers:cors});
 const admin=createClient(url,service);if(kind==='report'){const {error:e}=await admin.from('plugin_reports').insert({reporter_user_id:user.id,plugin_id:b.plugin_id??null,developer_user_id:b.developer_user_id??null,title,details:detail,status:'open'});if(e)throw e;return Response.json({ok:true},{headers:cors});}
 const key=title.normalize('NFKD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'').slice(0,100);
 const {error:e}=await admin.from('plugin_feature_requests').upsert({user_id:user.id,request_key:key,title,details:detail,category:'official'},{onConflict:'user_id,request_key',ignoreDuplicates:true});if(e)throw e;return Response.json({ok:true,request_key:key},{headers:cors});
}catch(e){return Response.json({error:e instanceof Error?e.message:'Error interno'},{status:500,headers:cors});}});

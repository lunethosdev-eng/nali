import { createClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5";

const cors = {"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
async function googleToken(sa:{client_email:string;private_key:string;token_uri?:string}) {
  const uri=sa.token_uri??"https://oauth2.googleapis.com/token";
  const key=await importPKCS8(sa.private_key,"RS256");
  const assertion=await new SignJWT({scope:"https://www.googleapis.com/auth/firebase.messaging"}).setProtectedHeader({alg:"RS256",typ:"JWT"}).setIssuer(sa.client_email).setSubject(sa.client_email).setAudience(uri).setIssuedAt().setExpirationTime("1h").sign(key);
  const res=await fetch(uri,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded"},body:new URLSearchParams({grant_type:"urn:ietf:params:oauth:grant-type:jwt-bearer",assertion})});
  const body=await res.json(); if(!res.ok||!body.access_token) throw new Error("Google OAuth token failed"); return body.access_token as string;
}
Deno.serve(async(req)=>{
  if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
  if(req.method!=="POST") return Response.json({error:"Method not allowed"},{status:405,headers:cors});
  try {
    const authorization=req.headers.get("Authorization"); if(!authorization) return Response.json({error:"Unauthorized"},{status:401,headers:cors});
    const url=Deno.env.get("SUPABASE_URL")!, anon=Deno.env.get("SUPABASE_ANON_KEY")!, service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const caller=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
    const {data:{user},error:authError}=await caller.auth.getUser(); if(authError||!user) return Response.json({error:"Unauthorized"},{status:401,headers:cors});
    const {conversation_id}=await req.json(); if(typeof conversation_id!=="string"||conversation_id.length>64) return Response.json({error:"Invalid conversation_id"},{status:400,headers:cors});
    const admin=createClient(url,service,{auth:{persistSession:false}});
    const {data:membership}=await admin.from("conversation_members").select("user_id").eq("conversation_id",conversation_id).eq("user_id",user.id).maybeSingle();
    if(!membership) return Response.json({error:"Not a conversation member"},{status:403,headers:cors});
    const {data:members,error:membersError}=await admin.from("conversation_members").select("user_id").eq("conversation_id",conversation_id).neq("user_id",user.id); if(membersError) throw membersError;
    const ids=(members??[]).map((m:any)=>m.user_id); if(!ids.length) return Response.json({sent:0,reason:"no_recipients"},{headers:cors});
    const {data:tokens,error:tokenError}=await admin.from("user_push_tokens").select("user_id,fcm_token").in("user_id",ids); if(tokenError) throw tokenError;
    if(!tokens?.length) return Response.json({sent:0,reason:"no_registered_tokens"},{headers:cors});
    const raw=Deno.env.get("FCM_SERVICE_ACCOUNT_JSON"); if(!raw) throw new Error("FCM_SERVICE_ACCOUNT_JSON is not configured");
    const sa=JSON.parse(raw), access=await googleToken(sa), results=[];
    for(const row of tokens) {
      if(!row.fcm_token) continue;
      const response=await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,{method:"POST",headers:{"Authorization":`Bearer ${access}`,"Content-Type":"application/json"},body:JSON.stringify({message:{token:row.fcm_token,notification:{title:"Nuevo mensaje en Nali",body:"Tienes un mensaje nuevo."},data:{type:"private_message",conversation_id},android:{priority:"HIGH",ttl:"86400s",notification:{channel_id:"nali_messages",click_action:"FLUTTER_NOTIFICATION_CLICK",tag:`nali-chat-${conversation_id}`}},apns:{headers:{"apns-push-type":"alert","apns-priority":"10"},payload:{aps:{sound:"default","thread-id":`nali-chat-${conversation_id}`}}}}})});
      const result=await response.json(); results.push({user_id:row.user_id,ok:response.ok}); if(!response.ok) console.error("FCM message delivery failed",response.status,result);
    }
    return Response.json({sent:results.filter(r=>r.ok).length,attempted:results.length},{headers:cors});
  } catch(error) { console.error("nali-message-push",error); return Response.json({error:"Unable to send message notification"},{status:500,headers:cors}); }
});

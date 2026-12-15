// Run with Node 24 and the server dependencies installed in each checkout.
// node tools/benchmark-mentions.mjs path/to/before path/to/after
// This creates a synthetic SQLite database and binds only to loopback.
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const [base, candidate] = process.argv.slice(2);
if (!base || !candidate) throw Error('Provide two server directories');
const load = (dir, file) => import(pathToFileURL(resolve(dir, file)).href);
const { openDatabase } = await load(base, 'db.mjs');
const { liveKit } = await load(base, 'livekit.mjs');
const { createApp: before } = await load(base, 'app.mjs');
const { createApp: after } = await load(candidate, 'app.mjs');
const db=openDatabase(':memory:');

 let calls=0;
 const prepare=db.prepare.bind(db);
 db.prepare=sql=>{const s=prepare(sql);for(const n of ['all','get','iterate','run']){
  const fn=s[n].bind(s);s[n]=(...args)=>{calls++;return fn(...args)};
 }return s};
 const voice=liveKit({});
voice.occupants=async rooms=>new Map(rooms.map((r,i)=>[r,['u'+i%150,'u'+(i+1)%150,'u'+i%150]]));
const servers=[before,after].map(create=>create({db,liveKit:voice}).listen(0,'127.0.0.1'));
await Promise.all(servers.map(s=>once(s,'listening')));
const urls=servers.map(s=>'http://127.0.0.1:'+s.address().port+'/api/');
const sql=(query,...params)=>db.prepare(query).run(...params);
try {
  const {token,user}=await(await fetch(urls[0]+'signup',{method:'POST',headers:{'content-type':'application/json'},
    body:JSON.stringify({username:'benchmark',password:'only-local',email:'benchmark@example.com'})})).json();
  const me=user.id;
  const grants=['manage_messages','admin','manage_channels','','kick','ban',''];
  db.exec('BEGIN');
  for(let i=0;i<150;i++){
    const g='g'+i,u='u'+i,r='r'+i,cat='cat'+i;
    sql('INSERT INTO users (id,username,email,password,created_at) VALUES (?,?,?,?,1)',u,'tester'+i,i+'@example.com','x');
    sql("INSERT INTO groups(id,name,kind,owner_id,invite_code,created_at) VALUES(?,?,'server',?,?,1)",g,'Test '+i,i%19===0?me:u,'iv'+i);
    for (const id of [me,u]) sql('INSERT INTO members(group_id,user_id,joined_at) VALUES(?,?,?)',g,id,i+1);
    sql("INSERT INTO roles(id,group_id,name,color,position,created_at,permissions) VALUES(?,?,'Member',0,1,1,?)",r,g,grants[i%7]);
    if(i%3)sql('INSERT INTO member_roles VALUES(?,?,?)',r,g,me);
    sql("INSERT INTO categories(id,group_id,name,position,created_at,view_roles) VALUES(?,?,'Category',1,1,?)",cat,g,[null,'',r][i%3]);
    for(let j=0;j<12;j++){
      const id=g+'-'+j,roles=[null,'',r,null][(i+j)%4],category=j%2?null:cat;
      sql("INSERT INTO rooms(id,group_id,name,position,created_at,view_roles,category_id) VALUES(?,?,'Voice',?,1,?,?)",'v'+id,g,j,roles,category);
      sql("INSERT INTO channels(id,group_id,name,kind,created_at,view_roles,category_id) VALUES(?,?,'Chat',?,1,?,?)",id,g,['text','audit','updates','rules'][j%4],roles,category);
      if((j+i)%3===0)sql("INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES(?,?,?,'@benchmark hello',?)",'m'+id,id,u,1+i+j);
    }
  }
  db.exec('COMMIT');
  const get=async (base,endpoint='groups')=>{
    const r=await fetch(base+endpoint,{headers:{authorization:'Bearer '+token}});
    assert.equal(r.status,200);const data=await r.json();if(endpoint!=='groups')return data;assert.equal(data.groups.length,150);return data.groups;
  };
  for(let round=0;round<6;round++){
    if(round===1)db.exec("UPDATE roles SET permissions='' WHERE position=1");
    if(round===2)db.exec("DELETE FROM member_roles");
    if(round===3)db.exec("UPDATE categories SET view_roles=NULL");
    if(round===4)db.exec("UPDATE channels SET view_roles='';UPDATE rooms SET view_roles=''");
    if(round===5)db.exec("UPDATE channels SET view_roles=NULL;UPDATE rooms SET view_roles=NULL");
    const a=await get(urls[0]),b=await get(urls[1]);
    assert.deepEqual(b,a);

    for (const endpoint of ['me/mentions','me/mentions?groupId=g11','me/mentions?beforeSeq=140']){
      const old=await get(urls[0],endpoint),next=await get(urls[1],endpoint);
      assert.deepEqual(next,old);
    }
    if (round===0 || round===5) for (const endpoint of ['me/mentions','groups']) {
      for (const base of urls) {
        const times=[];
        for(let i=0;i<24;i++){calls=0;const start=performance.now();await get(base,endpoint);if(i>=5)times.push(performance.now()-start)}
        console.log({round, endpoint, version:urls.indexOf(base) ? 'after' : 'before', calls, medianMs:times.sort((a,b)=>a-b)[9].toFixed(2)});
      }
    }
    console.log('Matching lists',round,b.length,b.filter(g=>g.voice).length,b.filter(g=>g.mentions).length);
  }
}finally{for(const s of servers){s.closeAllConnections();s.close()}db.close()}

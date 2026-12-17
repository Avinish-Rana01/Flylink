import {test} from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {WebSocket} from 'ws';
import {signaling} from '../src/server.ts';

test('two guests, one use only, no arbitrary payload forwarding',async t=>{
 const server=signaling();
 server.listen(0,'127.0.0.1');
 await once(server,'listening');
 t.after(()=>server.close());
 async function connect(){
   const ws=new WebSocket('ws://127.0.0.1:'+(server.address() as AddressInfo).port+'/pair');
   t.after(()=>ws.terminate());
   await once(ws,'open');
   return ws;
 }
 const a=await connect(), b=await connect(), c=await connect();
 a.send('{"type":"create"}');
 const {code}=JSON.parse((await once(a,'message'))[0].toString());
 assert.match(code,/^\d{6}$/);
 const join=JSON.stringify({type:'join',code});
 b.send(join);
 await Promise.all([once(a,'message'),once(b,'message')]);
 c.send(join);
 assert.equal((await once(c,'close'))[0],1008);
 a.send('{"type":"offer","sdp":"test"}');
 assert.equal(JSON.parse((await once(b,'message'))[0].toString()).sdp,'test');
 b.send('{"type":"file"}');
 assert.equal((await once(b,'close'))[0],1008);
});
test('expired code cannot be redeemed',async t=>{
 const server=signaling(0);
 server.listen(0,'127.0.0.1');
 await once(server,'listening');
 t.after(()=>server.close());
 const url='ws://127.0.0.1:'+(server.address() as AddressInfo).port+'/pair';
 const a=new WebSocket(url), b=new WebSocket(url);
 t.after(()=>{a.terminate();b.terminate()});
 await Promise.all([once(a,'open'),once(b,'open')]);
 a.send('{"type":"create"}');
 const {code}=JSON.parse((await once(a,'message'))[0].toString());
 b.send(JSON.stringify({type:'join',code}));
 assert.equal((await once(b,'close'))[0],1008);
});
test('health endpoint returns 200 and unknown routes return 404',async t=>{
 const server=signaling();
 server.listen(0,'127.0.0.1');
 await once(server,'listening');
 t.after(()=>server.close());
 const port=(server.address() as AddressInfo).port;
 const health=await fetch(`http://127.0.0.1:${port}/health`);
 assert.equal(health.status,200);
 const missing=await fetch(`http://127.0.0.1:${port}/unknown`);
 assert.equal(missing.status,404);
});
test('malformed JSON and binary frames are closed with 1008',async t=>{
 const server=signaling();
 server.listen(0,'127.0.0.1');
 await once(server,'listening');
 t.after(()=>server.close());
 const url='ws://127.0.0.1:'+(server.address() as AddressInfo).port+'/pair';
 const a=new WebSocket(url), b=new WebSocket(url);
 t.after(()=>{a.terminate();b.terminate()});
 await Promise.all([once(a,'open'),once(b,'open')]);
 a.send('{not-json');
 assert.equal((await once(a,'close'))[0],1008);
 b.send(Buffer.from([1,2,3]));
 assert.equal((await once(b,'close'))[0],1008);
});

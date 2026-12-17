import { createServer } from 'node:http';
import { randomInt, createHmac, randomUUID } from 'node:crypto';
import { WebSocket, WebSocketServer } from 'ws';

type Session = { other?: WebSocket, code?: string, expires: number, messages: number, address: string };
export function signaling(ttl = 300000) {
  const rooms = new Map<string, WebSocket>();
  const sessions = new Map<WebSocket, Session>();
  const attempts = new Map<string, {until:number, count:number}>();
  const http = createServer((req,res) => {
    res.writeHead(req.url === '/health' ? 200 : 404).end();
  });
  const server = new WebSocketServer({server:http, path:'/pair',maxPayload:65536,perMessageDeflate:false});
  function send(ws:WebSocket, data:object) {
    if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(data));
  }
  function ice() {
    const secret=process.env.TURN_SECRET, host=process.env.TURN_HOST;
    if (!secret || !host) return [];
    const username = (Math.floor(Date.now()/1000)+3600)+':'+randomUUID();
    const credential=createHmac('sha1',secret).update(username).digest('base64');
    return [{urls:['stun:'+host+':3478']},{urls:['turn:'+host+':3478?transport=udp','turn:'+host+':3478?transport=tcp'],username,credential}];
  }
  function cleanup(ws: WebSocket) {
    const s=sessions.get(ws);
    if(!s)return;
    sessions.delete(ws);
    if(s.code && rooms.get(s.code)===ws) rooms.delete(s.code);
    s.other?.close();
  }
  server.on('connection',(ws,req)=>{
    // Only trust the header behind our own loopback reverse proxy.
    const address=(process.env.TRUST_PROXY==='1' && req.headers['x-real-ip']?.toString()) || req.socket.remoteAddress || 'local';
    const limit=attempts.get(address);
    if(!limit || limit.until<=Date.now()) attempts.set(address,{until:Date.now()+60000,count:1});
    else if(++limit.count>20) return ws.close(1008,'Slow down');
    if(sessions.size>=2000)return ws.close(1013,'Busy');
    const s: Session={expires:Date.now()+10000,messages:0,address};
    sessions.set(ws,s);
    ws.on('error',()=>ws.terminate());
    ws.on('close',()=>cleanup(ws));
    ws.on('message',(bytes,binary)=>{
      try {
        if(binary || ++s.messages>300 || s.expires<=Date.now()) throw Error();
        const msg=JSON.parse(bytes.toString());
        if(s.other){
          if(!['offer','answer','candidate'].includes(msg.type))throw Error();
          send(s.other,msg);
        } else if(s.messages===1 && msg.type==='create'){
          let code:string;
          do {code=String(randomInt(100000,1000000))} while(rooms.has(code));
          s.code=code;
          s.expires=Date.now()+ttl;
          rooms.set(code,ws);
          send(ws,{type:'room',code});
        } else if(s.messages===1 && msg.type==='join'){
          const host=rooms.get(msg.code), h=host && sessions.get(host);
          if(!host || !h || h.expires<=Date.now() || host===ws)throw Error();
          rooms.delete(msg.code);
          s.other=host;
          h.other=ws;
          s.expires=h.expires=Date.now()+120000;
          send(ws,{type:'ready',ice:ice()});
          send(host,{type:'ready',ice:ice()});
        } else throw Error();
      } catch {ws.close(1008,'Invalid or expired request')}
    });
  });
  const tick=setInterval(()=>{
    for(const [ws,s] of sessions) if(s.expires<=Date.now()){cleanup(ws);ws.terminate()}
    for(const [ip,r] of attempts) if(r.until<Date.now()) attempts.delete(ip);
  },1000);
  tick.unref();
  http.on('close',()=>clearInterval(tick));
  return http;
}
if(import.meta.main) signaling().listen(Number(process.env.PORT || 8787),process.env.HOST || '127.0.0.1');

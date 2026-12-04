'use strict';
const net=require('node:net');
const tls=require('node:tls');
const https=require('node:https');
const {loadTlsOptions}=require('./tls-options');
// Device uses direct MQTT TLS. Operator uses TLS TCP or MQTT over WSS.
function transportAllowed(role,mqttTls,webTls){
  if(role==='device')return mqttTls;
  if(role==='operator')return mqttTls||webTls;
  return ['controller','integration'].includes(role);
}
function permitted(role,action,topic,base){
  if(typeof topic!=='string'||topic.startsWith('$')||topic.includes('\0'))return false;
  const suffix=topic.startsWith(base+'/')?topic.slice(base.length+1):null;
  if(role==='integration'&&(topic.startsWith(base.split('/')[0]+'/ha/')||topic==='homeassistant/status'))return true;
  if(suffix===null)return false;
  if(action==='subscribe'){
    if(role==='controller')return ['sensor/#','status','actuator/+/state','controller/actuator/+/cmd','actuator/+/cmd','controller/mode/cmd','controller/temperature/cmd','environment/state'].includes(suffix);
    if(role==='device')return ['actuator/+/cmd','actuator/light/cmd','actuator/ac/cmd','controller/mode','environment/cmd'].includes(suffix);
    return ['operator','integration'].includes(role);
  }
  if(role==='device')return /^(sensor\/(temp_humid|light|motion)|status|actuator\/(light|ac)\/state|environment\/state)$/.test(suffix);
  if(role==='controller')return /^(actuator\/(light|ac)\/cmd|controller\/(mode|state|status)|environment\/cmd)$/.test(suffix);
  return ['operator','integration'].includes(role)&&/^(controller\/actuator\/(light|ac)\/cmd|controller\/(mode|temperature)\/cmd)$/.test(suffix);
}
async function startBroker({config,database}){
  const {WebSocketServer,createWebSocketStream}=require('ws');
  // Read and validate TLS credentials before opening any listener. Never fall back.
  const tlsOptions=loadTlsOptions(config);
  const secureWebStreams=new WeakSet();
  const {Aedes}=await import('aedes');
  const broker=await Aedes.createBroker({heartbeatInterval:60000});
  broker.authenticate=(client,username,password,done)=>{
    try{
      const person=database.verifyUser(username,password?.toString('utf8'));
      const mqttTls=client.conn instanceof tls.TLSSocket && client.conn.encrypted===true;
      const webTls=secureWebStreams.has(client.conn);
      const ok=!!person&&transportAllowed(person.role,mqttTls,webTls);
      const detail=person&&!ok?'transport forbidden for '+person.role:(mqttTls?'TLS':webTls?'WSS':'non-TLS');
      database.audit('mqtt-login',username,ok,detail);
      if(ok)client.iotRole=person.role;
      done(null,!!ok);
    }catch(error){done(error,false);}
  };
  broker.authorizePublish=(client,packet,done)=>{
    if(!client)return done();
    if(permitted(client.iotRole,'publish',packet.topic,config.baseTopic))return done();
    database.audit('mqtt-denied',client.id,false,'publish '+packet.topic);done(new Error('MQTT topic forbidden'));
  };
  broker.authorizeSubscribe=(client,sub,done)=>{
    const ok=permitted(client.iotRole,'subscribe',sub.topic,config.baseTopic);
    if(!ok)database.audit('mqtt-denied',client.id,false,'subscribe '+sub.topic);
    done(null,ok?sub:null);
  };
  broker.on('clientError',()=>{});broker.on('connectionError',()=>{});
  for(const row of database.retainedMessages())await new Promise((resolve,reject)=>broker.publish({topic:row.topic,payload:Buffer.from(row.payload),qos:row.qos,retain:true},e=>e?reject(e):resolve()));
  broker.on('publish',packet=>{if(packet.retain&&packet.topic.startsWith(config.baseTopic+'/'))database.retained(packet.topic,packet.payload,packet.qos||0);});
  const tcp=net.createServer(broker.handle),web=https.createServer(tlsOptions,(req,res)=>{res.writeHead(404);res.end();});
  const secureTcp=tls.createServer(tlsOptions,broker.handle);
  const tlsSockets=new Set();
  for(const server of [secureTcp,web]){
    server.on('connection',socket=>{tlsSockets.add(socket);socket.once('close',()=>tlsSockets.delete(socket));});
    server.on('tlsClientError',(error,socket)=>{console.warn('MQTT TLS/WSS handshake failed:',error.code||error.message);socket.destroy();});
  }
  const ws=new WebSocketServer({server:web,path:'/mqtt',maxPayload:1024*1024});
  ws.on('connection',(socket,request)=>{
    if(request.socket.encrypted!==true){socket.terminate();return;}
    const stream=createWebSocketStream(socket);secureWebStreams.add(stream);
    stream.on('error',()=>{});broker.handle(stream);
  });
  const listen=(server,port)=>new Promise((resolve,reject)=>{server.once('error',reject);server.listen(port,'127.0.0.1',()=>{server.off('error',reject);resolve();});});
  const listeners=[tcp,web,secureTcp];
  const closeListeners=()=>Promise.all(listeners.filter(server=>server.listening).map(server=>new Promise(resolve=>server.close(resolve))));
  const destroyTlsSockets=()=>{for(const socket of tlsSockets)socket.destroy();};
  try{await listen(tcp,config.mqtt.port);await listen(web,config.mqtt.wsPort);await listen(secureTcp,config.mqtt.tlsPort);}
  catch(error){for(const socket of ws.clients)socket.terminate();destroyTlsSockets();await broker.close();await closeListeners();ws.close();throw error;}
  return {broker,close:async()=>{for(const socket of ws.clients)socket.terminate();destroyTlsSockets();await broker.close();await closeListeners();ws.close();}};
}
module.exports={startBroker,permitted,transportAllowed};

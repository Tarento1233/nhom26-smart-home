"""Real HTTP/MQTT rejection tests against the isolated E2E service."""
import json
import os
from pathlib import Path
import ssl
import socket
import threading
import uuid
from urllib.request import Request, build_opener, HTTPRedirectHandler, HTTPSHandler
from urllib.error import HTTPError
import paho.mqtt.client as mqtt

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

def http(url, path, body=None, headers=None):
    data = None if body is None else json.dumps(body).encode()
    req = Request(url+path, data=data, headers={"Content-Type":"application/json", **(headers or {})})
    try:
        ca=Path(os.environ.get("IOT_MQTT_TLS_DIR",Path(__file__).resolve().parents[1]/"node_red/data/tls"))/"ca-cert.pem"
        response = build_opener(NoRedirect, HTTPSHandler(context=ssl.create_default_context(cafile=str(ca)))).open(req, timeout=5)
    except HTTPError as error:
        response = error
    return response.code, response.headers, response.read().decode('utf-8')

def verify_security(url, config, check, tls_port, tls_dir):
    status, headers, _ = http(url, '/dashboard/room')
    check('Dashboard requires login', status==302 and headers['Location']=='/login')
    for path in ['/api/status','/api/history','/api/log.csv','/api/database','/api/mqtt-config.js']:
        check('Unauthenticated access is denied: '+path, http(url,path)[0]==401)
    check('Wrong web password is rejected',http(url,'/login',{'username':config['web']['username'],'password':'wrong'})[0]==401)
    status, headers, _ = http(url,'/login',config['web'])
    cookie=headers.get('Set-Cookie','').split(';')[0]
    check('Login creates a protected session cookie',status==200 and 'HttpOnly' in headers['Set-Cookie'] and 'SameSite=Strict' in headers['Set-Cookie'] and '; Secure' in headers['Set-Cookie'])
    check('Session can read SQLite summary',http(url,'/api/database',headers={'Cookie':cookie})[0]==200)
    check('Foreign-origin control is rejected',http(url,'/api/control',{'kind':'mode','value':'AUTO'},{'Cookie':cookie,'Origin':'https://outside.invalid'})[0]==403)
    http(url,'/logout',{}, {'Cookie':cookie})
    check('Logout invalidates the saved session',http(url,'/api/status',headers={'Cookie':cookie})[0]==401)
    # Keep a second session to prove it survives the server restart.
    _, headers, _=http(url,'/login',config['web'])
    saved_cookie=headers['Set-Cookie'].split(';')[0]

    def probe(account=None, subscribe=None, publish=None, websocket=False, secure=False):
        connected=threading.Event();finished=threading.Event();result={}
        client=mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,client_id='security-'+uuid.uuid4().hex[:10],transport='websockets' if websocket else 'tcp',reconnect_on_failure=False)
        if account: client.username_pw_set(account['username'],account['password'])
        if websocket: client.ws_set_options(path='/mqtt')
        if secure: client.tls_set(ca_certs=str(tls_dir/'ca-cert.pem'))
        def on_connect(c,u,f,reason,p):
            result['connect']=reason.value;connected.set()
            if reason.is_failure: finished.set()
            elif subscribe: c.subscribe(subscribe,qos=1)
            elif publish: c.publish(publish,'{"presence":1}',qos=1)
            else: finished.set()
        def on_subscribe(c,u,mid,reasons,p):
            result['subscribe']=[r.value for r in reasons];finished.set()
        def on_disconnect(c,u,f,reason,p):
            result['disconnect']=True;finished.set()
        client.on_connect=on_connect;client.on_subscribe=on_subscribe;client.on_disconnect=on_disconnect
        client.connect('127.0.0.1',config['mqtt']['wsPort'] if websocket else tls_port if secure else config['mqtt']['port'],30)
        client.loop_start()
        try:
            assert connected.wait(5),'MQTT CONNACK timed out'
            assert finished.wait(5),'MQTT authorization response timed out'
            return result
        finally:
            client.disconnect();client.loop_stop()
    device=next(a for a in config['accounts'] if a['role']=='device')
    operator=next(a for a in config['accounts'] if a['role']=='operator')
    check('Anonymous MQTT connection is rejected',probe()['connect']!=0)
    check('Wrong MQTT password is rejected over TLS',probe({**device,'password':'wrong'},secure=True)['connect']!=0)
    check('Device plaintext TCP is rejected',probe(device)['connect']!=0)
    check('Device WSS is rejected (direct MQTT TLS required)',probe(device,websocket=True,secure=True)['connect']!=0)
    check('Operator plaintext TCP is rejected',probe(operator)['connect']!=0)
    # Plain WS handshake must never succeed on the WSS listener.
    with socket.create_connection(('127.0.0.1',config['mqtt']['wsPort']),timeout=5) as raw:
        raw.sendall(b'GET /mqtt HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n')
        try: response=raw.recv(4096)
        except ConnectionResetError: response=b''
        check('Plain WS handshake rejected',b'101 Switching Protocols' not in response)
    check('Device authenticates over verified TLS',probe(device,secure=True)['connect']==0)
    check('Device cannot subscribe outside its room over TLS',probe(device,subscribe='another/room/#',secure=True)['subscribe']==[128])
    try:
        wrong_trust=mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
        wrong_trust.tls_set_context(ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT))  # Deliberately empty trust store.
        wrong_trust.connect('127.0.0.1',tls_port,30)
    except ssl.SSLCertVerificationError:
        check('Untrusted broker CA fails the TLS handshake')
    else:
        wrong_trust.disconnect()
        raise AssertionError('Unexpected trust of private lab CA')
    for port in (config['mqtt']['wsPort'], int(url.rsplit(':',1)[-1])):
        # An explicitly empty trust store must reject the lab certificate.
        try:
            with socket.create_connection(('127.0.0.1',port),timeout=5) as raw:
                with ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT).wrap_socket(raw,server_hostname='127.0.0.1'):
                    pass
        except ssl.SSLCertVerificationError:
            check(f'Untrusted CA rejected on TLS endpoint {port}')
        else:
            raise AssertionError(f'Unexpected trust on port {port}')
    check('WSS MQTT authenticates the voice account',probe(operator,websocket=True,secure=True)['connect']==0)
    code,_,script=http(url,'/api/mqtt-config.js',headers={'Cookie':saved_cookie})
    check('Voice config advertises WSS only',code==200 and 'wss://' in script and '"ws://' not in script)
    result=probe(operator,publish=config['baseTopic']+'/sensor/motion',websocket=True,secure=True)
    check('Voice account cannot forge sensor data',result.get('disconnect') is True)
    return saved_cookie

def verify_database(url, request, saved_cookie, check):
    check('Web session survives service restart',http(url,'/api/database',headers={'Cookie':saved_cookie})[0]==200)
    summary=request('/api/database')
    check('SQLite contains telemetry and authentication audit',summary['driver']=='SQLite' and summary['records']>5 and summary['authEvents']>5 and summary['users']==5)
    history=request('/api/history?limit=5')
    check('History SQL limit and event filters work',len(history)<=5 and all(r['event']=='sensor:temp_humid' for r in request('/api/history?event=sensor%3Atemp_humid&limit=3')))
    try:
        request('/api/history?limit=501')
        raise AssertionError('Oversized history query must fail')
    except HTTPError as error:
        check('Invalid database query returns HTTP 400',error.code==400)

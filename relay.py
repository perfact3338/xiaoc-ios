# a pretend relay, for the test when the app is built
import http.server,json,struct
fr=lambda k,b:k+struct.pack('<I',len(b))+b
lost=[0]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(s):
        d=s.rfile.read(int(s.headers['Content-Length'])); n=struct.unpack('<I',d[:4])[0]; o=json.loads(d[4:4+n]); pcm=d[4+n:]; k=o['kind']
        print('RELAY',k,o.get('phone'),round(len(pcm)/32000,1),'s',flush=True)
        if k=='called' and not lost[0]: lost[0]=1; print('RELAY lost',flush=True); s.close_connection=True; s.connection.shutdown(2); return
        ok=s.headers.get('X-Device-Key')=='test'; s.send_response(200 if ok else 401); s.send_header('X-Voice','V1')
        if k in('after','follow','called'): s.send_header('X-User-Text',k)
        b=b'\0'*9600 if k=='say' else fr(b'T',('慢慢想，我在。' if k=='silence' else '好，收到。').encode())+fr(b'A',b'\0'*9601)+fr(b'A',b'\0'*6399)+(fr(b'U',json.dumps({'type':'navigate','url':'https://www.google.com/maps/dir/?api=1','what':'台中車站'}).encode()) if len(pcm)>32000*10 else fr(b'U',json.dumps({'type':'play_music','url':'https://www.youtube.com/watch?v=abcdefghijk','note':'ok','what':'稻香'}).encode()) if len(pcm)>32000*6 else b'')
        s.send_header('Content-Length',str(len(b))); s.end_headers(); s.wfile.write(b)
    def log_message(s,*a): pass
http.server.ThreadingHTTPServer(('127.0.0.1',8099),H).serve_forever()

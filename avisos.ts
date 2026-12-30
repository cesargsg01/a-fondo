// A fondo: envía los avisos pendientes (Web Push, RFC 8291 y 8292). Función «avisos» de Supabase, sin verificación JWT:
// solo atiende a quien trae la llave que guarda la base de datos. Los avisos nunca llevan preguntas ni respuestas.
const enc = new TextEncoder();
const b64 = (u: Uint8Array) => btoa(String.fromCharCode(...u)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const un64 = (s: string) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));
const cat = (...a: Uint8Array[]) => { const o = new Uint8Array(a.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of a) { o.set(x, i); i += x.length; } return o; };
const EC = {name: 'ECDH', namedCurve: 'P-256'}, DS = {name: 'ECDSA', namedCurve: 'P-256'};

async function hkdf(salt: Uint8Array, ikm: Uint8Array, info: Uint8Array, n: number) {
  const k = await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({name: 'HKDF', hash: 'SHA-256', salt, info}, k, n * 8));
}
export async function cifrar(texto: string, p256dh: string, auth: string) {
  const ua = un64(p256dh), yo = await crypto.subtle.generateKey(EC, true, ['deriveBits']) as CryptoKeyPair;
  const pub = new Uint8Array(await crypto.subtle.exportKey('raw', yo.publicKey));
  const comun = new Uint8Array(await crypto.subtle.deriveBits({name: 'ECDH', public: await crypto.subtle.importKey('raw', ua, EC, false, [])}, yo.privateKey, 256));
  const ikm = await hkdf(un64(auth), comun, cat(enc.encode('WebPush: info\0'), ua, pub), 32), salt = crypto.getRandomValues(new Uint8Array(16));
  const cek = await hkdf(salt, ikm, enc.encode('Content-Encoding: aes128gcm\0'), 16), iv = await hkdf(salt, ikm, enc.encode('Content-Encoding: nonce\0'), 12);
  const k = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt']);
  const c = new Uint8Array(await crypto.subtle.encrypt({name: 'AES-GCM', iv}, k, cat(enc.encode(texto), new Uint8Array([2]))));
  return cat(salt, new Uint8Array([0, 0, 16, 0, 65]), pub, c);
}
export async function firma(endpoint: string, v: {pub: string, priv: string}) {
  const p = un64(v.pub), k = await crypto.subtle.importKey('jwk', {kty: 'EC', crv: 'P-256', x: b64(p.slice(1, 33)), y: b64(p.slice(33)), d: v.priv}, DS, false, ['sign']);
  const j = (o: unknown) => b64(enc.encode(JSON.stringify(o)));
  const t = j({typ: 'JWT', alg: 'ES256'}) + '.' + j({aud: new URL(endpoint).origin, exp: Math.floor(Date.now() / 1000) + 43200, sub: 'https://cesargsg01.github.io/a-fondo/'});
  return `vapid t=${t}.${b64(new Uint8Array(await crypto.subtle.sign({name: 'ECDSA', hash: 'SHA-256'}, k, enc.encode(t))))}, k=${v.pub}`;
}
export async function claves() {
  const k = await crypto.subtle.generateKey(DS, true, ['sign']) as CryptoKeyPair;
  return {p_pub: b64(new Uint8Array(await crypto.subtle.exportKey('raw', k.publicKey))), p_priv: (await crypto.subtle.exportKey('jwk', k.privateKey)).d};
}
const TEXTO: Record<string, string> = {
  descubrir: 'Ya puedes ver su respuesta.', toca: 'Te ha dejado algo para contestar.', comentario: 'Hay un comentario nuevo.',
  recordar: '¿Un rato de A fondo hoy? Con una pregunta basta.', prueba: 'Los avisos funcionan en este dispositivo.'
};

export async function atender(req: Request, URLB: string, KEY: string) {
  const rpc = async (fn: string, body: unknown) => {
    const r = await fetch(`${URLB}/rest/v1/rpc/${fn}`, {method: 'POST', headers: {'Content-Type': 'application/json', apikey: KEY, ...(KEY.startsWith('ey') ? {Authorization: `Bearer ${KEY}`} : {})}, body: JSON.stringify(body)});
    if (!r.ok) throw new Error(`${fn}: ${r.status}`);
    const t = await r.text(); return t ? JSON.parse(t) : null;
  };
  const lista = await rpc('srv_af_sacar', {p_llave: req.headers.get('x-llave') || ''});
  if (!lista) return new Response('no', {status: 401});
  let v = await rpc('srv_af_vapid', {p_pub: null, p_priv: null});
  if (!v.pub) v = await rpc('srv_af_vapid', await claves());
  const out = await Promise.all(lista.map(async (s: {id: number, endpoint: string, p256dh: string, auth: string, tipo: string}) => {
    try {
      const r = await fetch(s.endpoint, {method: 'POST', body: await cifrar(JSON.stringify({b: TEXTO[s.tipo]}), s.p256dh, s.auth), signal: AbortSignal.timeout(10000),
        headers: {'Content-Type': 'application/octet-stream', 'Content-Encoding': 'aes128gcm', TTL: '43200', Urgency: 'normal', Authorization: await firma(s.endpoint, v)}});
      await r.body?.cancel();
      if (r.status === 404 || r.status === 410) await rpc('srv_af_baja', {p_id: s.id});
      if (!r.ok) console.log('aviso rechazado', s.tipo, r.status);
      return r.status;
    } catch (e) { console.log('aviso sin enviar', s.tipo, String(e)); return 0; }
  }));
  return Response.json({enviados: out});
}
// @ts-ignore: Deno solo existe en Supabase
if (typeof Deno !== 'undefined') {
  // @ts-ignore
  const env = (k: string) => Deno.env.get(k) || '';
  const llave = () => env('SUPABASE_SERVICE_ROLE_KEY') || JSON.parse(env('SUPABASE_SECRET_KEYS') || '{}').default || '';
  // @ts-ignore
  Deno.serve(async (req: Request) => { try { return await atender(req, env('SUPABASE_URL'), llave()); } catch (e) { console.log(String(e)); return new Response('error', {status: 500}); } });
}

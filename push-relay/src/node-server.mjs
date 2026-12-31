import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { handleRelayRequest } from './worker.mjs';

const PORT = Number(process.env.PORT || 8787);
const DATA_FILE = process.env.DATA_FILE || path.resolve(process.cwd(), '.data', 'channels.json');
const RELAY_SECRET = process.env.RELAY_SECRET || '';
const KV_ENC_KEY = process.env.KV_ENC_KEY || '';
const VAPID_PUBLIC_KEY = process.env.VAPID_PUBLIC_KEY || '';
const VAPID_PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY || '';
const VAPID_SUBJECT = process.env.VAPID_SUBJECT || 'mailto:push@ghostgram.app';

function createFileStore(filePath) {
  const dir = path.dirname(filePath);
  fs.mkdirSync(dir, { recursive: true });
  let map = {};
  if (fs.existsSync(filePath)) {
    try {
      map = JSON.parse(fs.readFileSync(filePath, 'utf8'));
    } catch {
      map = {};
    }
  }
  return {
    async get(key) {
      return Object.prototype.hasOwnProperty.call(map, key) ? map[key] : null;
    },
    async put(key, value) {
      map[key] = value;
      fs.writeFileSync(filePath, JSON.stringify(map, null, 2), 'utf8');
    },
  };
}

const store = createFileStore(DATA_FILE);

const server = http.createServer(async (req, res) => {
  try {
    const chunks = [];
    for await (const chunk of req) {
      chunks.push(chunk);
    }
    const body = Buffer.concat(chunks);
    const proto = req.headers['x-forwarded-proto'] || 'http';
    const origin = `${proto}://${req.headers.host || `localhost:${PORT}`}`;
    const webRequest = new Request(`${origin}${req.url || '/'}`, {
      method: req.method,
      headers: req.headers,
      body: ['GET', 'HEAD'].includes(req.method || 'GET') ? undefined : body,
    });

    const webResponse = await handleRelayRequest(webRequest, {
      store,
      relaySecret: RELAY_SECRET,
      kvEncKey: KV_ENC_KEY,
      vapidPublicKey: VAPID_PUBLIC_KEY,
      vapidPrivateKey: VAPID_PRIVATE_KEY,
      vapidSubject: VAPID_SUBJECT,
    });

    res.statusCode = webResponse.status;
    webResponse.headers.forEach((value, key) => res.setHeader(key, value));
    const resBuf = Buffer.from(await webResponse.arrayBuffer());
    res.end(resBuf);
  } catch (err) {
    res.statusCode = 500;
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ ok: false, error: String(err.message || err) }));
  }
});

server.listen(PORT, () => {
  console.log(`[GhostGram v2 Push Relay] Listening on http://0.0.0.0:${PORT}`);
});

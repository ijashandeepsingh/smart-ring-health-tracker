#!/usr/bin/env node
// Static server for the web app, no dependencies.
//
// Plain HTTP:   node serve.mjs            -> http://localhost:8080
// HTTPS (LAN):  TLS_CERT=cert.pem TLS_KEY=key.pem PORT=8443 node serve.mjs
//
// Web Bluetooth needs a secure context: https:// or http://localhost. An iPhone reaching your Mac
// over the LAN therefore needs HTTPS. See README.md.
import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), 'web');
const cert = process.env.TLS_CERT;
const key = process.env.TLS_KEY;
const useTls = Boolean(cert && key);
const port = Number(process.env.PORT || (useTls ? 8443 : 8080));
const host = process.env.HOST || '0.0.0.0';

const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
};

function handler(req, res) {
  let rel;
  try {
    rel = decodeURIComponent(new URL(req.url, 'http://local').pathname);
  } catch {
    res.writeHead(400).end('bad request');
    return;
  }
  if (rel.endsWith('/')) rel += 'index.html';
  const file = path.normalize(path.join(root, rel));
  if (file !== root && !file.startsWith(root + path.sep)) {
    res.writeHead(403).end('forbidden');
    return;
  }
  fs.readFile(file, (err, data) => {
    if (err) {
      res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' }).end('not found');
      return;
    }
    res.writeHead(200, {
      'content-type': TYPES[path.extname(file)] || 'application/octet-stream',
      'cache-control': 'no-store',
    });
    res.end(data);
  });
}

const server = useTls
  ? https.createServer({ cert: fs.readFileSync(cert), key: fs.readFileSync(key) }, handler)
  : http.createServer(handler);

server.listen(port, host, () => {
  console.log(`Ring Health: ${useTls ? 'https' : 'http'}://${host === '0.0.0.0' ? 'localhost' : host}:${port}`);
});

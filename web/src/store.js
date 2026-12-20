// IndexedDB storage for raw minute records and small key-value settings.
// Daily summaries are never stored: they are recomputed from minutes by pipeline.js.

const DB_NAME = 'ring-health';
const DB_VERSION = 1;
let dbPromise = null;

function db() {
  if (!dbPromise) {
    dbPromise = new Promise((resolve, reject) => {
      const req = indexedDB.open(DB_NAME, DB_VERSION);
      req.onupgradeneeded = () => {
        const d = req.result;
        if (!d.objectStoreNames.contains('minutes')) d.createObjectStore('minutes', { keyPath: 't' });
        if (!d.objectStoreNames.contains('kv')) d.createObjectStore('kv');
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
  }
  return dbPromise;
}

async function run(storeName, mode, makeRequest) {
  const d = await db();
  return new Promise((resolve, reject) => {
    const tx = d.transaction(storeName, mode);
    const req = makeRequest(tx.objectStore(storeName));
    tx.oncomplete = () => resolve(req?.result);
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error);
  });
}

export async function putMinutes(records) {
  if (!records.length) return 0;
  await run('minutes', 'readwrite', (s) => {
    for (const r of records) s.put(r);
    return null;
  });
  return records.length;
}

export const getAllMinutes = () => run('minutes', 'readonly', (s) => s.getAll());
export const clearMinutes = () => run('minutes', 'readwrite', (s) => s.clear());
export const getKv = (key) => run('kv', 'readonly', (s) => s.get(key));
export const setKv = (key, value) => run('kv', 'readwrite', (s) => s.put(value, key));
export const clearKv = () => run('kv', 'readwrite', (s) => s.clear());

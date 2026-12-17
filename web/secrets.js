// IndexedDB can persist a non-exportable Web Crypto key by structured clone.
// This keeps secrets out of localStorage. Scripts executing in our origin
// can still request decryption, so this does not defend against XSS.
window.destinovaSecrets = (() => {
  const encode = text => new TextEncoder().encode(text);
  async function access(mode, run) {
    const db = await new Promise((resolve, reject) => {
      const open = indexedDB.open('destinova-secrets', 1);
      open.onupgradeneeded = () => open.result.createObjectStore('secrets');
      open.onsuccess = () => resolve(open.result);
      open.onerror = () => reject(open.error);
    });
    try {
      return await new Promise((resolve, reject) => {
        const tx = db.transaction('secrets', mode);
        const request = run(tx.objectStore('secrets'));
        tx.oncomplete = () => resolve(request.result);
        tx.onabort = () => reject(tx.error);
      });
    } finally {
      db.close();
    }
  }
  return Object.freeze({
    async save(name, value) {
      if (value == null) return access('readwrite', store => store.delete(name));
      const key = await crypto.subtle.generateKey({name: 'AES-GCM', length: 256}, false, ['encrypt', 'decrypt']);
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const data = await crypto.subtle.encrypt({name: 'AES-GCM', iv, additionalData: encode(name)}, key, encode(value));
      await access('readwrite', store => store.put({key, iv, data}, name));
    },
    async read(name) {
      const item = await access('readonly', store => store.get(name));
      if (!item) return null;
      const plain = await crypto.subtle.decrypt(
        {name: 'AES-GCM', iv: item.iv, additionalData: encode(name)}, item.key, item.data);
      return new TextDecoder().decode(plain);
    },
  });
})();

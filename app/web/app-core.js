// Loading is optional. Dart keeps working during startup and offline.
(() => {
  const url = new URL('app-core.wasm', document.currentScript.src);
  fetch(url).then(response => response.arrayBuffer())
    .then(bytes => WebAssembly.instantiate(bytes))
    .then(({instance}) => {
      const {memory, destinova_core_v1: call} = instance.exports;
      if (!call) return;
      window.destinovaAppV1 = (op, bytes) => {
        const input = call(0, 0, bytes.length);
        if (!input) return null;
        try {
          new Uint8Array(memory.buffer, input, bytes.length).set(bytes);
          const result = call(op, input, bytes.length);
          if (!result) return null;
          // The call can grow memory and invalidate existing views.
          const size = new DataView(memory.buffer).getUint32(result, true);
          try {
            return new Uint32Array(memory.buffer, result + 4, size / 4).slice();
          } finally {
            call(1, result, size + 4);
          }
        } finally {
          call(1, input, bytes.length);
        }
      };
    }).catch(() => {});
})();

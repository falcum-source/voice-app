// Compiles a dart2wasm-generated main module from `source` which can then
// be instantiated via the `instantiate` method.
//
// `source` needs to be a `Response` object (or promise thereof) e.g. created
// via the `fetch()` JS API.
export async function compileStreaming(source) {
  const builtins = {builtins: ['js-string'], importedStringConstants: ''};
  return new CompiledApp(
      await _compileStreaming(source, builtins), builtins);
}

// Compiles a dart2wasm-generated wasm module from `bytes` which is then
// instantiable via the `instantiate` method.
export async function compile(bytes) {
  const builtins = {builtins: ['js-string'], importedStringConstants: ''};
  return new CompiledApp(await WebAssembly.compile(bytes, builtins), builtins);
}

let _isCompileStreamingSupported;
async function _compileStreaming(source, builtins) {
  _isCompileStreamingSupported ??= WebAssembly.compileStreaming(
    new Response(
      new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,2,23,1,14,119,97,115,109,58,106,115,45,115,116,114,105,110,103,4,99,97,115,116,0,0]),
      {headers: {'Content-Type': 'application/wasm'}},
    ),
    builtins,
  ).then(() => false, (e) => e instanceof WebAssembly.CompileError);
  if (await _isCompileStreamingSupported) {
    return WebAssembly.compileStreaming(source, builtins);
  }
  return WebAssembly.compile(await (await source).arrayBuffer(), builtins);
}

class CompiledApp {
  constructor(module, builtins) {
    this.module = module;
    this.builtins = builtins;
  }

  // The second argument is an options object containing:
  // `loadDeferredModules` is a JS function that takes an array of module names
  //   matching wasm files produced by the dart2wasm compiler. It also takes a
  //   callback that should be invoked for each loaded module with 2 arguments:
  //   (1) the module name, (2) the loaded module in a format supported by
  //   `WebAssembly.compile` or `WebAssembly.compileStreaming`. The callback
  //   returns a Promise that resolves when the module is instantiated.
  //   loadDeferredModules should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  // `loadDeferredId` is a JS function that takes load ID produced by the
  //   compiler when the `use-load-ids` option is passed. Each load ID maps to
  //   one or more wasm files as specified in the emitted JSON file. It also
  //   takes a callback that should be invoked for each loaded module with 2
  //   arguments: (1) the module name, (2) the loaded module in a format
  //   supported by `WebAssembly.compile` or `WebAssembly.compileStreaming`.
  //   The callback returns a Promise that resolves when the module is
  //   instantiated.
  //   loadDeferredId should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  async instantiate(additionalImports, {loadDeferredModules, loadDeferredId} = {}) {
    let dartInstance;

    // Prints to the console
    function printToConsole(value) {
      if (typeof dartPrint == "function") {
        dartPrint(value);
        return;
      }
      if (typeof console == "object" && typeof console.log != "undefined") {
        console.log(value);
        return;
      }
      if (typeof print == "function") {
        print(value);
        return;
      }

      throw "Unable to print message: " + value;
    }

    // A special symbol attached to functions that wrap Dart functions.
    const jsWrappedDartFunctionSymbol = Symbol("JSWrappedDartFunction");

    function finalizeWrapper(dartFunction, wrapped) {
      wrapped.dartFunction = dartFunction;
      wrapped[jsWrappedDartFunctionSymbol] = true;
      return wrapped;
    }

    // Imports
    const dart2wasm = {
            AB: x0 => new Int16Array(x0),
      AC: (o, start, length) => new Uint8ClampedArray(o.buffer, o.byteOffset + start, length),
      AD: x0 => x0.screen,
      AE: (o, p) => p in o,
      AF: x0 => x0.key,
      AG: (o, start, length) => new BigInt64Array(o.buffer, o.byteOffset + start, length),
      AH: x0 => x0.data,
      AI: x0 => x0.iceConnectionState,
      AJ: (x0,x1) => { x0.onbufferedamountlow = x1 },
      AK: x0 => x0.getStats(),
      AL: x0 => x0.enumerateDevices(),
      AM: x0 => x0.signal,
      AN: (x0,x1) => x0.fetch(x1),
      AO: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      AP: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      AQ: x0 => x0.currentTime,
      AR: x0 => ({name: x0}),
      AS: x0 => x0.suspend(),
      AT: x0 => x0.name,
      B: s => printToConsole(s),
      BB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI16ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      BC: (o, start, length) => new Uint8Array(o.buffer, o.byteOffset + start, length),
      BD: o => {
        if (o === null || o === undefined) return 0;
        if (typeof(o) === 'string') return 1;
        return 2;
      },
      BE: (x0,x1) => { x0.textContent = x1 },
      BF: x0 => x0.identifier,
      BG: x0 => new WeakRef(x0),
      BH: x0 => x0.naturalHeight,
      BI: x0 => x0.userAgent,
      BJ: (x0,x1) => { x0.onmessage = x1 },
      BK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      BL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BM: x0 => x0.debugSkipFontRetryDelay,
      BN: x0 => x0.arrayBuffer(),
      BO: x0 => x0.history,
      BP: x0 => x0.readText(),
      BQ: x0 => x0.readyState,
      BR: (x0,x1) => x0.query(x1),
      BS: (x0,x1) => x0.getFloatTimeDomainData(x1),
      BT: (a, l) => a.length = l,
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: x0 => new Uint16Array(x0),
      CC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      CD: x0 => x0.tabIndex,
      CE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CF: x0 => x0.touches,
      CG: x0 => x0.deref(),
      CH: x0 => x0.naturalWidth,
      CI: x0 => new WebSocket(x0),
      CJ: x0 => x0.arrayBuffer(),
      CK: (x0,x1) => x0.replaceTrack(x1),
      CL: (x0,x1) => { x0.ondevicechange = x1 },
      CM: x0 => x0.status,
      CN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CO: x0 => x0.search,
      CP: x0 => x0.clipboard,
      CQ: (x0,x1) => { x0.height = x1 },
      CR: x0 => ({audio: x0}),
      CS: x0 => x0.fftSize,
      CT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      D: Function.prototype.call.bind(BigInt.prototype.toString),
      DB: x0 => new Int32Array(x0),
      DC: (x0,x1) => x0.querySelector(x1),
      DD: (x0,x1) => x0.contains(x1),
      DE: x0 => x0.matches,
      DF: x0 => x0.pressure,
      DG: () => globalThis.WeakRef,
      DH: x0 => x0.displayWidth,
      DI: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      DJ: (x0,x1) => { x0.onopen = x1 },
      DK: x0 => x0.getVideoTracks(),
      DL: o => o.byteLength,
      DM: x0 => x0.arrayBuffer(),
      DN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      DO: x0 => x0.location,
      DP: (x0,x1) => x0.writeText(x1),
      DQ: (x0,x1) => { x0.width = x1 },
      DR: (o,s,v) => o[s] = v,
      DS: x0 => x0.geolocation,
      DT: (x0,x1) => x0.readEntries(x1),
      E: (exn) => {
        let stackString = exn.toString();
        let frames = stackString.split('\n');
        let drop = 4;
        if (frames[0].startsWith('Error')) {
            drop += 1;
        }
        return frames.slice(drop).join('\n');
      },
      EB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      EC: (x0,x1) => x0.item(x1),
      ED: x0 => x0.activeElement,
      EE: (x0,x1) => x0.matchMedia(x1),
      EF: x0 => x0.tiltY,
      EG: (d, digits) => d.toFixed(digits),
      EH: x0 => x0.width,
      EI: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      EJ: (x0,x1) => { x0.onclose = x1 },
      EK: x0 => x0.getAudioTracks(),
      EL: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      EM: (x0,x1) => x0.fetch(x1),
      EN: x0 => ({capture: x0}),
      EO: x0 => x0.pathname,
      EP: x0 => x0.unlock(),
      EQ: (x0,x1) => x0.applyConstraints(x1),
      ER: () => Symbol("jsBoxedDartObjectProperty"),
      ES: (x0,x1) => x0.querySelector(x1),
      ET: x0 => x0.isDirectory,
      F: () => new Error().stack,
      FB: x0 => new Uint32Array(x0),
      FC: x0 => x0.length,
      FD: x0 => x0.parentNode,
      FE: x0 => x0.matches,
      FF: x0 => x0.tiltX,
      FG: (o, m, a) => o[m].apply(o, a),
      FH: x0 => x0.close(),
      FI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      FJ: (x0,x1) => { x0.maxPacketLifeTime = x1 },
      FK: (x0,x1) => x0.getUserMedia(x1),
      FL: (x0,x1,x2) => globalThis.crypto.subtle.decrypt(x0,x1,x2),
      FM: x0 => x0.fontFallbackBaseUrl,
      FN: x0 => ({capture: x0}),
      FO: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      FP: (x0,x1) => x0.lock(x1),
      FQ: (x0,x1,x2) => x0.insertBefore(x1,x2),
      FR: x0 => x0.state,
      FS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      FT: (x0,x1) => x0[x1],
      G: s => JSON.stringify(s),
      GB: x0 => new Float32Array(x0),
      GC: (x0,x1) => x0.querySelectorAll(x1),
      GD: x0 => x0.tagName,
      GE: o => typeof o === 'function' && o[jsWrappedDartFunctionSymbol] === true,
      GF: x0 => x0.pointerType,
      GG: () => {
        // On browsers return `globalThis.location.href`
        if (globalThis.location != null) {
          return globalThis.location.href;
        }
        return null;
      },
      GH: x0 => new Uint8Array(x0),
      GI: x0 => x0.close(),
      GJ: (x0,x1) => { x0.maxRetransmits = x1 },
      GK: (x0,x1) => ({video: x0,audio: x1}),
      GL: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      GM: (x0,x1,x2) => x0.slice(x1,x2),
      GN: (x0,x1) => x0.item(x1),
      GO: x0 => x0.state,
      GP: x0 => x0.orientation,
      GQ: x0 => x0.id,
      GR: x0 => x0.permissions,
      GS: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      GT: x0 => x0.length,
      H: Function.prototype.call.bind(Number.prototype.toString),
      HB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      HC: (x0,x1) => x0.getAttribute(x1),
      HD: x0 => x0.target,
      HE: f => f.dartFunction,
      HF: x0 => x0.pointerId,
      HG: (x0,x1) => x0.createElement(x1),
      HH: (x0,x1,x2) => x0.set(x1,x2),
      HI: x0 => x0.readyState,
      HJ: (x0,x1) => { x0.binaryType = x1 },
      HK: x0 => x0.mediaDevices,
      HL: () => globalThis.window.isSecureContext,
      HM: (x0,x1) => x0.decode(x1),
      HN: x0 => x0.preventDefault(),
      HO: x0 => x0.hash,
      HP: (x0,x1) => x0.querySelector(x1),
      HQ: x0 => x0.offsetHeight,
      HR: x0 => x0.stop(),
      HS: x0 => x0.height,
      HT: x0 => x0.items,
      I: Function.prototype.call.bind(String.prototype.indexOf),
      IB: x0 => new Float64Array(x0),
      IC: x0 => x0.remove(),
      ID: x0 => x0.clientY,
      IE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IF: x0 => x0.getCoalescedEvents(),
      IG: (x0,x1) => x0.append(x1),
      IH: x0 => x0.buffer,
      II: (x0,x1) => x0.send(x1),
      IJ: x0 => x0.id,
      IK: (x0,x1) => x0.getDisplayMedia(x1),
      IL: () => globalThis.crypto.subtle,
      IM: (x0,x1) => x0.adoptText(x1),
      IN: x0 => x0.name,
      IO: x0 => x0.state,
      IP: (x0,x1) => { x0.title = x1 },
      IQ: x0 => x0.offsetWidth,
      IR: x0 => x0.createMediaStreamDestination(),
      IS: x0 => x0.width,
      IT: x0 => x0.onLine,
      J: (s, p, i) => s.lastIndexOf(p, i),
      JB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF64ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      JC: (x0,x1) => x0.appendChild(x1),
      JD: x0 => x0.clientX,
      JE: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      JF: s => s.trimLeft(),
      JG: x0 => x0.remove(),
      JH: x0 => x0.wasmMemory,
      JI: (x0,x1) => { x0.binaryType = x1 },
      JJ: x0 => x0.label,
      JK: x0 => x0.appVersion,
      JL: (x0,x1,x2) => globalThis.crypto.subtle.sign(x0,x1,x2),
      JM: x0 => x0.first(),
      JN: x0 => x0.size,
      JO: (x0,x1) => x0.go(x1),
      JP: (x0,x1) => x0.vibrate(x1),
      JQ: x0 => x0.stopPropagation(),
      JR: (x0,x1,x2) => ({mimeType: x0,audioBitsPerSecond: x1,bitsPerSecond: x2}),
      JS: (x0,x1) => { x0.src = x1 },
      JT: (x0,x1) => x0.createMediaElementSource(x1),
      K: (exn) => {
        if (exn instanceof Error) {
          return exn.stack;
        } else {
          return null;
        }
      },
      KB: x0 => new ArrayBuffer(x0),
      KC: (x0,x1) => x0.append(x1),
      KD: (x0,x1,x2) => x0.addEventListener(x1,x2),
      KE: (p, s, f) => p.then(s, (e) => f(e, e === undefined)),
      KF: (x0,x1) => x0[x1],
      KG: (x0,x1) => { x0.src = x1 },
      KH: () => globalThis.window._flutter_skwasmInstance,
      KI: (x0,x1,x2) => x0.addTransceiver(x1,x2),
      KJ: x0 => x0.close(),
      KK: x0 => x0.vendor,
      KL: (x0,x1) => ({name: x0,hash: x1}),
      KM: x0 => x0.next(),
      KN: x0 => x0.length,
      KO: (x0,x1) => x0.querySelectorAll(x1),
      KP: x0 => x0.content,
      KQ: x0 => x0.disabled,
      KR: (x0,x1) => new MediaRecorder(x0,x1),
      KS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      KT: x0 => x0.createGain(),
      L: o => o === undefined,
      LB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      LC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      LD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      LE: (o, i) => o[i],
      LF: x0 => x0.index,
      LG: x0 => x0.body,
      LH: (x0,x1,x2,x3,x4,x5) => x0.createImageBitmap(x1,x2,x3,x4,x5),
      LI: (x0,x1,x2) => ({candidate: x0,sdpMid: x1,sdpMLineIndex: x2}),
      LJ: x0 => x0.track,
      LK: x0 => x0.getParameters(),
      LL: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,info: x3}),
      LM: x0 => x0.current(),
      LN: x0 => x0.files,
      LO: x0 => x0.maxHeight,
      LP: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      LQ: (x0,x1) => { x0.min = x1 },
      LR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LT: x0 => x0.createStereoPanner(),
      M: o => String(o),
      MB: (x0,x1,x2) => new DataView(x0,x1,x2),
      MC: x0 => x0.style,
      MD: (x0,x1) => x0.closest(x1),
      ME: o => o.length,
      MF: s => s.toUpperCase(),
      MG: (x0,x1) => { x0.display = x1 },
      MH: (x0,x1,x2) => x0.createImageBitmap(x1,x2),
      MI: (x0,x1) => x0.addIceCandidate(x1),
      MJ: x0 => new RTCPeerConnection(x0),
      MK: (x0,x1) => x0.setParameters(x1),
      ML: (x0,x1,x2) => globalThis.crypto.subtle.deriveBits(x0,x1,x2),
      MM: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      MN: x0 => x0.dataTransfer,
      MO: x0 => x0.maxWidth,
      MP: (x0,x1) => x0.append(x1),
      MQ: (x0,x1) => { x0.max = x1 },
      MR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      MS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      MT: (x0,x1) => { x0.value = x1 },
      N: (c) =>
      queueMicrotask(() => dartInstance.exports.$invokeCallback(c)),
      NB: (o, p) => o[p],
      NC: x0 => x0.debugShowSemanticsNodes,
      ND: (ms, c) =>
      setTimeout(() => dartInstance.exports.$invokeCallback(c),ms),
      NE: o => {
        if (o === undefined) return 1;
        var type = typeof o;
        if (type === 'boolean') return 2;
        if (type === 'number') return 3;
        if (type === 'string') return 4;
        if (o instanceof Array) return 5;
        if (ArrayBuffer.isView(o)) {
          if (o instanceof Int8Array) return 6;
          if (o instanceof Uint8Array) return 7;
          if (o instanceof Uint8ClampedArray) return 8;
          if (o instanceof Int16Array) return 9;
          if (o instanceof Uint16Array) return 10;
          if (o instanceof Int32Array) return 11;
          if (o instanceof Uint32Array) return 12;
          if (o instanceof Float32Array) return 13;
          if (o instanceof Float64Array) return 14;
          if (o instanceof DataView) return 15;
        }
        if (o instanceof ArrayBuffer) return 16;
        // Feature check for `SharedArrayBuffer` before doing a type-check.
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
            return 17;
        }
        if (o instanceof Promise) return 18;
        return 19;
      },
      NF: x0 => x0.flags,
      NG: x0 => x0.style,
      NH: (x0,x1) => x0.createImageBitmap(x1),
      NI: x0 => x0.type,
      NJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NK: (x0,x1) => { x0.encodings = x1 },
      NL: (x0,x1,x2,x3) => ({crv: x0,d: x1,kty: x2,x: x3}),
      NM: x0 => x0.v8BreakIterator,
      NN: (x0,x1) => x0.getData(x1),
      NO: x0 => x0.minHeight,
      NP: (x0,x1,x2) => x0.insertRule(x1,x2),
      NQ: (x0,x1) => { x0.disabled = x1 },
      NR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NS: (x0,x1) => { x0.onerror = x1 },
      NT: x0 => x0.gain,
      O: (x0,x1) => x0.didCreateEngineInitializer(x1),
      OB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      OC: o => o,
      OD: (handle) => clearTimeout(handle),
      OE: x0 => x0.language,
      OF: (a, s) => a.join(s),
      OG: () => globalThis.document,
      OH: x0 => new Blob(x0),
      OI: x0 => x0.sdp,
      OJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      OK: x0 => x0.clockRate,
      OL: (x0,x1,x2) => ({crv: x0,kty: x1,x: x2}),
      OM: () => globalThis.Intl,
      ON: x0 => x0.clipboardData,
      OO: x0 => x0.minWidth,
      OP: (x0,x1) => x0.add(x1),
      OQ: (x0,x1) => { x0.scrollLeft = x1 },
      OR: x0 => x0.resume(),
      OS: (x0,x1) => { x0.oncancel = x1 },
      OT: (x0,x1) => { x0.crossOrigin = x1 },
      P: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PB: Function.prototype.call.bind(Object.getOwnPropertyDescriptor(DataView.prototype, 'byteLength').get),
      PC: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'boolean') return 1;
        return 2;
      },
      PD: x0 => x0.maxTouchPoints,
      PE: (x0,x1,x2,x3) => x0.register(x1,x2,x3),
      PF: (x0,x1) => x0.error(x1),
      PG: (x0,x1) => globalThis.destinovaSecrets.save(x0,x1),
      PH: x0 => x0.close(),
      PI: x0 => x0.remoteDescription,
      PJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PK: x0 => x0.payloadType,
      PL: (x0,x1) => ({name: x0,public: x1}),
      PM: (x0,x1) => x0.segment(x1),
      PN: () => globalThis.Notification.requestPermission(),
      PO: (x0,x1) => x0.removeProperty(x1),
      PP: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PQ: (x0,x1) => { x0.spellcheck = x1 },
      PR: (x0,x1) => x0.createMediaStreamSource(x1),
      PS: (x0,x1) => { x0.onchange = x1 },
      PT: x0 => x0.extraAssets,
      Q: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      QB: o => o.byteOffset,
      QC: (x0,x1) => x0.warn(x1),
      QD: x0 => x0.platform,
      QE: () => globalThis.window.FinalizationRegistry,
      QF: () => globalThis.console,
      QG: x0 => x0.pop(),
      QH: (x0,x1) => { x0.src = x1 },
      QI: (x0,x1) => ({type: x0,sdp: x1}),
      QJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      QK: x0 => x0.active,
      QL: x0 => ({name: x0}),
      QM: x0 => x0.index,
      QN: () => new XMLHttpRequest(),
      QO: (x0,x1) => x0.add(x1),
      QP: x0 => x0.preventDefault(),
      QQ: (x0,x1) => { x0.disabled = x1 },
      QR: (x0,x1) => x0.start(x1),
      QS: x0 => x0.lastModified,
      QT: x0 => x0.fontManifest,
      R: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      RB: o => o.buffer,
      RC: x0 => x0.console,
      RD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      RE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RF: s => s.trimRight(),
      RG: x0 => x0.close(),
      RH: x0 => x0.duration,
      RI: (x0,x1) => x0.setRemoteDescription(x1),
      RJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RK: x0 => x0.headerExtensions,
      RL: x0 => ({type: x0}),
      RM: x0 => x0.next(),
      RN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      RO: x0 => x0.data,
      RP: x0 => x0.createRange(),
      RQ: (x0,x1) => x0.cancelVideoFrameCallback(x1),
      RR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RS: x0 => x0.files,
      RT: x0 => x0.assetManifest,
      S: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SB: Function.prototype.call.bind(DataView.prototype.getUint8),
      SC: () => globalThis.window,
      SD: Date.now,
      SE: x0 => new window.FinalizationRegistry(x0),
      SF: x0 => x0.blur(),
      SG: x0 => x0.tag,
      SH: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      SI: (x0,x1,x2) => x0.addEventListener(x1,x2),
      SJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      SK: x0 => x0.reducedSize,
      SL: (x0,x1) => new Blob(x0,x1),
      SM: x0 => x0.value,
      SN: x0 => x0.send(),
      SO: (x0,x1) => x0.removeAttribute(x1),
      SP: (x0,x1) => x0.selectNode(x1),
      SQ: (x0,x1) => x0.cancelAnimationFrame(x1),
      SR: (x0,x1) => { x0.onended = x1 },
      SS: x0 => x0.target,
      ST: x0 => x0.buildConfig,
      T: x0 => new Promise(x0),
      TB: (b, o) => new DataView(b, o),
      TC: (o, c) => o instanceof c,
      TD: (x0,x1) => x0.contains(x1),
      TE: (x0,x1) => x0.unregister(x1),
      TF: x0 => x0.button,
      TG: x0 => x0.getNotifications(),
      TH: (x0,x1) => x0.decode(x1),
      TI: x0 => x0.getSelectedCandidatePair(),
      TJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TK: x0 => x0.cname,
      TL: x0 => globalThis.URL.createObjectURL(x0),
      TM: x0 => x0.done,
      TN: x0 => x0.type,
      TO: (x0,x1) => { x0.value = x1 },
      TP: x0 => x0.getSelection(),
      TQ: x0 => x0.canvasKitMaximumSurfaces,
      TR: x0 => x0.disconnect(),
      TS: (x0,x1) => x0.replaceChildren(x1),
      TT: x0 => x0.length,
      U: (x0,x1,x2) => x0.call(x1,x2),
      UB: (b, o, l) => new DataView(b, o, l),
      UC: (x0,x1) => x0.exec(x1),
      UD: (decoder, codeUnits) => decoder.decode(codeUnits),
      UE: x0 => x0.preventDefault(),
      UF: (x0,x1) => x0.prepend(x1),
      UG: (o, p, v) => o[p] = v,
      UH: x0 => x0.image,
      UI: x0 => x0.usernameFragment,
      UJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UK: x0 => x0.rtcp,
      UL: x0 => globalThis.URL.revokeObjectURL(x0),
      UM: x0 => x0.iterator,
      UN: x0 => x0.response,
      UO: (x0,x1) => { x0.value = x1 },
      UP: x0 => x0.removeAllRanges(),
      UQ: x0 => x0.nextSibling,
      UR: (x0,x1) => x0.removeTrack(x1),
      US: (x0,x1) => { x0.accept = x1 },
      UT: x0 => x0.getReader(),
      V: (constructor, args) => {
        const factoryFunction = constructor.bind.apply(
            constructor, [null, ...args]);
        return new factoryFunction();
      },
      VB: Function.prototype.call.bind(DataView.prototype.getFloat64),
      VC: x0 => x0.length,
      VD: () => new TextDecoder("utf-8", {fatal: true}),
      VE: x0 => x0.parent,
      VF: x0 => x0.parentElement,
      VG: (map, o, v) => map.set(o, v),
      VH: x0 => x0.close(),
      VI: x0 => x0.sdpMLineIndex,
      VJ: x0 => x0.id,
      VK: (x0,x1) => x0.setCodecPreferences(x1),
      VL: x0 => globalThis.RTCRtpSender.getCapabilities(x0),
      VM: () => globalThis.Symbol,
      VN: (x0,x1) => { x0.responseType = x1 },
      VO: x0 => x0.value,
      VP: (x0,x1) => x0.addRange(x1),
      VQ: (x0,x1) => x0.debug(x1),
      VR: x0 => x0.close(),
      VS: (x0,x1) => { x0.multiple = x1 },
      VT: x0 => x0.value,
      W: x0 => new Array(x0),
      WB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float64Array) return 1;
        return 2;
      },
      WC: (x0,x1) => { x0.lastIndex = x1 },
      WD: () => new TextDecoder("utf-8", {fatal: false}),
      WE: x0 => x0.timeStamp,
      WF: x0 => x0.innerHeight,
      WG: (x0,x1,x2) => x0.showNotification(x1,x2),
      WH: (x0,x1,x2,x3,x4) => ({type: x0,data: x1,premultiplyAlpha: x2,colorSpaceConversion: x3,preferAnimation: x4}),
      WI: x0 => x0.sdpMid,
      WJ: x0 => x0.streams,
      WK: x0 => globalThis.RTCRtpReceiver.getCapabilities(x0),
      WL: x0 => x0.state,
      WM: (x0,x1) => new Intl.Segmenter(x0,x1),
      WN: x0 => x0.naturalHeight,
      WO: x0 => x0.selectionDirection,
      WP: () => globalThis.window,
      WQ: x0 => globalThis.destinovaSecrets.read(x0),
      WR: (x0,x1) => x0.warn(x1),
      WS: (x0,x1) => { x0.type = x1 },
      WT: x0 => x0.done,
      X: o => [o],
      XB: Function.prototype.call.bind(DataView.prototype.setFloat64),
      XC: (s, m) => {
        try {
          return new RegExp(s, m);
        } catch (e) {
          return String(e);
        }
      },
      XD: (a, i, v) => a[i] = v,
      XE: (x0,x1) => x0.hasAttribute(x1),
      XF: x0 => x0.innerWidth,
      XG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9,x10,x11,x12) => ({dir: x0,lang: x1,body: x2,tag: x3,image: x4,icon: x5,badge: x6,timestamp: x7,renotify: x8,silent: x9,requireInteraction: x10,data: x11,actions: x12}),
      XH: x0 => new window.ImageDecoder(x0),
      XI: x0 => x0.candidate,
      XJ: x0 => x0.transceiver,
      XK: x0 => x0.headerExtensions,
      XL: () => new AudioContext(),
      XM: x0 => x0.Segmenter,
      XN: x0 => x0.naturalWidth,
      XO: x0 => x0.selectionStart,
      XP: (x0,x1) => { x0.innerText = x1 },
      XQ: x0 => x0.hostElement,
      XR: () => globalThis.console,
      XS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      XT: x0 => x0.read(),
      Y: (o0, o1) => [o0, o1],
      YB: (t, s) => t.set(s),
      YC: o => o instanceof RegExp,
      YD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI8ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      YE: x0 => x0.type,
      YF: x0 => x0.height,
      YG: x0 => x0.active,
      YH: x0 => x0.name,
      YI: x0 => x0.remote,
      YJ: x0 => x0.receiver,
      YK: x0 => x0.codecs,
      YL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      YM: () => new TextDecoder(),
      YN: (x0,x1) => x0.createElement(x1),
      YO: x0 => x0.selectionEnd,
      YP: x0 => x0.offsetY,
      YQ: x0 => x0.location,
      YR: (x0,x1) => x0.connect(x1),
      YS: x0 => x0.maxTouchPoints,
      YT: x0 => x0.body,
      Z: (o0, o1, o2) => [o0, o1, o2],
      ZB: Function.prototype.call.bind(DataView.prototype.setFloat32),
      ZC: (string, times) => string.repeat(times),
      ZD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI16ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      ZE: (x0,x1) => x0.getModifierState(x1),
      ZF: x0 => x0.width,
      ZG: () => globalThis.Notification.permission,
      ZH: x0 => x0.repetitionCount,
      ZI: x0 => x0.local,
      ZJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      ZK: x0 => x0.mid,
      ZL: x0 => x0.payload,
      ZM: a => a.pop(),
      ZN: (x0,x1) => { x0.pointerEvents = x1 },
      ZO: x0 => x0.value,
      ZP: x0 => x0.offsetX,
      ZQ: (x0,x1) => x0.getModifierState(x1),
      ZR: x0 => x0.createAnalyser(),
      ZS: x0 => x0.hardwareConcurrency,
      ZT: x0 => x0.assetBase,
      a: (o0, o1, o2, o3) => [o0, o1, o2, o3],
      aB: Function.prototype.call.bind(DataView.prototype.getFloat32),
      aC: x0 => x0.dotAll,
      aD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      aE: x0 => x0.buttons,
      aF: x0 => x0.clientHeight,
      aG: (x0,x1,x2,x3) => x0.putImageData(x1,x2,x3),
      aH: x0 => x0.frameCount,
      aI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aK: x0 => x0.receiver,
      aL: x0 => x0.reply,
      aM: x0 => globalThis.window.crypto.getRandomValues(x0),
      aN: (x0,x1) => { x0.height = x1 },
      aO: x0 => x0.selectionDirection,
      aP: x0 => x0.button,
      aQ: x0 => x0.metaKey,
      aR: (x0,x1) => { x0.smoothingTimeConstant = x1 },
      aS: x0 => x0.vendorSub,
      aT: x0 => x0.loader,
      b: (x0,x1,x2) => { x0[x1] = x2 },
      bB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float32Array) return 1;
        return 2;
      },
      bC: x0 => x0.unicode,
      bD: (s) => +s,
      bE: x0 => x0.ctrlKey,
      bF: x0 => x0.clientWidth,
      bG: x0 => x0.arrayBuffer(),
      bH: x0 => x0.selectedTrack,
      bI: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      bJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      bK: x0 => x0.getTransceivers(),
      bL: x0 => x0.id,
      bM: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      bN: (x0,x1) => { x0.width = x1 },
      bO: x0 => x0.selectionStart,
      bP: x0 => x0.classList,
      bQ: x0 => x0.altKey,
      bR: (x0,x1) => { x0.fftSize = x1 },
      bS: x0 => x0.productSub,
      bT: () => globalThis._flutter,
      c: o => o,
      cB: Function.prototype.call.bind(DataView.prototype.getUint32),
      cC: x0 => x0.ignoreCase,
      cD: s => {
        if (!/^\s*[+-]?(?:Infinity|NaN|(?:\.\d+|\d+(?:\.\d*)?)(?:[eE][+-]?\d+)?)\s*$/.test(s)) {
          return NaN;
        }
        return parseFloat(s);
      },
      cE: x0 => x0.getBoundingClientRect(),
      cF: x0 => x0.isConnected,
      cG: (x0,x1) => x0.transferFromImageBitmap(x1),
      cH: x0 => x0.completed,
      cI: (o, a) => o === a,
      cJ: x0 => x0.muted,
      cK: x0 => x0.id,
      cL: x0 => x0.action,
      cM: x0 => x0.x,
      cN: x0 => x0.style,
      cO: x0 => x0.selectionEnd,
      cP: x0 => x0.sheet,
      cQ: x0 => x0.ctrlKey,
      cR: (x0,x1) => { x0.onerror = x1 },
      cS: x0 => x0.product,
      d: (o, p) => o[p],
      dB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint32Array) return 1;
        return 2;
      },
      dC: x0 => x0.multiline,
      dD: s => s.trim(),
      dE: x0 => x0.y,
      dF: x0 => x0.head,
      dG: x0 => x0.rasterEndMilliseconds,
      dH: x0 => x0.ready,
      dI: x0 => x0.getSenders(),
      dJ: x0 => x0.enabled,
      dK: x0 => x0.localDescription,
      dL: x0 => x0.data,
      dM: x0 => x0.d,
      dN: (x0,x1) => { x0.src = x1 },
      dO: (x0,x1) => { x0.name = x1 },
      dP: x0 => x0.head,
      dQ: x0 => x0.isComposing,
      dR: x0 => x0.message,
      dS: x0 => x0.platform,
      e: () => globalThis,
      eB: Function.prototype.call.bind(DataView.prototype.getInt32),
      eC: (string, token) => string.split(token),
      eD: x0 => x0.classList,
      eE: x0 => x0.x,
      eF: (x0,x1) => { x0.content = x1 },
      eG: x0 => x0.rasterStartMilliseconds,
      eH: x0 => x0.tracks,
      eI: x0 => x0.transport,
      eJ: x0 => x0.label,
      eK: x0 => x0.getSettings(),
      eL: x0 => x0.serviceWorker,
      eM: (x0,x1) => globalThis.crypto.subtle.exportKey(x0,x1),
      eN: () => globalThis.document,
      eO: (x0,x1) => { x0.placeholder = x1 },
      eP: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      eQ: x0 => x0.code,
      eR: (x0,x1) => { x0.onstop = x1 },
      eS: x0 => x0.languages,
      f: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      fB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int32Array) return 1;
        return 2;
      },
      fC: o => o instanceof Array,
      fD: x0 => x0.relatedTarget,
      fE: x0 => x0.top,
      fF: (x0,x1) => { x0.name = x1 },
      fG: x0 => x0.imageBitmaps,
      fH: o => {
        const proto = Object.getPrototypeOf(o);
        return proto === Object.prototype || proto === null;
      },
      fI: x0 => x0.iceTransport,
      fJ: x0 => x0.kind,
      fK: x0 => x0.groupId,
      fL: x0 => x0.navigator,
      fM: x0 => x0.privateKey,
      fN: x0 => x0.src,
      fO: (x0,x1) => { x0.autocomplete = x1 },
      fP: (x0,x1) => { x0.visibility = x1 },
      fQ: x0 => x0.repeat,
      fR: x0 => x0.mimeType,
      fS: x0 => x0.language,
      g: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gB: o => o instanceof Uint16Array,
      gC: (a, i) => a[i],
      gD: x0 => x0.hasFocus(),
      gE: x0 => x0.left,
      gF: (x0,x1) => x0.removeChild(x1),
      gG: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof ArrayBuffer) return 1;
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
          return 2;
        }
        return 3;
      },
      gH: o => Object.keys(o),
      gI: x0 => x0.transport,
      gJ: x0 => x0.track,
      gK: x0 => x0.deviceId,
      gL: () => globalThis.window,
      gM: (x0,x1,x2) => globalThis.crypto.subtle.generateKey(x0,x1,x2),
      gN: x0 => x0.decode(),
      gO: (x0,x1) => { x0.type = x1 },
      gP: x0 => x0.visibility,
      gQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gR: (x0,x1) => { x0.ondataavailable = x1 },
      gS: x0 => x0.deviceMemory,
      h: (x0,x1) => ({addView: x0,removeView: x1}),
      hB: Function.prototype.call.bind(DataView.prototype.getUint16),
      hC: a => a.length,
      hD: x0 => x0.shiftKey,
      hE: x0 => x0.scrollTop,
      hF: x0 => x0.firstChild,
      hG: (x0,x1) => { x0.height = x1 },
      hH: () => globalThis.window.ImageDecoder,
      hI: x0 => x0.sctp,
      hJ: (x0,x1) => { x0.onicegatheringstatechange = x1 },
      hK: x0 => x0.resizeMode,
      hL: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      hM: (x0,x1,x2,x3,x4,x5) => x0.drawImage(x1,x2,x3,x4,x5),
      hN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      hO: (x0,x1) => { x0.name = x1 },
      hP: (x0,x1) => { x0.top = x1 },
      hQ: (x0,x1) => { x0.loop = x1 },
      hR: x0 => x0.data,
      hS: x0 => x0.appName,
      i: (l, r) => l === r,
      iB: o => o instanceof Int16Array,
      iC: (x0,x1) => x0.test(x1),
      iD: x0 => x0.body,
      iE: x0 => x0.offsetTop,
      iF: x0 => x0.viewConstraints,
      iG: (x0,x1) => { x0.width = x1 },
      iH: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      iI: x0 => x0.signalingState,
      iJ: x0 => x0.iceGatheringState,
      iK: x0 => x0.facingMode,
      iL: x0 => x0.abort(),
      iM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      iN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      iO: (x0,x1) => { x0.placeholder = x1 },
      iP: (x0,x1) => { x0.left = x1 },
      iQ: (x0,x1) => x0.start(x1),
      iR: x0 => x0.stream,
      iS: x0 => x0.appCodeName,
      j: x0 => x0.random(),
      jB: Function.prototype.call.bind(DataView.prototype.getInt16),
      jC: x0 => x0.userAgent,
      jD: x0 => x0.visibilityState,
      jE: x0 => x0.scrollLeft,
      jF: x0 => x0.hostElement,
      jG: x0 => x0.convertToBlob(),
      jH: (a, s, e) => a.slice(s, e),
      jI: (x0,x1) => ({type: x0,sdp: x1}),
      jJ: x0 => x0.candidate,
      jK: x0 => x0.frameRate,
      jL: () => new AbortController(),
      jM: (x0,x1,x2,x3) => x0.toBlob(x1,x2,x3),
      jN: (x0,x1,x2) => x0.addEventListener(x1,x2),
      jO: (x0,x1) => { x0.scrollTop = x1 },
      jP: (x0,x1) => { x0.position = x1 },
      jQ: (x0,x1) => x0.end(x1),
      jR: (x0,x1) => { x0.channelCount = x1 },
      jS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      k: o => o,
      kB: o => o instanceof Uint8ClampedArray,
      kC: x0 => x0.navigator,
      kD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      kE: x0 => x0.offsetLeft,
      kF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kG: (x0,x1,x2) => new ImageData(x0,x1,x2),
      kH: (x0,x1) => x0.getRandomValues(x1),
      kI: (x0,x1) => x0.setLocalDescription(x1),
      kJ: x0 => x0.channel,
      kK: x0 => x0.aspectRatio,
      kL: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      kM: (x0,x1) => x0.removeAttribute(x1),
      kN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kO: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      kP: (x0,x1) => { x0.opacity = x1 },
      kQ: x0 => x0.length,
      kR: x0 => globalThis.MediaRecorder.isTypeSupported(x0),
      kS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      l: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'number') return 1;
        return 2;
      },
      lB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint8Array) return 1;
        return 2;
      },
      lC: Function.prototype.call.bind(String.prototype.toLowerCase),
      lD: x0 => x0.disconnect(),
      lE: x0 => x0.offsetParent,
      lF: x0 => ({runApp: x0}),
      lG: (x0,x1) => x0.getContext(x1),
      lH: () => globalThis.crypto,
      lI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lJ: (x0,x1) => x0.createOffer(x1),
      lK: x0 => x0.height,
      lL: (x0,x1) => globalThis.fetch(x0,x1),
      lM: x0 => x0.load(),
      lN: x0 => x0.send(),
      lO: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      lP: (x0,x1) => { x0.pointerEvents = x1 },
      lQ: x0 => x0.buffered,
      lR: x0 => x0.sampleRate,
      lS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      m: () => globalThis.Math,
      mB: Function.prototype.call.bind(DataView.prototype.setInt32),
      mC: Object.is,
      mD: x0 => new Intl.Locale(x0),
      mE: x0 => x0.offsetY,
      mF: () => typeof dartUseDateNowForTicks !== "undefined",
      mG: (x0,x1) => new OffscreenCanvas(x0,x1),
      mH: l => new DataView(new ArrayBuffer(l)),
      mI: x0 => x0.input,
      mJ: x0 => x0.restartIce(),
      mK: x0 => x0.width,
      mL: (x0,x1) => x0.get(x1),
      mM: x0 => x0.type,
      mN: x0 => x0.status,
      mO: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      mP: (x0,x1) => { x0.transform = x1 },
      mQ: (x0,x1) => { x0.width = x1 },
      mR: x0 => ({sampleRate: x0}),
      mS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      n: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      nB: Function.prototype.call.bind(DataView.prototype.setUint32),
      nC: x0 => x0.vendor,
      nD: x0 => x0.region,
      nE: x0 => x0.offsetX,
      nF: () => Date.now(),
      nG: x0 => x0.allocationSize(),
      nH: (x0,x1,x2,x3) => x0.call(x1,x2,x3),
      nI: (x0,x1) => x0.createAnswer(x1),
      nJ: (x0,x1) => x0.removeTrack(x1),
      nK: x0 => x0.channelCount,
      nL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      nM: x0 => x0.height,
      nN: x0 => x0.response,
      nO: x0 => x0.keyCode,
      nP: (x0,x1) => x0.appendChild(x1),
      nQ: (x0,x1) => { x0.height = x1 },
      nR: x0 => new AudioContext(x0),
      nS: (x0,x1) => { x0.ondragleave = x1 },
      o: b => !!b,
      oB: Function.prototype.call.bind(DataView.prototype.setInt16),
      oC: (x0,x1) => x0.createTextNode(x1),
      oD: x0 => x0.script,
      oE: (o, p, r) => o.replace(p, () => r),
      oF: () => 1000 * performance.now(),
      oG: (x0,x1) => x0.copyTo(x1),
      oH: () => globalThis.destinovaAppV1,
      oI: x0 => x0.type,
      oJ: x0 => x0.sender,
      oK: x0 => x0.latency,
      oL: (x0,x1) => x0.forEach(x1),
      oM: x0 => x0.width,
      oN: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      oO: (x0,x1) => x0.scrollIntoView(x1),
      oP: x0 => x0.document,
      oQ: (x0,x1) => { x0.border = x1 },
      oR: x0 => x0.state,
      oS: x0 => x0.clientY,
      p: () => globalThis.document,
      pB: Function.prototype.call.bind(DataView.prototype.setUint16),
      pC: (x0,x1) => { x0.id = x1 },
      pD: x0 => x0.language,
      pE: (o, p, r) => o.replaceAll(p, () => r),
      pF: (x0,x1) => x0.requestAnimationFrame(x1),
      pG: (x0,x1) => { x0.height = x1 },
      pH: x0 => x0.getRegistration(),
      pI: x0 => x0.sdp,
      pJ: x0 => x0.stop(),
      pK: x0 => x0.noiseSuppression,
      pL: x0 => x0.name,
      pM: (x0,x1) => x0.getContext(x1),
      pN: (x0,x1) => { x0.responseType = x1 },
      pO: x0 => x0.multiViewEnabled,
      pP: (x0,x1,x2) => x0.setAttribute(x1,x2),
      pQ: (x0,x1) => { x0.volume = x1 },
      pR: x0 => x0.pause(),
      pS: x0 => x0.clientX,
      q: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qB: Function.prototype.call.bind(DataView.prototype.setUint8),
      qC: (x0,x1) => { x0.nonce = x1 },
      qD: x0 => x0.languages,
      qE: x0 => x0.deltaMode,
      qF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qG: (x0,x1) => { x0.width = x1 },
      qH: (x0,x1) => x0.register(x1),
      qI: (x0,x1) => x0.setConfiguration(x1),
      qJ: (a, i) => a.splice(i, 1),
      qK: x0 => x0.autoGainControl,
      qL: x0 => x0.statusText,
      qM: (x0,x1) => { x0.height = x1 },
      qN: () => new XMLHttpRequest(),
      qO: (x0,x1) => x0.replaceWith(x1),
      qP: x0 => x0.message,
      qQ: (x0,x1) => { x0.playbackRate = x1 },
      qR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qS: (x0,x1) => { x0.ondragover = x1 },
      r: (x0,x1) => x0.focus(x1),
      rB: Function.prototype.call.bind(DataView.prototype.setInt8),
      rC: x0 => x0.nonce,
      rD: (x0,x1) => x0.observe(x1),
      rE: x0 => x0.deltaY,
      rF: x0 => x0.now(),
      rG: (x0,x1) => x0.toDataURL(x1),
      rH: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      rI: x0 => x0.bufferedAmountLowThreshold,
      rJ: (x0,x1) => x0.getElementById(x1),
      rK: x0 => x0.echoCancellation,
      rL: x0 => x0.url,
      rM: (x0,x1) => { x0.width = x1 },
      rN: () => new FileReader(),
      rO: (x0,x1) => { x0.className = x1 },
      rP: x0 => x0.code,
      rQ: x0 => x0.pause(),
      rR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      rS: (x0,x1) => { x0.ondragenter = x1 },
      s: () => ({}),
      sB: Function.prototype.call.bind(DataView.prototype.getInt8),
      sC: () => globalThis.window.flutterConfiguration,
      sD: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sE: x0 => x0.deltaX,
      sF: x0 => x0.performance,
      sG: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      sH: (x0,x1) => { x0.onmessage = x1 },
      sI: x0 => x0.bufferedAmount,
      sJ: (x0,x1) => x0.setSinkId(x1),
      sK: x0 => x0.sampleSize,
      sL: x0 => x0.status,
      sM: x0 => x0.videoHeight,
      sN: (x0,x1) => x0.readAsArrayBuffer(x1),
      sO: (x0,x1) => { x0.tabIndex = x1 },
      sP: x0 => x0.error,
      sQ: x0 => x0.message,
      sR: x0 => x0.destination,
      sS: (x0,x1) => { x0.ondrop = x1 },
      t: (o, p, v) => o[p] = v,
      tB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int8Array) return 1;
        return 2;
      },
      tC: (x0,x1) => x0.attachShadow(x1),
      tD: x0 => new ResizeObserver(x0),
      tE: x0 => x0.wheelDeltaY,
      tF: (a, l) => a.length = l,
      tG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9) => x0.drawImage(x1,x2,x3,x4,x5,x6,x7,x8,x9),
      tH: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      tI: (x0,x1) => { x0.bufferedAmountLowThreshold = x1 },
      tJ: () => new MediaStream(),
      tK: x0 => x0.sampleRate,
      tL: x0 => x0.getReader(),
      tM: x0 => x0.videoWidth,
      tN: x0 => x0.result,
      tO: (x0,x1) => { x0.action = x1 },
      tP: (x0,x1) => { x0.controls = x1 },
      tQ: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      tR: (x0,x1) => { x0.onmessage = x1 },
      tS: x0 => x0.webkitGetAsEntry(),
      u: () => [],
      uB: (o, start, length) => new Float64Array(o.buffer, o.byteOffset + start, length),
      uC: (x0,x1) => x0.createElement(x1),
      uD: (x0,x1) => x0.getPropertyValue(x1),
      uE: x0 => x0.wheelDeltaX,
      uF: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      uG: (x0,x1) => x0.getContext(x1),
      uH: () => Date.now(),
      uI: (x0,x1,x2,x3) => ({ordered: x0,protocol: x1,negotiated: x2,id: x3}),
      uJ: (x0,x1) => x0.addTrack(x1),
      uK: x0 => x0.getStats(),
      uL: x0 => x0.read(),
      uM: (x0,x1) => { x0.currentTime = x1 },
      uN: x0 => x0.click(),
      uO: (x0,x1) => { x0.method = x1 },
      uP: x0 => x0.hasChildNodes(),
      uQ: (x0,x1) => x0.getItem(x1),
      uR: x0 => x0.port,
      uS: x0 => x0.createReader(),
      v: (a, i) => a.push(i),
      vB: (o, start, length) => new Float32Array(o.buffer, o.byteOffset + start, length),
      vC: x0 => x0.scale,
      vD: x0 => globalThis.parseFloat(x0),
      vE: x0 => x0.bottom,
      vF: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF64ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      vG: x0 => x0.document,
      vH: (handle) => clearInterval(handle),
      vI: (x0,x1,x2) => x0.createDataChannel(x1,x2),
      vJ: x0 => x0.play(),
      vK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      vL: x0 => x0.value,
      vM: x0 => x0.duration,
      vN: (x0,x1) => { x0.download = x1 },
      vO: (x0,x1) => { x0.noValidate = x1 },
      vP: (x0,x1) => { x0.objectFit = x1 },
      vQ: x0 => x0.localStorage,
      vR: x0 => new Blob(x0),
      vS: () => new Blob(),
      w: x0 => new Int8Array(x0),
      wB: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      wC: x0 => x0.visualViewport,
      wD: (x0,x1) => x0.getComputedStyle(x1),
      wE: x0 => x0.right,
      wF: (map, o) => map.get(o),
      wG: x0 => x0.displayHeight,
      wH: (x0,x1) => x0.send(x1),
      wI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      wJ: (x0,x1) => { x0.srcObject = x1 },
      wK: x0 => x0.label,
      wL: x0 => x0.done,
      wM: (x0,x1) => { x0.src = x1 },
      wN: (x0,x1) => { x0.href = x1 },
      wO: x0 => x0.click(),
      wP: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      wQ: (x0,x1) => x0.key(x1),
      wR: (x0,x1) => x0.addModule(x1),
      wS: (x0,x1,x2,x3) => x0.slice(x1,x2,x3),
      x: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI8ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      xB: (o, start, length) => new Int32Array(o.buffer, o.byteOffset + start, length),
      xC: x0 => x0.devicePixelRatio,
      xD: x0 => x0.documentElement,
      xE: x0 => x0.clientY,
      xF: () => new WeakMap(),
      xG: x0 => x0.format,
      xH: x0 => x0.getStats(),
      xI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      xJ: (x0,x1) => { x0.autoplay = x1 },
      xK: x0 => x0.kind,
      xL: x0 => x0.cancel(),
      xM: (x0,x1) => { x0.preload = x1 },
      xN: x0 => new ClipboardItem(x0),
      xO: (x0,x1) => x0.getElementsByClassName(x1),
      xP: (x0,x1) => x0.requestVideoFrameCallback(x1),
      xQ: x0 => x0.length,
      xR: x0 => ({parameterData: x0}),
      xS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      y: x0 => new Uint8Array(x0),
      yB: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      yC: x0 => x0.height,
      yD: x0 => x0.computedStyleMap(),
      yE: x0 => x0.clientX,
      yF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      yG: x0 => x0.height,
      yH: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      yI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      yJ: (x0,x1) => { x0.id = x1 },
      yK: x0 => x0.groupId,
      yL: x0 => x0.body,
      yM: (x0,x1) => { x0.playsInline = x1 },
      yN: (x0,x1) => x0.write(x1),
      yO: (x0,x1) => x0.dispatchEvent(x1),
      yP: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      yQ: (x0,x1,x2) => x0.setItem(x1,x2),
      yR: (x0,x1,x2) => new AudioWorkletNode(x0,x1,x2),
      yS: (x0,x1) => x0.file(x1),
      z: x0 => new Uint8ClampedArray(x0),
      zB: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      zC: x0 => x0.width,
      zD: (x0,x1) => x0.get(x1),
      zE: x0 => x0.changedTouches,
      zF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      zG: (x0,x1,x2,x3,x4) => x0.getImageData(x1,x2,x3,x4),
      zH: x0 => x0.connectionState,
      zI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      zJ: (x0,x1) => { x0.enabled = x1 },
      zK: x0 => x0.deviceId,
      zL: x0 => x0.headers,
      zM: (x0,x1) => { x0.muted = x1 },
      zN: x0 => x0.clipboard,
      zO: (x0,x1) => x0.createEvent(x1),
      zP: (x0,x1) => x0.requestAnimationFrame(x1),
      zQ: (x0,x1) => x0.removeItem(x1),
      zR: x0 => x0.audioWorklet,
      zS: x0 => x0.fullPath,

    };

    const baseImports = {
      _: dart2wasm,
      Math: Math,
      Date: Date,
      Object: Object,
      Array: Array,
      Reflect: Reflect,
      WebAssembly: {
        JSTag: WebAssembly.JSTag,
      },
      "": new Proxy({}, { get(_, prop) { return prop; } }),

    };

    

    dartInstance = await WebAssembly.instantiate(this.module, {
      ...baseImports,
      ...additionalImports,
      
    });

    return new InstantiatedApp(this, dartInstance);
  }
}

class InstantiatedApp {
  constructor(compiledApp, instantiatedModule) {
    this.compiledApp = compiledApp;
    this.instantiatedModule = instantiatedModule;
  }

  // Call the main function with the given arguments.
  invokeMain(...args) {
    this.instantiatedModule.exports.$invokeMain(args);
  }
}

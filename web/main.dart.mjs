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
      AH: (x0,x1) => x0.getContext(x1),
      AI: (x0,x1) => x0.send(x1),
      AJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AK: x0 => x0.reducedSize,
      AL: (x0,x1,x2) => globalThis.crypto.subtle.sign(x0,x1,x2),
      AM: x0 => x0.body,
      AN: (x0,x1) => { x0.preload = x1 },
      AO: (x0,x1) => { x0.href = x1 },
      AP: x0 => x0.selectionStart,
      AQ: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      AR: (x0,x1,x2) => x0.setItem(x1,x2),
      AS: (x0,x1,x2) => new AudioWorkletNode(x0,x1,x2),
      AT: x0 => x0.webkitGetAsEntry(),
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
      BH: x0 => x0.document,
      BI: x0 => x0.getStats(),
      BJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BK: x0 => x0.cname,
      BL: (x0,x1) => ({name: x0,hash: x1}),
      BM: x0 => x0.headers,
      BN: (x0,x1) => { x0.playsInline = x1 },
      BO: x0 => new ClipboardItem(x0),
      BP: x0 => x0.selectionEnd,
      BQ: (x0,x1) => x0.requestVideoFrameCallback(x1),
      BR: (x0,x1) => x0.removeItem(x1),
      BS: x0 => x0.audioWorklet,
      BT: x0 => x0.createReader(),
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: x0 => new Uint16Array(x0),
      CC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      CD: x0 => x0.tabIndex,
      CE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CF: x0 => x0.touches,
      CG: x0 => x0.deref(),
      CH: x0 => x0.displayHeight,
      CI: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      CJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CK: x0 => x0.rtcp,
      CL: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,info: x3}),
      CM: x0 => x0.signal,
      CN: (x0,x1) => { x0.muted = x1 },
      CO: (x0,x1) => x0.write(x1),
      CP: (x0,x1) => { x0.name = x1 },
      CQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CR: x0 => ({name: x0}),
      CS: x0 => x0.suspend(),
      CT: () => new Blob(),
      D: Function.prototype.call.bind(BigInt.prototype.toString),
      DB: x0 => new Int32Array(x0),
      DC: (x0,x1) => x0.querySelector(x1),
      DD: (x0,x1) => x0.contains(x1),
      DE: x0 => x0.matches,
      DF: x0 => x0.pressure,
      DG: () => globalThis.WeakRef,
      DH: x0 => x0.format,
      DI: x0 => x0.connectionState,
      DJ: (x0,x1) => { x0.onbufferedamountlow = x1 },
      DK: (x0,x1) => x0.setCodecPreferences(x1),
      DL: (x0,x1,x2) => globalThis.crypto.subtle.deriveBits(x0,x1,x2),
      DM: x0 => x0.debugSkipFontRetryDelay,
      DN: (x0,x1) => x0.fetch(x1),
      DO: x0 => x0.clipboard,
      DP: (x0,x1) => { x0.placeholder = x1 },
      DQ: (x0,x1) => x0.requestAnimationFrame(x1),
      DR: (x0,x1) => x0.query(x1),
      DS: (x0,x1) => x0.getFloatTimeDomainData(x1),
      DT: (x0,x1,x2,x3) => x0.slice(x1,x2,x3),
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
      EH: x0 => x0.height,
      EI: x0 => x0.iceConnectionState,
      EJ: (x0,x1) => { x0.onmessage = x1 },
      EK: x0 => globalThis.RTCRtpReceiver.getCapabilities(x0),
      EL: (x0,x1,x2,x3) => ({crv: x0,d: x1,kty: x2,x: x3}),
      EM: x0 => x0.status,
      EN: x0 => x0.arrayBuffer(),
      EO: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      EP: (x0,x1) => { x0.autocomplete = x1 },
      EQ: x0 => x0.currentTime,
      ER: x0 => ({audio: x0}),
      ES: x0 => x0.fftSize,
      ET: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      F: () => new Error().stack,
      FB: x0 => new Uint32Array(x0),
      FC: x0 => x0.length,
      FD: x0 => x0.parentNode,
      FE: x0 => x0.matches,
      FF: x0 => x0.tiltX,
      FG: (o, m, a) => o[m].apply(o, a),
      FH: (x0,x1,x2,x3,x4) => x0.getImageData(x1,x2,x3,x4),
      FI: x0 => x0.userAgent,
      FJ: x0 => x0.arrayBuffer(),
      FK: x0 => x0.headerExtensions,
      FL: (x0,x1,x2) => ({crv: x0,kty: x1,x: x2}),
      FM: x0 => x0.arrayBuffer(),
      FN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      FO: (x0,x1) => x0.append(x1),
      FP: (x0,x1) => { x0.type = x1 },
      FQ: x0 => x0.readyState,
      FR: (o,s,v) => o[s] = v,
      FS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      FT: (x0,x1) => x0.file(x1),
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
      GH: x0 => x0.data,
      GI: x0 => new WebSocket(x0),
      GJ: (x0,x1) => { x0.onopen = x1 },
      GK: x0 => x0.codecs,
      GL: (x0,x1) => ({name: x0,public: x1}),
      GM: (x0,x1) => x0.fetch(x1),
      GN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      GO: (x0,x1,x2) => x0.insertRule(x1,x2),
      GP: (x0,x1) => { x0.name = x1 },
      GQ: (x0,x1) => { x0.height = x1 },
      GR: () => Symbol("jsBoxedDartObjectProperty"),
      GS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      GT: x0 => x0.fullPath,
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
      HH: x0 => x0.naturalHeight,
      HI: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      HJ: (x0,x1) => { x0.onclose = x1 },
      HK: x0 => x0.appVersion,
      HL: x0 => ({name: x0}),
      HM: x0 => x0.fontFallbackBaseUrl,
      HN: x0 => ({capture: x0}),
      HO: (x0,x1) => x0.add(x1),
      HP: (x0,x1) => { x0.placeholder = x1 },
      HQ: (x0,x1) => { x0.width = x1 },
      HR: x0 => x0.state,
      HS: (x0,x1,x2) => x0.getCurrentPosition(x1,x2),
      HT: x0 => x0.name,
      I: Function.prototype.call.bind(String.prototype.indexOf),
      IB: x0 => new Float64Array(x0),
      IC: x0 => x0.remove(),
      ID: x0 => x0.clientY,
      IE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IF: x0 => x0.getCoalescedEvents(),
      IG: (x0,x1) => x0.append(x1),
      IH: x0 => x0.naturalWidth,
      II: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      IJ: (x0,x1) => { x0.maxPacketLifeTime = x1 },
      IK: x0 => x0.vendor,
      IL: (x0,x1) => x0.getElementById(x1),
      IM: (x0,x1,x2) => x0.slice(x1,x2),
      IN: x0 => ({capture: x0}),
      IO: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IP: (x0,x1) => { x0.scrollTop = x1 },
      IQ: (x0,x1,x2) => x0.insertBefore(x1,x2),
      IR: x0 => x0.permissions,
      IS: x0 => ({video: x0}),
      IT: (a, l) => a.length = l,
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
      JH: x0 => x0.displayWidth,
      JI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      JJ: (x0,x1) => { x0.maxRetransmits = x1 },
      JK: x0 => x0.getSettings(),
      JL: (x0,x1) => x0.setSinkId(x1),
      JM: (x0,x1) => x0.decode(x1),
      JN: (x0,x1) => x0.item(x1),
      JO: x0 => x0.preventDefault(),
      JP: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      JQ: x0 => x0.id,
      JR: x0 => x0.stop(),
      JS: x0 => x0.active,
      JT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      KH: x0 => x0.width,
      KI: x0 => x0.close(),
      KJ: (x0,x1) => { x0.binaryType = x1 },
      KK: x0 => x0.groupId,
      KL: () => new MediaStream(),
      KM: (x0,x1) => x0.adoptText(x1),
      KN: x0 => x0.preventDefault(),
      KO: x0 => x0.createRange(),
      KP: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      KQ: x0 => x0.offsetHeight,
      KR: x0 => x0.createMediaStreamDestination(),
      KS: x0 => x0.geolocation,
      KT: (x0,x1) => x0.readEntries(x1),
      L: o => o === undefined,
      LB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      LC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      LD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      LE: (o, i) => o[i],
      LF: x0 => x0.index,
      LG: x0 => x0.body,
      LH: x0 => x0.close(),
      LI: x0 => x0.readyState,
      LJ: x0 => x0.label,
      LK: x0 => x0.deviceId,
      LL: (x0,x1) => x0.addTrack(x1),
      LM: x0 => x0.first(),
      LN: x0 => x0.name,
      LO: (x0,x1) => x0.selectNode(x1),
      LP: x0 => x0.keyCode,
      LQ: x0 => x0.offsetWidth,
      LR: (x0,x1,x2) => ({mimeType: x0,audioBitsPerSecond: x1,bitsPerSecond: x2}),
      LS: (x0,x1) => x0.querySelector(x1),
      LT: x0 => x0.isDirectory,
      M: o => String(o),
      MB: (x0,x1,x2) => new DataView(x0,x1,x2),
      MC: x0 => x0.style,
      MD: (x0,x1) => x0.closest(x1),
      ME: o => o.length,
      MF: s => s.toUpperCase(),
      MG: (x0,x1) => { x0.display = x1 },
      MH: x0 => new Uint8Array(x0),
      MI: (x0,x1) => { x0.binaryType = x1 },
      MJ: x0 => x0.close(),
      MK: x0 => x0.resizeMode,
      ML: (x0,x1) => { x0.srcObject = x1 },
      MM: x0 => x0.next(),
      MN: x0 => x0.size,
      MO: x0 => x0.getSelection(),
      MP: (x0,x1) => x0.scrollIntoView(x1),
      MQ: x0 => x0.stopPropagation(),
      MR: (x0,x1) => new MediaRecorder(x0,x1),
      MS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      MT: (x0,x1) => x0[x1],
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
      NH: (x0,x1,x2) => x0.set(x1,x2),
      NI: (x0,x1,x2) => x0.addTransceiver(x1,x2),
      NJ: x0 => x0.track,
      NK: x0 => x0.facingMode,
      NL: (x0,x1) => { x0.autoplay = x1 },
      NM: x0 => x0.current(),
      NN: x0 => x0.length,
      NO: x0 => x0.removeAllRanges(),
      NP: x0 => x0.multiViewEnabled,
      NQ: x0 => x0.disabled,
      NR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NT: x0 => x0.length,
      O: (x0,x1) => x0.didCreateEngineInitializer(x1),
      OB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      OC: o => o,
      OD: (handle) => clearTimeout(handle),
      OE: x0 => x0.language,
      OF: (a, s) => a.join(s),
      OG: () => globalThis.document,
      OH: x0 => x0.buffer,
      OI: (x0,x1,x2) => ({candidate: x0,sdpMid: x1,sdpMLineIndex: x2}),
      OJ: x0 => new RTCPeerConnection(x0),
      OK: x0 => x0.frameRate,
      OL: (x0,x1) => { x0.id = x1 },
      OM: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      ON: x0 => x0.files,
      OO: (x0,x1) => x0.addRange(x1),
      OP: (x0,x1) => x0.replaceWith(x1),
      OQ: (x0,x1) => { x0.min = x1 },
      OR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      OS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      OT: x0 => x0.items,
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
      PH: x0 => x0.wasmMemory,
      PI: (x0,x1) => x0.addIceCandidate(x1),
      PJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PK: x0 => x0.aspectRatio,
      PL: x0 => x0.mid,
      PM: x0 => x0.v8BreakIterator,
      PN: x0 => x0.dataTransfer,
      PO: () => globalThis.window,
      PP: (x0,x1) => { x0.className = x1 },
      PQ: (x0,x1) => { x0.max = x1 },
      PR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      PS: (x0,x1) => { x0.onerror = x1 },
      PT: x0 => x0.onLine,
      Q: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      QB: o => o.byteOffset,
      QC: (x0,x1) => x0.warn(x1),
      QD: x0 => x0.platform,
      QE: () => globalThis.window.FinalizationRegistry,
      QF: () => globalThis.console,
      QG: x0 => x0.pop(),
      QH: () => globalThis.window._flutter_skwasmInstance,
      QI: x0 => x0.type,
      QJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      QK: x0 => x0.height,
      QL: x0 => x0.receiver,
      QM: () => globalThis.Intl,
      QN: (x0,x1) => x0.getData(x1),
      QO: (x0,x1) => { x0.innerText = x1 },
      QP: (x0,x1) => { x0.tabIndex = x1 },
      QQ: (x0,x1) => { x0.disabled = x1 },
      QR: x0 => x0.resume(),
      QS: (x0,x1) => { x0.oncancel = x1 },
      QT: (x0,x1) => x0.createMediaElementSource(x1),
      R: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      RB: o => o.buffer,
      RC: x0 => x0.console,
      RD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      RE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RF: s => s.trimRight(),
      RG: x0 => x0.close(),
      RH: (x0,x1,x2,x3,x4,x5) => x0.createImageBitmap(x1,x2,x3,x4,x5),
      RI: x0 => x0.sdp,
      RJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RK: x0 => x0.width,
      RL: x0 => x0.getTransceivers(),
      RM: (x0,x1) => x0.segment(x1),
      RN: x0 => x0.clipboardData,
      RO: x0 => x0.offsetY,
      RP: (x0,x1) => { x0.action = x1 },
      RQ: (x0,x1) => { x0.scrollLeft = x1 },
      RR: (x0,x1) => x0.createMediaStreamSource(x1),
      RS: (x0,x1) => { x0.onchange = x1 },
      RT: x0 => x0.createGain(),
      S: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SB: Function.prototype.call.bind(DataView.prototype.getUint8),
      SC: () => globalThis.window,
      SD: Date.now,
      SE: x0 => new window.FinalizationRegistry(x0),
      SF: x0 => x0.blur(),
      SG: x0 => x0.tag,
      SH: (x0,x1,x2) => x0.createImageBitmap(x1,x2),
      SI: x0 => x0.remoteDescription,
      SJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      SK: x0 => x0.channelCount,
      SL: x0 => x0.id,
      SM: x0 => x0.index,
      SN: (a, i) => a.splice(i, 1)[0],
      SO: x0 => x0.offsetX,
      SP: (x0,x1) => { x0.method = x1 },
      SQ: (x0,x1) => { x0.spellcheck = x1 },
      SR: (x0,x1) => x0.start(x1),
      SS: x0 => x0.lastModified,
      ST: x0 => x0.createStereoPanner(),
      T: x0 => new Promise(x0),
      TB: (b, o) => new DataView(b, o),
      TC: (o, c) => o instanceof c,
      TD: (x0,x1) => x0.contains(x1),
      TE: (x0,x1) => x0.unregister(x1),
      TF: x0 => x0.button,
      TG: x0 => x0.getNotifications(),
      TH: (x0,x1) => x0.createImageBitmap(x1),
      TI: (x0,x1) => ({type: x0,sdp: x1}),
      TJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TK: x0 => x0.latency,
      TL: x0 => x0.localDescription,
      TM: x0 => x0.next(),
      TN: () => globalThis.Notification.requestPermission(),
      TO: x0 => x0.button,
      TP: (x0,x1) => { x0.noValidate = x1 },
      TQ: (x0,x1) => { x0.disabled = x1 },
      TR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TS: x0 => x0.files,
      TT: (x0,x1) => { x0.value = x1 },
      U: (x0,x1,x2) => x0.call(x1,x2),
      UB: (b, o, l) => new DataView(b, o, l),
      UC: (x0,x1) => x0.exec(x1),
      UD: (decoder, codeUnits) => decoder.decode(codeUnits),
      UE: x0 => x0.preventDefault(),
      UF: (x0,x1) => x0.prepend(x1),
      UG: (o, p, v) => o[p] = v,
      UH: x0 => new Blob(x0),
      UI: (x0,x1) => x0.setRemoteDescription(x1),
      UJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UK: x0 => x0.noiseSuppression,
      UL: x0 => x0.label,
      UM: x0 => x0.value,
      UN: () => new XMLHttpRequest(),
      UO: x0 => x0.classList,
      UP: x0 => x0.click(),
      UQ: (x0,x1) => x0.cancelVideoFrameCallback(x1),
      UR: (x0,x1) => { x0.onended = x1 },
      US: x0 => x0.target,
      UT: x0 => x0.gain,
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
      VI: (x0,x1,x2) => x0.addEventListener(x1,x2),
      VJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      VK: x0 => x0.autoGainControl,
      VL: x0 => x0.kind,
      VM: x0 => x0.done,
      VN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      VO: x0 => x0.sheet,
      VP: (x0,x1) => x0.getElementsByClassName(x1),
      VQ: (x0,x1) => x0.cancelAnimationFrame(x1),
      VR: x0 => x0.disconnect(),
      VS: (x0,x1) => x0.replaceChildren(x1),
      VT: (x0,x1) => { x0.crossOrigin = x1 },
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
      WG: (x0,x1) => x0.send(x1),
      WH: (x0,x1) => { x0.src = x1 },
      WI: x0 => x0.getSelectedCandidatePair(),
      WJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      WK: x0 => x0.echoCancellation,
      WL: x0 => x0.groupId,
      WM: x0 => x0.iterator,
      WN: x0 => x0.send(),
      WO: x0 => x0.head,
      WP: (x0,x1) => x0.dispatchEvent(x1),
      WQ: x0 => x0.canvasKitMaximumSurfaces,
      WR: (x0,x1) => x0.removeTrack(x1),
      WS: (x0,x1) => { x0.accept = x1 },
      WT: x0 => x0.extraAssets,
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
      XG: (handle) => clearInterval(handle),
      XH: x0 => x0.duration,
      XI: x0 => x0.usernameFragment,
      XJ: x0 => x0.id,
      XK: x0 => x0.sampleSize,
      XL: x0 => x0.deviceId,
      XM: () => globalThis.Symbol,
      XN: x0 => x0.type,
      XO: x0 => globalThis.destinovaSecrets.read(x0),
      XP: (x0,x1) => x0.createEvent(x1),
      XQ: x0 => x0.nextSibling,
      XR: x0 => x0.close(),
      XS: (x0,x1) => { x0.multiple = x1 },
      XT: x0 => x0.fontManifest,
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
      YG: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      YH: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      YI: x0 => x0.sdpMLineIndex,
      YJ: x0 => x0.streams,
      YK: x0 => x0.sampleRate,
      YL: x0 => x0.enumerateDevices(),
      YM: (x0,x1) => new Intl.Segmenter(x0,x1),
      YN: x0 => x0.response,
      YO: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      YP: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      YQ: (x0,x1) => x0.debug(x1),
      YR: (x0,x1) => x0.warn(x1),
      YS: (x0,x1) => { x0.type = x1 },
      YT: x0 => x0.assetManifest,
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
      ZG: () => Date.now(),
      ZH: (x0,x1) => x0.decode(x1),
      ZI: x0 => x0.sdpMid,
      ZJ: x0 => x0.transceiver,
      ZK: x0 => globalThis.RTCRtpSender.getCapabilities(x0),
      ZL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      ZM: x0 => x0.Segmenter,
      ZN: (x0,x1) => { x0.responseType = x1 },
      ZO: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      ZP: x0 => x0.readText(),
      ZQ: x0 => x0.hostElement,
      ZR: () => globalThis.console,
      ZS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      ZT: x0 => x0.buildConfig,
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
      aG: x0 => x0.id,
      aH: x0 => x0.image,
      aI: x0 => x0.candidate,
      aJ: x0 => x0.receiver,
      aK: x0 => x0.getAudioTracks(),
      aL: (x0,x1) => { x0.ondevicechange = x1 },
      aM: () => new TextDecoder(),
      aN: x0 => x0.decode(),
      aO: x0 => x0.history,
      aP: x0 => x0.clipboard,
      aQ: x0 => x0.location,
      aR: (x0,x1) => x0.connect(x1),
      aS: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      aT: x0 => x0.length,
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
      bG: (x0,x1) => { x0.enabled = x1 },
      bH: x0 => x0.close(),
      bI: x0 => x0.remote,
      bJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      bK: x0 => x0.getVideoTracks(),
      bL: x0 => x0.payload,
      bM: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      bN: (x0,x1) => { x0.src = x1 },
      bO: x0 => x0.search,
      bP: (x0,x1) => x0.writeText(x1),
      bQ: (x0,x1) => x0.getModifierState(x1),
      bR: x0 => x0.createAnalyser(),
      bS: x0 => x0.height,
      bT: x0 => x0.getReader(),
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
      cG: (x0,x1,x2) => x0.showNotification(x1,x2),
      cH: (x0,x1,x2,x3,x4) => ({type: x0,data: x1,premultiplyAlpha: x2,colorSpaceConversion: x3,preferAnimation: x4}),
      cI: x0 => x0.local,
      cJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      cK: (x0,x1) => x0.getDisplayMedia(x1),
      cL: x0 => x0.reply,
      cM: a => a.pop(),
      cN: (x0,x1) => x0.createElement(x1),
      cO: x0 => x0.location,
      cP: x0 => x0.unlock(),
      cQ: x0 => x0.metaKey,
      cR: (x0,x1) => { x0.smoothingTimeConstant = x1 },
      cS: x0 => x0.width,
      cT: x0 => x0.value,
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
      dG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9,x10,x11,x12) => ({dir: x0,lang: x1,body: x2,tag: x3,image: x4,icon: x5,badge: x6,timestamp: x7,renotify: x8,silent: x9,requireInteraction: x10,data: x11,actions: x12}),
      dH: x0 => new window.ImageDecoder(x0),
      dI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      dJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      dK: (x0,x1) => ({video: x0,audio: x1}),
      dL: x0 => x0.id,
      dM: x0 => globalThis.window.crypto.getRandomValues(x0),
      dN: () => globalThis.document,
      dO: x0 => x0.pathname,
      dP: (x0,x1) => x0.lock(x1),
      dQ: x0 => x0.altKey,
      dR: (x0,x1) => { x0.fftSize = x1 },
      dS: (x0,x1) => { x0.src = x1 },
      dT: x0 => x0.done,
      e: () => globalThis,
      eB: Function.prototype.call.bind(DataView.prototype.getInt32),
      eC: (string, token) => string.split(token),
      eD: x0 => x0.classList,
      eE: x0 => x0.x,
      eF: (x0,x1) => { x0.content = x1 },
      eG: x0 => x0.active,
      eH: x0 => x0.name,
      eI: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      eJ: x0 => x0.muted,
      eK: (x0,x1) => x0.getUserMedia(x1),
      eL: x0 => x0.action,
      eM: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      eN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      eO: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      eP: x0 => x0.orientation,
      eQ: x0 => x0.ctrlKey,
      eR: (x0,x1) => { x0.onerror = x1 },
      eS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      eT: x0 => x0.read(),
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
      fG: () => globalThis.Notification.permission,
      fH: x0 => x0.repetitionCount,
      fI: (o, a) => o === a,
      fJ: x0 => x0.enabled,
      fK: x0 => x0.mediaDevices,
      fL: x0 => x0.data,
      fM: x0 => x0.x,
      fN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      fO: x0 => x0.state,
      fP: (x0,x1) => x0.querySelector(x1),
      fQ: x0 => x0.isComposing,
      fR: x0 => x0.message,
      fS: x0 => x0.maxTouchPoints,
      fT: x0 => x0.body,
      g: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gB: o => o instanceof Uint16Array,
      gC: (a, i) => a[i],
      gD: x0 => x0.hasFocus(),
      gE: x0 => x0.left,
      gF: (x0,x1) => x0.removeChild(x1),
      gG: (x0,x1,x2,x3) => x0.putImageData(x1,x2,x3),
      gH: x0 => x0.frameCount,
      gI: x0 => x0.getSenders(),
      gJ: x0 => x0.label,
      gK: (a, i) => a.splice(i, 1),
      gL: x0 => x0.serviceWorker,
      gM: x0 => x0.d,
      gN: (x0,x1,x2) => x0.addEventListener(x1,x2),
      gO: x0 => x0.hash,
      gP: (x0,x1) => { x0.title = x1 },
      gQ: x0 => x0.code,
      gR: (x0,x1) => { x0.onstop = x1 },
      gS: x0 => x0.hardwareConcurrency,
      gT: x0 => x0.assetBase,
      h: (x0,x1) => ({addView: x0,removeView: x1}),
      hB: Function.prototype.call.bind(DataView.prototype.getUint16),
      hC: a => a.length,
      hD: x0 => x0.shiftKey,
      hE: x0 => x0.scrollTop,
      hF: x0 => x0.firstChild,
      hG: x0 => x0.arrayBuffer(),
      hH: x0 => x0.selectedTrack,
      hI: x0 => x0.transport,
      hJ: x0 => x0.kind,
      hK: (x0,x1) => x0.applyConstraints(x1),
      hL: x0 => x0.navigator,
      hM: (x0,x1) => globalThis.crypto.subtle.exportKey(x0,x1),
      hN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      hO: x0 => x0.state,
      hP: (x0,x1) => x0.vibrate(x1),
      hQ: x0 => x0.repeat,
      hR: x0 => x0.mimeType,
      hS: x0 => x0.vendorSub,
      hT: x0 => x0.loader,
      i: (l, r) => l === r,
      iB: o => o instanceof Int16Array,
      iC: (x0,x1) => x0.test(x1),
      iD: x0 => x0.body,
      iE: x0 => x0.offsetTop,
      iF: x0 => x0.viewConstraints,
      iG: (x0,x1) => x0.transferFromImageBitmap(x1),
      iH: x0 => x0.completed,
      iI: x0 => x0.iceTransport,
      iJ: x0 => x0.track,
      iK: x0 => x0.getConstraints(),
      iL: () => globalThis.window,
      iM: x0 => x0.privateKey,
      iN: x0 => x0.send(),
      iO: (x0,x1) => x0.go(x1),
      iP: x0 => x0.content,
      iQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      iR: (x0,x1) => { x0.ondataavailable = x1 },
      iS: x0 => x0.productSub,
      iT: () => globalThis._flutter,
      j: x0 => x0.random(),
      jB: Function.prototype.call.bind(DataView.prototype.getInt16),
      jC: x0 => x0.userAgent,
      jD: x0 => x0.visibilityState,
      jE: x0 => x0.scrollLeft,
      jF: x0 => x0.hostElement,
      jG: x0 => x0.rasterEndMilliseconds,
      jH: x0 => x0.ready,
      jI: x0 => x0.transport,
      jJ: (x0,x1) => { x0.onicegatheringstatechange = x1 },
      jK: (x0,x1) => x0.replaceTrack(x1),
      jL: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      jM: (x0,x1,x2) => globalThis.crypto.subtle.generateKey(x0,x1,x2),
      jN: x0 => x0.status,
      jO: (x0,x1) => x0.querySelectorAll(x1),
      jP: (x0,x1) => { x0.visibility = x1 },
      jQ: (x0,x1) => { x0.loop = x1 },
      jR: x0 => x0.data,
      jS: x0 => x0.product,
      k: o => o,
      kB: o => o instanceof Uint8ClampedArray,
      kC: x0 => x0.navigator,
      kD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      kE: x0 => x0.offsetLeft,
      kF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kG: x0 => x0.rasterStartMilliseconds,
      kH: x0 => x0.tracks,
      kI: x0 => x0.sctp,
      kJ: x0 => x0.iceGatheringState,
      kK: x0 => x0.getStats(),
      kL: x0 => x0.abort(),
      kM: (x0,x1,x2,x3,x4,x5) => x0.drawImage(x1,x2,x3,x4,x5),
      kN: x0 => x0.response,
      kO: x0 => x0.maxHeight,
      kP: x0 => x0.visibility,
      kQ: (x0,x1) => x0.start(x1),
      kR: x0 => x0.stream,
      kS: x0 => x0.platform,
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
      lG: x0 => x0.imageBitmaps,
      lH: o => {
        const proto = Object.getPrototypeOf(o);
        return proto === Object.prototype || proto === null;
      },
      lI: x0 => x0.signalingState,
      lJ: x0 => x0.candidate,
      lK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      lL: () => new AbortController(),
      lM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lN: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      lO: x0 => x0.maxWidth,
      lP: (x0,x1) => { x0.top = x1 },
      lQ: (x0,x1) => x0.end(x1),
      lR: (x0,x1) => { x0.channelCount = x1 },
      lS: x0 => x0.languages,
      m: () => globalThis.Math,
      mB: Function.prototype.call.bind(DataView.prototype.setInt32),
      mC: Object.is,
      mD: x0 => new Intl.Locale(x0),
      mE: x0 => x0.offsetY,
      mF: () => typeof dartUseDateNowForTicks !== "undefined",
      mG: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof ArrayBuffer) return 1;
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
          return 2;
        }
        return 3;
      },
      mH: o => Object.keys(o),
      mI: (x0,x1) => ({type: x0,sdp: x1}),
      mJ: x0 => x0.channel,
      mK: x0 => x0.play(),
      mL: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      mM: (x0,x1,x2,x3) => x0.toBlob(x1,x2,x3),
      mN: (x0,x1) => { x0.responseType = x1 },
      mO: x0 => x0.minHeight,
      mP: (x0,x1) => { x0.left = x1 },
      mQ: x0 => x0.length,
      mR: x0 => globalThis.MediaRecorder.isTypeSupported(x0),
      mS: x0 => x0.language,
      n: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      nB: Function.prototype.call.bind(DataView.prototype.setUint32),
      nC: x0 => x0.vendor,
      nD: x0 => x0.region,
      nE: x0 => x0.offsetX,
      nF: () => Date.now(),
      nG: (x0,x1) => { x0.height = x1 },
      nH: () => globalThis.window.ImageDecoder,
      nI: (x0,x1) => x0.setLocalDescription(x1),
      nJ: (x0,x1) => x0.createOffer(x1),
      nK: x0 => x0.state,
      nL: (x0,x1) => globalThis.fetch(x0,x1),
      nM: (x0,x1) => x0.removeAttribute(x1),
      nN: () => new XMLHttpRequest(),
      nO: x0 => x0.minWidth,
      nP: (x0,x1) => { x0.position = x1 },
      nQ: x0 => x0.buffered,
      nR: x0 => x0.sampleRate,
      nS: x0 => x0.deviceMemory,
      o: b => !!b,
      oB: Function.prototype.call.bind(DataView.prototype.setInt16),
      oC: (x0,x1) => x0.createTextNode(x1),
      oD: x0 => x0.script,
      oE: (o, p, r) => o.replace(p, () => r),
      oF: () => 1000 * performance.now(),
      oG: (x0,x1) => { x0.width = x1 },
      oH: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      oI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      oJ: x0 => x0.restartIce(),
      oK: () => new AudioContext(),
      oL: (x0,x1) => x0.get(x1),
      oM: x0 => x0.load(),
      oN: x0 => x0.naturalHeight,
      oO: (x0,x1) => x0.removeProperty(x1),
      oP: (x0,x1) => { x0.opacity = x1 },
      oQ: (x0,x1) => { x0.width = x1 },
      oR: x0 => ({sampleRate: x0}),
      oS: x0 => x0.appName,
      p: () => globalThis.document,
      pB: Function.prototype.call.bind(DataView.prototype.setUint16),
      pC: (x0,x1) => { x0.id = x1 },
      pD: x0 => x0.language,
      pE: (o, p, r) => o.replaceAll(p, () => r),
      pF: (x0,x1) => x0.requestAnimationFrame(x1),
      pG: x0 => x0.convertToBlob(),
      pH: (a, s, e) => a.slice(s, e),
      pI: x0 => x0.input,
      pJ: (x0,x1) => x0.removeTrack(x1),
      pK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      pL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      pM: x0 => x0.type,
      pN: x0 => x0.naturalWidth,
      pO: (x0,x1) => x0.add(x1),
      pP: (x0,x1) => { x0.pointerEvents = x1 },
      pQ: (x0,x1) => { x0.height = x1 },
      pR: x0 => new AudioContext(x0),
      pS: x0 => x0.appCodeName,
      q: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qB: Function.prototype.call.bind(DataView.prototype.setUint8),
      qC: (x0,x1) => { x0.nonce = x1 },
      qD: x0 => x0.languages,
      qE: x0 => x0.deltaMode,
      qF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qG: (x0,x1,x2) => new ImageData(x0,x1,x2),
      qH: (x0,x1) => x0.getRandomValues(x1),
      qI: (x0,x1) => x0.createAnswer(x1),
      qJ: x0 => x0.sender,
      qK: x0 => ({type: x0}),
      qL: (x0,x1) => x0.forEach(x1),
      qM: x0 => x0.height,
      qN: (x0,x1) => { x0.pointerEvents = x1 },
      qO: x0 => x0.data,
      qP: (x0,x1) => { x0.transform = x1 },
      qQ: (x0,x1) => { x0.border = x1 },
      qR: x0 => x0.state,
      qS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      r: (x0,x1) => x0.focus(x1),
      rB: Function.prototype.call.bind(DataView.prototype.setInt8),
      rC: x0 => x0.nonce,
      rD: (x0,x1) => x0.observe(x1),
      rE: x0 => x0.deltaY,
      rF: x0 => x0.now(),
      rG: (x0,x1) => x0.getContext(x1),
      rH: () => globalThis.crypto,
      rI: x0 => x0.type,
      rJ: x0 => x0.getParameters(),
      rK: (x0,x1) => new Blob(x0,x1),
      rL: x0 => x0.name,
      rM: x0 => x0.width,
      rN: (x0,x1) => { x0.height = x1 },
      rO: (x0,x1) => x0.removeAttribute(x1),
      rP: (x0,x1) => x0.appendChild(x1),
      rQ: (x0,x1) => { x0.volume = x1 },
      rR: x0 => x0.pause(),
      rS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      s: () => ({}),
      sB: Function.prototype.call.bind(DataView.prototype.getInt8),
      sC: () => globalThis.window.flutterConfiguration,
      sD: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sE: x0 => x0.deltaX,
      sF: x0 => x0.performance,
      sG: (x0,x1) => new OffscreenCanvas(x0,x1),
      sH: l => new DataView(new ArrayBuffer(l)),
      sI: x0 => x0.sdp,
      sJ: (x0,x1) => x0.setParameters(x1),
      sK: x0 => globalThis.URL.createObjectURL(x0),
      sL: x0 => x0.statusText,
      sM: (x0,x1) => x0.getContext(x1),
      sN: (x0,x1) => { x0.width = x1 },
      sO: (x0,x1) => { x0.value = x1 },
      sP: x0 => x0.document,
      sQ: (x0,x1) => { x0.playbackRate = x1 },
      sR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      sS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      tG: x0 => x0.allocationSize(),
      tH: (x0,x1,x2,x3) => x0.call(x1,x2,x3),
      tI: (x0,x1) => x0.setConfiguration(x1),
      tJ: (x0,x1) => { x0.encodings = x1 },
      tK: x0 => globalThis.URL.revokeObjectURL(x0),
      tL: x0 => x0.url,
      tM: (x0,x1) => { x0.height = x1 },
      tN: x0 => x0.style,
      tO: (x0,x1) => { x0.value = x1 },
      tP: (x0,x1,x2) => x0.setAttribute(x1,x2),
      tQ: x0 => x0.pause(),
      tR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      uG: (x0,x1) => x0.copyTo(x1),
      uH: () => globalThis.destinovaAppV1,
      uI: x0 => x0.bufferedAmountLowThreshold,
      uJ: x0 => x0.getStats(),
      uK: o => o.byteLength,
      uL: x0 => x0.status,
      uM: (x0,x1) => { x0.width = x1 },
      uN: x0 => x0.src,
      uO: x0 => x0.value,
      uP: x0 => x0.message,
      uQ: x0 => x0.message,
      uR: x0 => x0.destination,
      uS: (x0,x1) => { x0.ondragleave = x1 },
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
      vG: (x0,x1) => { x0.height = x1 },
      vH: x0 => x0.getRegistration(),
      vI: x0 => x0.bufferedAmount,
      vJ: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      vK: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      vL: x0 => x0.getReader(),
      vM: x0 => x0.videoHeight,
      vN: () => new FileReader(),
      vO: x0 => x0.selectionDirection,
      vP: x0 => x0.code,
      vQ: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      vR: (x0,x1) => { x0.onmessage = x1 },
      vS: x0 => x0.clientY,
      w: x0 => new Int8Array(x0),
      wB: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      wC: x0 => x0.visualViewport,
      wD: (x0,x1) => x0.getComputedStyle(x1),
      wE: x0 => x0.right,
      wF: (map, o) => map.get(o),
      wG: (x0,x1) => { x0.width = x1 },
      wH: (x0,x1) => x0.register(x1),
      wI: (x0,x1) => { x0.bufferedAmountLowThreshold = x1 },
      wJ: x0 => x0.clockRate,
      wK: (x0,x1,x2) => globalThis.crypto.subtle.decrypt(x0,x1,x2),
      wL: x0 => x0.read(),
      wM: x0 => x0.videoWidth,
      wN: (x0,x1) => x0.readAsArrayBuffer(x1),
      wO: x0 => x0.selectionStart,
      wP: x0 => x0.error,
      wQ: (x0,x1) => x0.getItem(x1),
      wR: x0 => x0.port,
      wS: x0 => x0.clientX,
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
      xG: (x0,x1) => x0.toDataURL(x1),
      xH: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      xI: (x0,x1,x2,x3) => ({ordered: x0,protocol: x1,negotiated: x2,id: x3}),
      xJ: x0 => x0.payloadType,
      xK: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      xL: x0 => x0.value,
      xM: (x0,x1) => { x0.currentTime = x1 },
      xN: x0 => x0.result,
      xO: x0 => x0.selectionEnd,
      xP: (x0,x1) => { x0.controls = x1 },
      xQ: x0 => x0.localStorage,
      xR: x0 => new Blob(x0),
      xS: (x0,x1) => { x0.ondragover = x1 },
      y: x0 => new Uint8Array(x0),
      yB: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      yC: x0 => x0.height,
      yD: x0 => x0.computedStyleMap(),
      yE: x0 => x0.clientX,
      yF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      yG: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      yH: (x0,x1) => { x0.onmessage = x1 },
      yI: (x0,x1,x2) => x0.createDataChannel(x1,x2),
      yJ: x0 => x0.active,
      yK: () => globalThis.window.isSecureContext,
      yL: x0 => x0.done,
      yM: x0 => x0.duration,
      yN: x0 => x0.click(),
      yO: x0 => x0.value,
      yP: x0 => x0.hasChildNodes(),
      yQ: (x0,x1) => x0.key(x1),
      yR: (x0,x1) => x0.addModule(x1),
      yS: (x0,x1) => { x0.ondragenter = x1 },
      z: x0 => new Uint8ClampedArray(x0),
      zB: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      zC: x0 => x0.width,
      zD: (x0,x1) => x0.get(x1),
      zE: x0 => x0.changedTouches,
      zF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      zG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9) => x0.drawImage(x1,x2,x3,x4,x5,x6,x7,x8,x9),
      zH: x0 => x0.stop(),
      zI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      zJ: x0 => x0.headerExtensions,
      zK: () => globalThis.crypto.subtle,
      zL: x0 => x0.cancel(),
      zM: (x0,x1) => { x0.src = x1 },
      zN: (x0,x1) => { x0.download = x1 },
      zO: x0 => x0.selectionDirection,
      zP: (x0,x1) => { x0.objectFit = x1 },
      zQ: x0 => x0.length,
      zR: x0 => ({parameterData: x0}),
      zS: (x0,x1) => { x0.ondrop = x1 },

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

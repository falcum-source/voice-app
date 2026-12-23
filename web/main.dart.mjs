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
      AG: x0 => x0.deref(),
      AH: (x0,x1) => x0.getContext(x1),
      AI: x0 => x0.headers,
      AJ: x0 => x0.remoteDescription,
      AK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AL: x0 => x0.channelCount,
      AM: x0 => x0.serviceWorker,
      AN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AO: (x0,x1) => { x0.responseType = x1 },
      AP: x0 => x0.minHeight,
      AQ: (x0,x1) => { x0.left = x1 },
      AR: x0 => x0.length,
      AS: x0 => globalThis.MediaRecorder.isTypeSupported(x0),
      AT: x0 => x0.language,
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
      BG: () => globalThis.WeakRef,
      BH: x0 => x0.document,
      BI: x0 => x0.signal,
      BJ: (x0,x1) => ({type: x0,sdp: x1}),
      BK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BL: x0 => x0.latency,
      BM: x0 => x0.navigator,
      BN: (x0,x1,x2,x3) => x0.toBlob(x1,x2,x3),
      BO: () => new XMLHttpRequest(),
      BP: x0 => x0.minWidth,
      BQ: (x0,x1) => { x0.position = x1 },
      BR: x0 => x0.buffered,
      BS: x0 => x0.sampleRate,
      BT: x0 => x0.deviceMemory,
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: x0 => new Uint16Array(x0),
      CC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      CD: x0 => x0.tabIndex,
      CE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CF: x0 => x0.touches,
      CG: (d, digits) => d.toFixed(digits),
      CH: x0 => x0.displayHeight,
      CI: () => globalThis.window,
      CJ: (x0,x1) => x0.setRemoteDescription(x1),
      CK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CL: x0 => x0.noiseSuppression,
      CM: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      CN: (x0,x1) => x0.removeAttribute(x1),
      CO: x0 => x0.naturalHeight,
      CP: (x0,x1) => x0.removeProperty(x1),
      CQ: (x0,x1) => { x0.opacity = x1 },
      CR: (x0,x1) => { x0.width = x1 },
      CS: x0 => ({sampleRate: x0}),
      CT: x0 => x0.appName,
      D: Function.prototype.call.bind(BigInt.prototype.toString),
      DB: x0 => new Int32Array(x0),
      DC: (x0,x1) => x0.querySelector(x1),
      DD: (x0,x1) => x0.contains(x1),
      DE: x0 => x0.matches,
      DF: x0 => x0.pressure,
      DG: (o, m, a) => o[m].apply(o, a),
      DH: x0 => x0.format,
      DI: (x0,x1,x2) => x0.append(x1,x2),
      DJ: (x0,x1,x2) => x0.addEventListener(x1,x2),
      DK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      DL: x0 => x0.autoGainControl,
      DM: (x0,x1) => globalThis.fetch(x0,x1),
      DN: x0 => x0.load(),
      DO: x0 => x0.naturalWidth,
      DP: (x0,x1) => x0.add(x1),
      DQ: (x0,x1) => { x0.pointerEvents = x1 },
      DR: (x0,x1) => { x0.height = x1 },
      DS: x0 => new AudioContext(x0),
      DT: x0 => x0.appCodeName,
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
      EG: () => {
        // On browsers return `globalThis.location.href`
        if (globalThis.location != null) {
          return globalThis.location.href;
        }
        return null;
      },
      EH: x0 => x0.height,
      EI: (x0,x1) => x0.getRandomValues(x1),
      EJ: x0 => x0.getSelectedCandidatePair(),
      EK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      EL: x0 => x0.echoCancellation,
      EM: (x0,x1) => x0.get(x1),
      EN: x0 => x0.type,
      EO: (x0,x1) => { x0.pointerEvents = x1 },
      EP: x0 => x0.data,
      EQ: (x0,x1) => { x0.transform = x1 },
      ER: (x0,x1) => { x0.border = x1 },
      ES: x0 => x0.state,
      ET: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      F: () => new Error().stack,
      FB: x0 => new Uint32Array(x0),
      FC: x0 => x0.length,
      FD: x0 => x0.parentNode,
      FE: x0 => x0.matches,
      FF: x0 => x0.tiltX,
      FG: (x0,x1) => x0.createElement(x1),
      FH: (x0,x1,x2,x3,x4) => x0.getImageData(x1,x2,x3,x4),
      FI: () => globalThis.crypto,
      FJ: x0 => x0.usernameFragment,
      FK: x0 => x0.id,
      FL: x0 => x0.sampleSize,
      FM: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      FN: x0 => x0.height,
      FO: (x0,x1) => { x0.height = x1 },
      FP: (x0,x1) => x0.removeAttribute(x1),
      FQ: (x0,x1) => x0.appendChild(x1),
      FR: (x0,x1) => { x0.volume = x1 },
      FS: x0 => x0.pause(),
      FT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      G: s => JSON.stringify(s),
      GB: x0 => new Float32Array(x0),
      GC: (x0,x1) => x0.querySelectorAll(x1),
      GD: x0 => x0.tagName,
      GE: o => typeof o === 'function' && o[jsWrappedDartFunctionSymbol] === true,
      GF: x0 => x0.pointerType,
      GG: (x0,x1) => x0.append(x1),
      GH: x0 => x0.data,
      GI: l => new DataView(new ArrayBuffer(l)),
      GJ: x0 => x0.sdpMLineIndex,
      GK: x0 => x0.streams,
      GL: x0 => x0.sampleRate,
      GM: (x0,x1) => x0.forEach(x1),
      GN: x0 => x0.width,
      GO: (x0,x1) => { x0.width = x1 },
      GP: (x0,x1) => { x0.value = x1 },
      GQ: x0 => x0.document,
      GR: (x0,x1) => { x0.playbackRate = x1 },
      GS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      GT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      HG: x0 => x0.remove(),
      HH: x0 => x0.naturalHeight,
      HI: (x0,x1,x2,x3) => x0.call(x1,x2,x3),
      HJ: x0 => x0.sdpMid,
      HK: x0 => x0.transceiver,
      HL: x0 => globalThis.RTCRtpSender.getCapabilities(x0),
      HM: x0 => x0.name,
      HN: (x0,x1) => x0.getContext(x1),
      HO: x0 => x0.style,
      HP: (x0,x1) => { x0.value = x1 },
      HQ: (x0,x1,x2) => x0.setAttribute(x1,x2),
      HR: x0 => x0.pause(),
      HS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      HT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      I: Function.prototype.call.bind(String.prototype.indexOf),
      IB: x0 => new Float64Array(x0),
      IC: x0 => x0.remove(),
      ID: x0 => x0.clientY,
      IE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IF: x0 => x0.getCoalescedEvents(),
      IG: (x0,x1) => { x0.src = x1 },
      IH: x0 => x0.naturalWidth,
      II: () => globalThis.destinovaAppV1,
      IJ: x0 => x0.candidate,
      IK: x0 => x0.receiver,
      IL: x0 => x0.getAudioTracks(),
      IM: x0 => x0.url,
      IN: (x0,x1) => { x0.height = x1 },
      IO: x0 => x0.src,
      IP: x0 => x0.value,
      IQ: x0 => x0.message,
      IR: x0 => x0.message,
      IS: x0 => x0.destination,
      IT: (x0,x1) => { x0.ondragleave = x1 },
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
      JG: x0 => x0.body,
      JH: x0 => x0.displayWidth,
      JI: x0 => x0.getRegistration(),
      JJ: x0 => x0.remote,
      JK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      JL: x0 => x0.getVideoTracks(),
      JM: x0 => x0.getReader(),
      JN: (x0,x1) => { x0.width = x1 },
      JO: () => new FileReader(),
      JP: x0 => x0.selectionDirection,
      JQ: x0 => x0.code,
      JR: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      JS: (x0,x1) => { x0.onmessage = x1 },
      JT: x0 => x0.clientY,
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
      KG: (x0,x1) => { x0.display = x1 },
      KH: x0 => x0.width,
      KI: (x0,x1) => x0.register(x1),
      KJ: x0 => x0.local,
      KK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      KL: (x0,x1) => x0.getDisplayMedia(x1),
      KM: x0 => x0.read(),
      KN: x0 => x0.videoHeight,
      KO: (x0,x1) => x0.readAsArrayBuffer(x1),
      KP: x0 => x0.selectionStart,
      KQ: x0 => x0.error,
      KR: (x0,x1) => x0.getItem(x1),
      KS: x0 => x0.port,
      KT: x0 => x0.clientX,
      L: o => o === undefined,
      LB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      LC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      LD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      LE: (o, i) => o[i],
      LF: x0 => x0.index,
      LG: x0 => x0.style,
      LH: x0 => x0.close(),
      LI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LL: (x0,x1) => ({video: x0,audio: x1}),
      LM: x0 => x0.value,
      LN: x0 => x0.videoWidth,
      LO: x0 => x0.result,
      LP: x0 => x0.selectionEnd,
      LQ: (x0,x1) => { x0.controls = x1 },
      LR: x0 => x0.localStorage,
      LS: x0 => new Blob(x0),
      LT: (x0,x1) => { x0.ondragover = x1 },
      M: o => String(o),
      MB: (x0,x1,x2) => new DataView(x0,x1,x2),
      MC: x0 => x0.style,
      MD: (x0,x1) => x0.closest(x1),
      ME: o => o.length,
      MF: s => s.toUpperCase(),
      MG: () => globalThis.document,
      MH: x0 => new Uint8Array(x0),
      MI: (x0,x1) => { x0.onmessage = x1 },
      MJ: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      MK: x0 => x0.muted,
      ML: (x0,x1) => x0.getUserMedia(x1),
      MM: x0 => x0.done,
      MN: (x0,x1) => { x0.currentTime = x1 },
      MO: x0 => x0.click(),
      MP: x0 => x0.value,
      MQ: x0 => x0.hasChildNodes(),
      MR: (x0,x1) => x0.key(x1),
      MS: (x0,x1) => x0.addModule(x1),
      MT: (x0,x1) => { x0.ondragenter = x1 },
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
      NG: (x0,x1) => globalThis.destinovaSecrets.save(x0,x1),
      NH: (x0,x1,x2) => x0.set(x1,x2),
      NI: o => o.byteLength,
      NJ: (o, a) => o === a,
      NK: x0 => x0.enabled,
      NL: x0 => x0.mediaDevices,
      NM: x0 => x0.cancel(),
      NN: x0 => x0.duration,
      NO: (x0,x1) => { x0.download = x1 },
      NP: x0 => x0.selectionDirection,
      NQ: (x0,x1) => { x0.objectFit = x1 },
      NR: x0 => x0.length,
      NS: x0 => ({parameterData: x0}),
      NT: (x0,x1) => { x0.ondrop = x1 },
      O: (x0,x1) => x0.didCreateEngineInitializer(x1),
      OB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      OC: o => o,
      OD: (handle) => clearTimeout(handle),
      OE: x0 => x0.language,
      OF: (a, s) => a.join(s),
      OG: x0 => x0.pop(),
      OH: x0 => x0.buffer,
      OI: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      OJ: x0 => x0.getSenders(),
      OK: x0 => x0.label,
      OL: (a, i) => a.splice(i, 1),
      OM: x0 => x0.body,
      ON: (x0,x1) => { x0.src = x1 },
      OO: (x0,x1) => { x0.href = x1 },
      OP: x0 => x0.selectionStart,
      OQ: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      OR: (x0,x1,x2) => x0.setItem(x1,x2),
      OS: (x0,x1,x2) => new AudioWorkletNode(x0,x1,x2),
      OT: x0 => x0.webkitGetAsEntry(),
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
      PG: x0 => x0.close(),
      PH: x0 => x0.wasmMemory,
      PI: (x0,x1,x2) => globalThis.crypto.subtle.decrypt(x0,x1,x2),
      PJ: x0 => x0.transport,
      PK: x0 => x0.kind,
      PL: (x0,x1) => x0.applyConstraints(x1),
      PM: x0 => x0.debugSkipFontRetryDelay,
      PN: (x0,x1) => { x0.preload = x1 },
      PO: x0 => new ClipboardItem(x0),
      PP: x0 => x0.selectionEnd,
      PQ: (x0,x1) => x0.requestVideoFrameCallback(x1),
      PR: (x0,x1) => x0.removeItem(x1),
      PS: x0 => x0.audioWorklet,
      PT: x0 => x0.createReader(),
      Q: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      QB: o => o.byteOffset,
      QC: (x0,x1) => x0.warn(x1),
      QD: x0 => x0.platform,
      QE: () => globalThis.window.FinalizationRegistry,
      QF: () => globalThis.console,
      QG: x0 => x0.tag,
      QH: () => globalThis.window._flutter_skwasmInstance,
      QI: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      QJ: x0 => x0.iceTransport,
      QK: x0 => x0.track,
      QL: x0 => x0.getConstraints(),
      QM: x0 => x0.status,
      QN: (x0,x1) => { x0.playsInline = x1 },
      QO: (x0,x1) => x0.write(x1),
      QP: (x0,x1) => { x0.name = x1 },
      QQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      QR: x0 => ({name: x0}),
      QS: x0 => x0.suspend(),
      QT: () => new Blob(),
      R: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      RB: o => o.buffer,
      RC: x0 => x0.console,
      RD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      RE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RF: s => s.trimRight(),
      RG: x0 => x0.getNotifications(),
      RH: (x0,x1,x2,x3,x4,x5) => x0.createImageBitmap(x1,x2,x3,x4,x5),
      RI: () => globalThis.window.isSecureContext,
      RJ: x0 => x0.transport,
      RK: (x0,x1) => { x0.onicegatheringstatechange = x1 },
      RL: (x0,x1) => x0.replaceTrack(x1),
      RM: x0 => x0.arrayBuffer(),
      RN: (x0,x1) => { x0.muted = x1 },
      RO: x0 => x0.clipboard,
      RP: (x0,x1) => { x0.placeholder = x1 },
      RQ: (x0,x1) => x0.requestAnimationFrame(x1),
      RR: (x0,x1) => x0.query(x1),
      RS: (x0,x1) => x0.getFloatTimeDomainData(x1),
      RT: (x0,x1,x2,x3) => x0.slice(x1,x2,x3),
      S: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SB: Function.prototype.call.bind(DataView.prototype.getUint8),
      SC: () => globalThis.window,
      SD: Date.now,
      SE: x0 => new window.FinalizationRegistry(x0),
      SF: x0 => x0.blur(),
      SG: (o, p, v) => o[p] = v,
      SH: (x0,x1,x2) => x0.createImageBitmap(x1,x2),
      SI: () => globalThis.crypto.subtle,
      SJ: x0 => x0.sctp,
      SK: x0 => x0.iceGatheringState,
      SL: x0 => x0.getStats(),
      SM: (x0,x1) => x0.fetch(x1),
      SN: (x0,x1) => x0.fetch(x1),
      SO: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      SP: (x0,x1) => { x0.autocomplete = x1 },
      SQ: x0 => x0.currentTime,
      SR: x0 => ({audio: x0}),
      SS: x0 => x0.fftSize,
      ST: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      T: x0 => new Promise(x0),
      TB: (b, o) => new DataView(b, o),
      TC: (o, c) => o instanceof c,
      TD: (x0,x1) => x0.contains(x1),
      TE: (x0,x1) => x0.unregister(x1),
      TF: x0 => x0.button,
      TG: (map, o, v) => map.set(o, v),
      TH: (x0,x1) => x0.createImageBitmap(x1),
      TI: (x0,x1,x2,x3) => x0.decrypt(x1,x2,x3),
      TJ: x0 => x0.signalingState,
      TK: x0 => x0.candidate,
      TL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      TM: x0 => x0.fontFallbackBaseUrl,
      TN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TO: (x0,x1) => x0.append(x1),
      TP: (x0,x1) => { x0.type = x1 },
      TQ: x0 => x0.readyState,
      TR: (o,s,v) => o[s] = v,
      TS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TT: (x0,x1) => x0.file(x1),
      U: (x0,x1,x2) => x0.call(x1,x2),
      UB: (b, o, l) => new DataView(b, o, l),
      UC: (x0,x1) => x0.exec(x1),
      UD: (decoder, codeUnits) => decoder.decode(codeUnits),
      UE: x0 => x0.preventDefault(),
      UF: (x0,x1) => x0.prepend(x1),
      UG: () => new WeakMap(),
      UH: x0 => new Blob(x0),
      UI: (x0,x1,x2,x3,x4,x5) => x0.importKey(x1,x2,x3,x4,x5),
      UJ: (x0,x1) => ({type: x0,sdp: x1}),
      UK: x0 => x0.channel,
      UL: x0 => x0.play(),
      UM: (x0,x1,x2) => x0.slice(x1,x2),
      UN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UO: (x0,x1,x2) => x0.insertRule(x1,x2),
      UP: (x0,x1) => { x0.name = x1 },
      UQ: (x0,x1) => { x0.height = x1 },
      UR: () => Symbol("jsBoxedDartObjectProperty"),
      US: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UT: x0 => x0.fullPath,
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
      VG: (x0,x1) => x0.send(x1),
      VH: x0 => x0.close(),
      VI: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      VJ: (x0,x1) => x0.setLocalDescription(x1),
      VK: (x0,x1) => x0.createOffer(x1),
      VL: x0 => x0.state,
      VM: (x0,x1) => x0.decode(x1),
      VN: x0 => ({capture: x0}),
      VO: (x0,x1) => x0.add(x1),
      VP: (x0,x1) => { x0.placeholder = x1 },
      VQ: (x0,x1) => { x0.width = x1 },
      VR: x0 => x0.state,
      VS: (x0,x1,x2) => x0.getCurrentPosition(x1,x2),
      VT: x0 => x0.name,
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
      WG: (handle) => clearInterval(handle),
      WH: (x0,x1) => { x0.src = x1 },
      WI: x0 => x0.subtle,
      WJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      WK: x0 => x0.restartIce(),
      WL: () => new AudioContext(),
      WM: (x0,x1) => x0.adoptText(x1),
      WN: x0 => ({capture: x0}),
      WO: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      WP: (x0,x1) => { x0.scrollTop = x1 },
      WQ: (x0,x1,x2) => x0.insertBefore(x1,x2),
      WR: x0 => x0.permissions,
      WS: x0 => ({video: x0}),
      WT: (a, l) => a.length = l,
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
      XG: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      XH: x0 => x0.duration,
      XI: x0 => x0.crypto,
      XJ: x0 => x0.input,
      XK: (x0,x1) => x0.removeTrack(x1),
      XL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      XM: x0 => x0.first(),
      XN: (x0,x1) => x0.item(x1),
      XO: x0 => x0.preventDefault(),
      XP: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      XQ: x0 => x0.id,
      XR: x0 => x0.stop(),
      XS: x0 => x0.active,
      XT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      YG: () => Date.now(),
      YH: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      YI: x0 => x0.isSecureContext,
      YJ: (x0,x1) => x0.createAnswer(x1),
      YK: x0 => x0.sender,
      YL: x0 => ({type: x0}),
      YM: x0 => x0.next(),
      YN: x0 => x0.preventDefault(),
      YO: x0 => x0.createRange(),
      YP: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      YQ: x0 => x0.offsetHeight,
      YR: x0 => x0.createMediaStreamDestination(),
      YS: x0 => x0.geolocation,
      YT: (x0,x1) => x0.readEntries(x1),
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
      ZG: (map, o) => map.get(o),
      ZH: (x0,x1) => x0.decode(x1),
      ZI: (x0,x1,x2) => globalThis.crypto.subtle.sign(x0,x1,x2),
      ZJ: x0 => x0.type,
      ZK: x0 => x0.getParameters(),
      ZL: (x0,x1) => new Blob(x0,x1),
      ZM: x0 => x0.current(),
      ZN: x0 => x0.name,
      ZO: (x0,x1) => x0.selectNode(x1),
      ZP: x0 => x0.keyCode,
      ZQ: x0 => x0.offsetWidth,
      ZR: (x0,x1,x2) => ({mimeType: x0,audioBitsPerSecond: x1,bitsPerSecond: x2}),
      ZS: (x0,x1) => x0.querySelector(x1),
      ZT: x0 => x0.isDirectory,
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
      aI: (x0,x1) => ({name: x0,hash: x1}),
      aJ: x0 => x0.sdp,
      aK: (x0,x1) => x0.setParameters(x1),
      aL: x0 => globalThis.URL.createObjectURL(x0),
      aM: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      aN: x0 => x0.size,
      aO: x0 => x0.getSelection(),
      aP: (x0,x1) => x0.scrollIntoView(x1),
      aQ: x0 => x0.stopPropagation(),
      aR: (x0,x1) => new MediaRecorder(x0,x1),
      aS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aT: (x0,x1) => x0[x1],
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
      bI: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,info: x3}),
      bJ: (x0,x1) => x0.setConfiguration(x1),
      bK: (x0,x1) => { x0.encodings = x1 },
      bL: x0 => globalThis.URL.revokeObjectURL(x0),
      bM: x0 => x0.v8BreakIterator,
      bN: x0 => x0.length,
      bO: x0 => x0.removeAllRanges(),
      bP: x0 => x0.multiViewEnabled,
      bQ: x0 => x0.disabled,
      bR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      bS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      bT: x0 => x0.length,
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
      cI: (x0,x1,x2) => globalThis.crypto.subtle.deriveBits(x0,x1,x2),
      cJ: x0 => x0.bufferedAmountLowThreshold,
      cK: x0 => x0.getStats(),
      cL: (x0,x1) => x0.getElementById(x1),
      cM: () => globalThis.Intl,
      cN: x0 => x0.files,
      cO: (x0,x1) => x0.addRange(x1),
      cP: (x0,x1) => x0.replaceWith(x1),
      cQ: (x0,x1) => { x0.min = x1 },
      cR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      cS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      cT: x0 => x0.items,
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
      dI: (x0,x1,x2,x3) => ({crv: x0,d: x1,kty: x2,x: x3}),
      dJ: x0 => x0.bufferedAmount,
      dK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      dL: (x0,x1) => x0.setSinkId(x1),
      dM: (x0,x1) => x0.segment(x1),
      dN: x0 => x0.dataTransfer,
      dO: () => globalThis.window,
      dP: (x0,x1) => { x0.className = x1 },
      dQ: (x0,x1) => { x0.max = x1 },
      dR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      dS: (x0,x1) => { x0.onerror = x1 },
      dT: x0 => x0.onLine,
      e: () => globalThis,
      eB: Function.prototype.call.bind(DataView.prototype.getInt32),
      eC: (string, token) => string.split(token),
      eD: x0 => x0.classList,
      eE: x0 => x0.x,
      eF: (x0,x1) => { x0.content = x1 },
      eG: x0 => x0.active,
      eH: x0 => x0.name,
      eI: (x0,x1,x2) => ({crv: x0,kty: x1,x: x2}),
      eJ: (x0,x1) => { x0.bufferedAmountLowThreshold = x1 },
      eK: x0 => x0.clockRate,
      eL: () => new MediaStream(),
      eM: x0 => x0.index,
      eN: (x0,x1) => x0.getData(x1),
      eO: (x0,x1) => { x0.innerText = x1 },
      eP: (x0,x1) => { x0.tabIndex = x1 },
      eQ: (x0,x1) => { x0.disabled = x1 },
      eR: x0 => x0.resume(),
      eS: (x0,x1) => { x0.oncancel = x1 },
      eT: (x0,x1) => x0.createMediaElementSource(x1),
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
      fI: (x0,x1) => ({name: x0,public: x1}),
      fJ: (x0,x1,x2,x3) => ({ordered: x0,protocol: x1,negotiated: x2,id: x3}),
      fK: x0 => x0.payloadType,
      fL: (x0,x1) => x0.addTrack(x1),
      fM: x0 => x0.next(),
      fN: x0 => x0.clipboardData,
      fO: x0 => x0.offsetY,
      fP: (x0,x1) => { x0.action = x1 },
      fQ: (x0,x1) => { x0.scrollLeft = x1 },
      fR: (x0,x1) => x0.createMediaStreamSource(x1),
      fS: (x0,x1) => { x0.onchange = x1 },
      fT: x0 => x0.createGain(),
      g: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gB: o => o instanceof Uint16Array,
      gC: (a, i) => a[i],
      gD: x0 => x0.hasFocus(),
      gE: x0 => x0.left,
      gF: (x0,x1) => x0.removeChild(x1),
      gG: (x0,x1,x2,x3) => x0.putImageData(x1,x2,x3),
      gH: x0 => x0.frameCount,
      gI: x0 => ({name: x0}),
      gJ: (x0,x1,x2) => x0.createDataChannel(x1,x2),
      gK: x0 => x0.active,
      gL: (x0,x1) => { x0.srcObject = x1 },
      gM: x0 => x0.value,
      gN: (a, i) => a.splice(i, 1)[0],
      gO: x0 => x0.offsetX,
      gP: (x0,x1) => { x0.method = x1 },
      gQ: (x0,x1) => { x0.spellcheck = x1 },
      gR: (x0,x1) => x0.start(x1),
      gS: x0 => x0.lastModified,
      gT: x0 => x0.createStereoPanner(),
      h: (x0,x1) => ({addView: x0,removeView: x1}),
      hB: Function.prototype.call.bind(DataView.prototype.getUint16),
      hC: a => a.length,
      hD: x0 => x0.shiftKey,
      hE: x0 => x0.scrollTop,
      hF: x0 => x0.firstChild,
      hG: x0 => x0.arrayBuffer(),
      hH: x0 => x0.selectedTrack,
      hI: x0 => x0.stop(),
      hJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      hK: x0 => x0.headerExtensions,
      hL: (x0,x1) => { x0.autoplay = x1 },
      hM: x0 => x0.done,
      hN: () => globalThis.Notification.requestPermission(),
      hO: x0 => x0.button,
      hP: (x0,x1) => { x0.noValidate = x1 },
      hQ: (x0,x1) => { x0.disabled = x1 },
      hR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      hS: x0 => x0.files,
      hT: (x0,x1) => { x0.value = x1 },
      i: (l, r) => l === r,
      iB: o => o instanceof Int16Array,
      iC: (x0,x1) => x0.test(x1),
      iD: x0 => x0.body,
      iE: x0 => x0.offsetTop,
      iF: x0 => x0.viewConstraints,
      iG: (x0,x1) => x0.transferFromImageBitmap(x1),
      iH: x0 => x0.completed,
      iI: (x0,x1) => x0.send(x1),
      iJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      iK: x0 => x0.reducedSize,
      iL: (x0,x1) => { x0.id = x1 },
      iM: x0 => x0.iterator,
      iN: () => new XMLHttpRequest(),
      iO: x0 => x0.classList,
      iP: x0 => x0.click(),
      iQ: (x0,x1) => x0.cancelVideoFrameCallback(x1),
      iR: (x0,x1) => { x0.onended = x1 },
      iS: x0 => x0.target,
      iT: x0 => x0.gain,
      j: x0 => x0.random(),
      jB: Function.prototype.call.bind(DataView.prototype.getInt16),
      jC: x0 => x0.userAgent,
      jD: x0 => x0.visibilityState,
      jE: x0 => x0.scrollLeft,
      jF: x0 => x0.hostElement,
      jG: x0 => x0.rasterEndMilliseconds,
      jH: x0 => x0.ready,
      jI: x0 => x0.getStats(),
      jJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      jK: x0 => x0.cname,
      jL: x0 => x0.mid,
      jM: () => globalThis.Symbol,
      jN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      jO: x0 => x0.sheet,
      jP: (x0,x1) => x0.getElementsByClassName(x1),
      jQ: (x0,x1) => x0.cancelAnimationFrame(x1),
      jR: x0 => x0.disconnect(),
      jS: (x0,x1) => x0.replaceChildren(x1),
      jT: (x0,x1) => { x0.crossOrigin = x1 },
      k: o => o,
      kB: o => o instanceof Uint8ClampedArray,
      kC: x0 => x0.navigator,
      kD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      kE: x0 => x0.offsetLeft,
      kF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kG: x0 => x0.rasterStartMilliseconds,
      kH: x0 => x0.tracks,
      kI: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      kJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kK: x0 => x0.rtcp,
      kL: x0 => x0.receiver,
      kM: (x0,x1) => new Intl.Segmenter(x0,x1),
      kN: x0 => x0.send(),
      kO: x0 => x0.head,
      kP: (x0,x1) => x0.dispatchEvent(x1),
      kQ: x0 => x0.canvasKitMaximumSurfaces,
      kR: (x0,x1) => x0.removeTrack(x1),
      kS: (x0,x1) => { x0.accept = x1 },
      kT: x0 => x0.extraAssets,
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
      lI: x0 => x0.connectionState,
      lJ: (x0,x1) => { x0.onbufferedamountlow = x1 },
      lK: (x0,x1) => x0.setCodecPreferences(x1),
      lL: x0 => x0.getTransceivers(),
      lM: x0 => x0.Segmenter,
      lN: x0 => x0.type,
      lO: x0 => globalThis.destinovaSecrets.read(x0),
      lP: (x0,x1) => x0.createEvent(x1),
      lQ: x0 => x0.nextSibling,
      lR: x0 => x0.close(),
      lS: (x0,x1) => { x0.multiple = x1 },
      lT: x0 => x0.fontManifest,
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
      mI: x0 => x0.iceConnectionState,
      mJ: (x0,x1) => { x0.onmessage = x1 },
      mK: x0 => globalThis.RTCRtpReceiver.getCapabilities(x0),
      mL: x0 => x0.id,
      mM: () => new TextDecoder(),
      mN: x0 => x0.response,
      mO: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      mP: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      mQ: (x0,x1) => x0.debug(x1),
      mR: (x0,x1) => x0.warn(x1),
      mS: (x0,x1) => { x0.type = x1 },
      mT: x0 => x0.assetManifest,
      n: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      nB: Function.prototype.call.bind(DataView.prototype.setUint32),
      nC: x0 => x0.vendor,
      nD: x0 => x0.region,
      nE: x0 => x0.offsetX,
      nF: () => Date.now(),
      nG: (x0,x1) => { x0.height = x1 },
      nH: () => globalThis.window.ImageDecoder,
      nI: x0 => x0.userAgent,
      nJ: x0 => x0.arrayBuffer(),
      nK: x0 => x0.headerExtensions,
      nL: x0 => x0.localDescription,
      nM: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      nN: (x0,x1) => { x0.responseType = x1 },
      nO: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      nP: x0 => x0.readText(),
      nQ: x0 => x0.hostElement,
      nR: () => globalThis.console,
      nS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      nT: x0 => x0.buildConfig,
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
      oI: x0 => new WebSocket(x0),
      oJ: (x0,x1) => { x0.onopen = x1 },
      oK: x0 => x0.codecs,
      oL: x0 => x0.label,
      oM: a => a.pop(),
      oN: x0 => x0.decode(),
      oO: x0 => x0.history,
      oP: x0 => x0.clipboard,
      oQ: x0 => x0.location,
      oR: (x0,x1) => x0.connect(x1),
      oS: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      oT: x0 => x0.length,
      p: () => globalThis.document,
      pB: Function.prototype.call.bind(DataView.prototype.setUint16),
      pC: (x0,x1) => { x0.id = x1 },
      pD: x0 => x0.language,
      pE: (o, p, r) => o.replaceAll(p, () => r),
      pF: (x0,x1) => x0.requestAnimationFrame(x1),
      pG: x0 => x0.convertToBlob(),
      pH: (a, s, e) => a.slice(s, e),
      pI: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      pJ: (x0,x1) => { x0.onclose = x1 },
      pK: x0 => x0.appVersion,
      pL: x0 => x0.kind,
      pM: x0 => globalThis.window.crypto.getRandomValues(x0),
      pN: (x0,x1) => { x0.src = x1 },
      pO: x0 => x0.search,
      pP: (x0,x1) => x0.writeText(x1),
      pQ: (x0,x1) => x0.getModifierState(x1),
      pR: x0 => x0.createAnalyser(),
      pS: x0 => x0.height,
      pT: x0 => x0.getReader(),
      q: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qB: Function.prototype.call.bind(DataView.prototype.setUint8),
      qC: (x0,x1) => { x0.nonce = x1 },
      qD: x0 => x0.languages,
      qE: x0 => x0.deltaMode,
      qF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qG: (x0,x1,x2) => new ImageData(x0,x1,x2),
      qH: () => new AbortController(),
      qI: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      qJ: (x0,x1) => { x0.maxPacketLifeTime = x1 },
      qK: x0 => x0.vendor,
      qL: x0 => x0.groupId,
      qM: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      qN: (x0,x1) => x0.createElement(x1),
      qO: x0 => x0.location,
      qP: x0 => x0.unlock(),
      qQ: x0 => x0.metaKey,
      qR: (x0,x1) => { x0.smoothingTimeConstant = x1 },
      qS: x0 => x0.width,
      qT: x0 => x0.value,
      r: (x0,x1) => x0.focus(x1),
      rB: Function.prototype.call.bind(DataView.prototype.setInt8),
      rC: x0 => x0.nonce,
      rD: (x0,x1) => x0.observe(x1),
      rE: x0 => x0.deltaY,
      rF: x0 => x0.now(),
      rG: (x0,x1) => x0.getContext(x1),
      rH: x0 => x0.abort(),
      rI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      rJ: (x0,x1) => { x0.maxRetransmits = x1 },
      rK: x0 => x0.getSettings(),
      rL: x0 => x0.deviceId,
      rM: x0 => x0.x,
      rN: () => globalThis.document,
      rO: x0 => x0.pathname,
      rP: (x0,x1) => x0.lock(x1),
      rQ: x0 => x0.altKey,
      rR: (x0,x1) => { x0.fftSize = x1 },
      rS: (x0,x1) => { x0.src = x1 },
      rT: x0 => x0.done,
      s: () => ({}),
      sB: Function.prototype.call.bind(DataView.prototype.getInt8),
      sC: () => globalThis.window.flutterConfiguration,
      sD: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sE: x0 => x0.deltaX,
      sF: x0 => x0.performance,
      sG: (x0,x1) => new OffscreenCanvas(x0,x1),
      sH: () => new Headers(),
      sI: x0 => x0.close(),
      sJ: (x0,x1) => { x0.binaryType = x1 },
      sK: x0 => x0.groupId,
      sL: x0 => x0.enumerateDevices(),
      sM: x0 => x0.d,
      sN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      sO: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      sP: x0 => x0.orientation,
      sQ: x0 => x0.ctrlKey,
      sR: (x0,x1) => { x0.onerror = x1 },
      sS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      sT: x0 => x0.read(),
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
      tH: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      tI: x0 => x0.readyState,
      tJ: x0 => x0.label,
      tK: x0 => x0.deviceId,
      tL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tM: (x0,x1) => globalThis.crypto.subtle.exportKey(x0,x1),
      tN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tO: x0 => x0.state,
      tP: (x0,x1) => x0.querySelector(x1),
      tQ: x0 => x0.isComposing,
      tR: x0 => x0.message,
      tS: x0 => x0.maxTouchPoints,
      tT: x0 => x0.body,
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
      uH: (x0,x1,x2) => x0.fetch(x1,x2),
      uI: (x0,x1) => { x0.binaryType = x1 },
      uJ: x0 => x0.close(),
      uK: x0 => x0.resizeMode,
      uL: (x0,x1) => { x0.ondevicechange = x1 },
      uM: x0 => x0.privateKey,
      uN: (x0,x1,x2) => x0.addEventListener(x1,x2),
      uO: x0 => x0.hash,
      uP: (x0,x1) => { x0.title = x1 },
      uQ: x0 => x0.code,
      uR: (x0,x1) => { x0.onstop = x1 },
      uS: x0 => x0.hardwareConcurrency,
      uT: x0 => x0.assetBase,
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
      vH: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      vI: (x0,x1,x2) => x0.addTransceiver(x1,x2),
      vJ: x0 => x0.track,
      vK: x0 => x0.facingMode,
      vL: x0 => x0.payload,
      vM: (x0,x1,x2) => globalThis.crypto.subtle.generateKey(x0,x1,x2),
      vN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      vO: x0 => x0.state,
      vP: (x0,x1) => x0.vibrate(x1),
      vQ: x0 => x0.repeat,
      vR: x0 => x0.mimeType,
      vS: x0 => x0.vendorSub,
      vT: x0 => x0.loader,
      w: x0 => new Int8Array(x0),
      wB: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      wC: x0 => x0.visualViewport,
      wD: (x0,x1) => x0.getComputedStyle(x1),
      wE: x0 => x0.right,
      wF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      wG: (x0,x1) => { x0.width = x1 },
      wH: (x0,x1) => x0.forEach(x1),
      wI: (x0,x1,x2) => ({candidate: x0,sdpMid: x1,sdpMLineIndex: x2}),
      wJ: x0 => new RTCPeerConnection(x0),
      wK: x0 => x0.frameRate,
      wL: x0 => x0.reply,
      wM: (x0,x1,x2,x3) => x0.encrypt(x1,x2,x3),
      wN: x0 => x0.send(),
      wO: (x0,x1) => x0.go(x1),
      wP: x0 => x0.content,
      wQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      wR: (x0,x1) => { x0.ondataavailable = x1 },
      wS: x0 => x0.productSub,
      wT: () => globalThis._flutter,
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
      xF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      xG: (x0,x1) => x0.toDataURL(x1),
      xH: x0 => x0.arrayBuffer(),
      xI: (x0,x1) => x0.addIceCandidate(x1),
      xJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      xK: x0 => x0.aspectRatio,
      xL: x0 => x0.id,
      xM: (x0,x1) => x0.set(x1),
      xN: x0 => x0.status,
      xO: (x0,x1) => x0.querySelectorAll(x1),
      xP: (x0,x1) => { x0.visibility = x1 },
      xQ: (x0,x1) => { x0.loop = x1 },
      xR: x0 => x0.data,
      xS: x0 => x0.product,
      y: x0 => new Uint8Array(x0),
      yB: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      yC: x0 => x0.height,
      yD: x0 => x0.computedStyleMap(),
      yE: x0 => x0.clientX,
      yF: (o, start, length) => new BigInt64Array(o.buffer, o.byteOffset + start, length),
      yG: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      yH: x0 => x0.statusText,
      yI: x0 => x0.type,
      yJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      yK: x0 => x0.height,
      yL: x0 => x0.action,
      yM: (x0,x1,x2) => x0.set(x1,x2),
      yN: x0 => x0.response,
      yO: x0 => x0.maxHeight,
      yP: x0 => x0.visibility,
      yQ: (x0,x1) => x0.start(x1),
      yR: x0 => x0.stream,
      yS: x0 => x0.platform,
      z: x0 => new Uint8ClampedArray(x0),
      zB: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      zC: x0 => x0.width,
      zD: (x0,x1) => x0.get(x1),
      zE: x0 => x0.changedTouches,
      zF: x0 => new WeakRef(x0),
      zG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9) => x0.drawImage(x1,x2,x3,x4,x5,x6,x7,x8,x9),
      zH: x0 => x0.status,
      zI: x0 => x0.sdp,
      zJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      zK: x0 => x0.width,
      zL: x0 => x0.data,
      zM: (x0,x1,x2,x3,x4,x5) => x0.drawImage(x1,x2,x3,x4,x5),
      zN: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      zO: x0 => x0.maxWidth,
      zP: (x0,x1) => { x0.top = x1 },
      zQ: (x0,x1) => x0.end(x1),
      zR: (x0,x1) => { x0.channelCount = x1 },
      zS: x0 => x0.languages,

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

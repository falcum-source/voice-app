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
      AG: (o, m, a) => o[m].apply(o, a),
      AH: (x0,x1) => x0.getContext(x1),
      AI: x0 => x0.headers,
      AJ: x0 => x0.sdp,
      AK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AL: x0 => x0.getAudioTracks(),
      AM: x0 => x0.id,
      AN: (x0,x1) => x0.set(x1),
      AO: x0 => x0.send(),
      AP: (x0,x1) => x0.go(x1),
      AQ: x0 => x0.content,
      AR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      AS: (x0,x1) => { x0.ondataavailable = x1 },
      AT: x0 => x0.productSub,
      AU: () => globalThis._flutter,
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
      BG: () => {
        // On browsers return `globalThis.location.href`
        if (globalThis.location != null) {
          return globalThis.location.href;
        }
        return null;
      },
      BH: x0 => x0.document,
      BI: x0 => x0.signal,
      BJ: x0 => x0.remoteDescription,
      BK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BL: (x0,x1) => x0.getDisplayMedia(x1),
      BM: x0 => x0.action,
      BN: (x0,x1,x2) => x0.set(x1,x2),
      BO: x0 => x0.status,
      BP: (x0,x1) => x0.querySelectorAll(x1),
      BQ: (x0,x1) => { x0.visibility = x1 },
      BR: (x0,x1) => { x0.loop = x1 },
      BS: x0 => x0.data,
      BT: x0 => x0.product,
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: x0 => new Uint16Array(x0),
      CC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      CD: x0 => x0.tabIndex,
      CE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CF: x0 => x0.touches,
      CG: (x0,x1) => x0.createElement(x1),
      CH: x0 => x0.displayHeight,
      CI: () => globalThis.window,
      CJ: (x0,x1) => ({type: x0,sdp: x1}),
      CK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CL: (x0,x1) => x0.replaceTrack(x1),
      CM: x0 => x0.data,
      CN: (x0,x1,x2,x3,x4,x5) => x0.drawImage(x1,x2,x3,x4,x5),
      CO: x0 => x0.response,
      CP: x0 => x0.maxHeight,
      CQ: x0 => x0.visibility,
      CR: (x0,x1) => x0.start(x1),
      CS: x0 => x0.stream,
      CT: x0 => x0.platform,
      D: Function.prototype.call.bind(BigInt.prototype.toString),
      DB: x0 => new Int32Array(x0),
      DC: (x0,x1) => x0.querySelector(x1),
      DD: (x0,x1) => x0.contains(x1),
      DE: x0 => x0.matches,
      DF: x0 => x0.pressure,
      DG: (x0,x1) => x0.append(x1),
      DH: x0 => x0.format,
      DI: (x0,x1,x2) => x0.append(x1,x2),
      DJ: (x0,x1) => x0.setRemoteDescription(x1),
      DK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      DL: (x0,x1) => x0.getElementById(x1),
      DM: x0 => x0.serviceWorker,
      DN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      DO: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      DP: x0 => x0.maxWidth,
      DQ: (x0,x1) => { x0.top = x1 },
      DR: (x0,x1) => x0.end(x1),
      DS: (x0,x1) => { x0.channelCount = x1 },
      DT: x0 => x0.languages,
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
      EG: x0 => x0.remove(),
      EH: x0 => x0.height,
      EI: (x0,x1) => x0.getRandomValues(x1),
      EJ: (x0,x1,x2) => x0.addEventListener(x1,x2),
      EK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      EL: (x0,x1) => x0.setSinkId(x1),
      EM: x0 => x0.navigator,
      EN: (x0,x1,x2,x3) => x0.toBlob(x1,x2,x3),
      EO: (x0,x1) => { x0.responseType = x1 },
      EP: x0 => x0.minHeight,
      EQ: (x0,x1) => { x0.left = x1 },
      ER: x0 => x0.length,
      ES: x0 => globalThis.MediaRecorder.isTypeSupported(x0),
      ET: x0 => x0.language,
      F: () => new Error().stack,
      FB: x0 => new Uint32Array(x0),
      FC: x0 => x0.length,
      FD: x0 => x0.parentNode,
      FE: x0 => x0.matches,
      FF: x0 => x0.tiltX,
      FG: (x0,x1) => { x0.src = x1 },
      FH: (x0,x1,x2,x3,x4) => x0.getImageData(x1,x2,x3,x4),
      FI: () => globalThis.crypto,
      FJ: x0 => x0.getSelectedCandidatePair(),
      FK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      FL: () => new MediaStream(),
      FM: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      FN: (x0,x1) => x0.removeAttribute(x1),
      FO: () => new XMLHttpRequest(),
      FP: x0 => x0.minWidth,
      FQ: (x0,x1) => { x0.position = x1 },
      FR: x0 => x0.buffered,
      FS: x0 => x0.sampleRate,
      FT: x0 => x0.deviceMemory,
      G: s => JSON.stringify(s),
      GB: x0 => new Float32Array(x0),
      GC: (x0,x1) => x0.querySelectorAll(x1),
      GD: x0 => x0.tagName,
      GE: o => typeof o === 'function' && o[jsWrappedDartFunctionSymbol] === true,
      GF: x0 => x0.pointerType,
      GG: x0 => x0.body,
      GH: x0 => x0.data,
      GI: l => new DataView(new ArrayBuffer(l)),
      GJ: x0 => x0.usernameFragment,
      GK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      GL: (x0,x1) => x0.addTrack(x1),
      GM: (x0,x1) => globalThis.fetch(x0,x1),
      GN: x0 => x0.load(),
      GO: x0 => x0.naturalHeight,
      GP: (x0,x1) => x0.removeProperty(x1),
      GQ: (x0,x1) => { x0.opacity = x1 },
      GR: (x0,x1) => { x0.width = x1 },
      GS: x0 => ({sampleRate: x0}),
      GT: x0 => x0.appName,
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
      HG: (x0,x1) => { x0.display = x1 },
      HH: x0 => x0.naturalHeight,
      HI: (x0,x1,x2,x3) => x0.call(x1,x2,x3),
      HJ: x0 => x0.sdpMLineIndex,
      HK: x0 => x0.id,
      HL: x0 => x0.play(),
      HM: (x0,x1) => x0.get(x1),
      HN: x0 => x0.type,
      HO: x0 => x0.naturalWidth,
      HP: (x0,x1) => x0.add(x1),
      HQ: (x0,x1) => { x0.pointerEvents = x1 },
      HR: (x0,x1) => { x0.height = x1 },
      HS: x0 => new AudioContext(x0),
      HT: x0 => x0.appCodeName,
      I: Function.prototype.call.bind(String.prototype.indexOf),
      IB: x0 => new Float64Array(x0),
      IC: x0 => x0.remove(),
      ID: x0 => x0.clientY,
      IE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IF: x0 => x0.getCoalescedEvents(),
      IG: x0 => x0.style,
      IH: x0 => x0.naturalWidth,
      II: () => globalThis.destinovaAppV1,
      IJ: x0 => x0.sdpMid,
      IK: x0 => x0.streams,
      IL: (x0,x1) => { x0.srcObject = x1 },
      IM: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      IN: x0 => x0.height,
      IO: (x0,x1) => { x0.pointerEvents = x1 },
      IP: x0 => x0.data,
      IQ: (x0,x1) => { x0.transform = x1 },
      IR: (x0,x1) => { x0.border = x1 },
      IS: x0 => x0.state,
      IT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      JG: () => globalThis.document,
      JH: x0 => x0.displayWidth,
      JI: x0 => x0.getRegistration(),
      JJ: x0 => x0.candidate,
      JK: x0 => x0.transceiver,
      JL: (x0,x1) => { x0.autoplay = x1 },
      JM: (x0,x1) => x0.forEach(x1),
      JN: x0 => x0.width,
      JO: (x0,x1) => { x0.height = x1 },
      JP: (x0,x1) => x0.removeAttribute(x1),
      JQ: (x0,x1) => x0.appendChild(x1),
      JR: (x0,x1) => { x0.volume = x1 },
      JS: x0 => x0.pause(),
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
      KG: (x0,x1) => globalThis.destinovaSecrets.save(x0,x1),
      KH: x0 => x0.width,
      KI: (x0,x1) => x0.register(x1),
      KJ: x0 => x0.remote,
      KK: x0 => x0.receiver,
      KL: (x0,x1) => { x0.id = x1 },
      KM: x0 => x0.name,
      KN: (x0,x1) => x0.getContext(x1),
      KO: (x0,x1) => { x0.width = x1 },
      KP: (x0,x1) => { x0.value = x1 },
      KQ: x0 => x0.document,
      KR: (x0,x1) => { x0.playbackRate = x1 },
      KS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      KT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      L: o => o === undefined,
      LB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      LC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      LD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      LE: (o, i) => o[i],
      LF: x0 => x0.index,
      LG: () => Date.now(),
      LH: x0 => x0.close(),
      LI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LJ: x0 => x0.local,
      LK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LL: x0 => x0.getStats(),
      LM: x0 => x0.url,
      LN: (x0,x1) => { x0.height = x1 },
      LO: x0 => x0.style,
      LP: (x0,x1) => { x0.value = x1 },
      LQ: (x0,x1,x2) => x0.setAttribute(x1,x2),
      LR: x0 => x0.pause(),
      LS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      M: o => String(o),
      MB: (x0,x1,x2) => new DataView(x0,x1,x2),
      MC: x0 => x0.style,
      MD: (x0,x1) => x0.closest(x1),
      ME: o => o.length,
      MF: s => s.toUpperCase(),
      MG: () => typeof dartUseDateNowForTicks !== "undefined",
      MH: x0 => new Uint8Array(x0),
      MI: (x0,x1) => { x0.onmessage = x1 },
      MJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      MK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      ML: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      MM: x0 => x0.getReader(),
      MN: (x0,x1) => { x0.width = x1 },
      MO: x0 => x0.src,
      MP: x0 => x0.value,
      MQ: x0 => x0.message,
      MR: x0 => x0.message,
      MS: x0 => x0.destination,
      MT: (x0,x1) => { x0.ondragleave = x1 },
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
      NG: () => 1000 * performance.now(),
      NH: (x0,x1,x2) => x0.set(x1,x2),
      NI: o => o.byteLength,
      NJ: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      NK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NL: x0 => x0.getParameters(),
      NM: x0 => x0.read(),
      NN: x0 => x0.videoHeight,
      NO: () => new FileReader(),
      NP: x0 => x0.selectionDirection,
      NQ: x0 => x0.code,
      NR: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      NS: (x0,x1) => { x0.onmessage = x1 },
      NT: x0 => x0.clientY,
      O: (x0,x1) => x0.didCreateEngineInitializer(x1),
      OB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      OC: o => o,
      OD: (handle) => clearTimeout(handle),
      OE: x0 => x0.language,
      OF: (a, s) => a.join(s),
      OG: x0 => x0.pop(),
      OH: x0 => x0.buffer,
      OI: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      OJ: (o, a) => o === a,
      OK: x0 => x0.muted,
      OL: (x0,x1) => x0.setParameters(x1),
      OM: x0 => x0.value,
      ON: x0 => x0.videoWidth,
      OO: (x0,x1) => x0.readAsArrayBuffer(x1),
      OP: x0 => x0.selectionStart,
      OQ: x0 => x0.error,
      OR: (x0,x1) => x0.getItem(x1),
      OS: x0 => x0.port,
      OT: x0 => x0.clientX,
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
      PJ: x0 => x0.getSenders(),
      PK: x0 => x0.enabled,
      PL: (x0,x1) => { x0.encodings = x1 },
      PM: x0 => x0.done,
      PN: (x0,x1) => { x0.currentTime = x1 },
      PO: x0 => x0.result,
      PP: x0 => x0.selectionEnd,
      PQ: (x0,x1) => { x0.controls = x1 },
      PR: x0 => x0.localStorage,
      PS: x0 => new Blob(x0),
      PT: (x0,x1) => { x0.ondragover = x1 },
      Q: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      QB: o => o.byteOffset,
      QC: (x0,x1) => x0.warn(x1),
      QD: x0 => x0.platform,
      QE: () => globalThis.window.FinalizationRegistry,
      QF: () => globalThis.console,
      QG: x0 => x0.tag,
      QH: () => globalThis.window._flutter_skwasmInstance,
      QI: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      QJ: x0 => x0.transport,
      QK: x0 => x0.label,
      QL: x0 => x0.clockRate,
      QM: x0 => x0.cancel(),
      QN: x0 => x0.duration,
      QO: x0 => x0.click(),
      QP: x0 => x0.value,
      QQ: x0 => x0.hasChildNodes(),
      QR: (x0,x1) => x0.key(x1),
      QS: (x0,x1) => x0.addModule(x1),
      QT: (x0,x1) => { x0.ondragenter = x1 },
      R: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      RB: o => o.buffer,
      RC: x0 => x0.console,
      RD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      RE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RF: s => s.trimRight(),
      RG: x0 => x0.getNotifications(),
      RH: (x0,x1,x2,x3,x4,x5) => x0.createImageBitmap(x1,x2,x3,x4,x5),
      RI: () => globalThis.window.isSecureContext,
      RJ: x0 => x0.iceTransport,
      RK: x0 => x0.kind,
      RL: x0 => x0.payloadType,
      RM: x0 => x0.body,
      RN: (x0,x1) => { x0.src = x1 },
      RO: (x0,x1) => { x0.download = x1 },
      RP: x0 => x0.selectionDirection,
      RQ: (x0,x1) => { x0.objectFit = x1 },
      RR: x0 => x0.length,
      RS: x0 => ({parameterData: x0}),
      RT: (x0,x1) => { x0.ondrop = x1 },
      S: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SB: Function.prototype.call.bind(DataView.prototype.getUint8),
      SC: () => globalThis.window,
      SD: Date.now,
      SE: x0 => new window.FinalizationRegistry(x0),
      SF: x0 => x0.blur(),
      SG: (o, p, v) => o[p] = v,
      SH: (x0,x1,x2) => x0.createImageBitmap(x1,x2),
      SI: () => globalThis.crypto.subtle,
      SJ: x0 => x0.transport,
      SK: x0 => x0.track,
      SL: x0 => x0.active,
      SM: x0 => x0.debugSkipFontRetryDelay,
      SN: (x0,x1) => { x0.preload = x1 },
      SO: (x0,x1) => { x0.href = x1 },
      SP: x0 => x0.selectionStart,
      SQ: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SR: (x0,x1,x2) => x0.setItem(x1,x2),
      SS: (x0,x1,x2) => new AudioWorkletNode(x0,x1,x2),
      ST: x0 => x0.webkitGetAsEntry(),
      T: x0 => new Promise(x0),
      TB: (b, o) => new DataView(b, o),
      TC: (o, c) => o instanceof c,
      TD: (x0,x1) => x0.contains(x1),
      TE: (x0,x1) => x0.unregister(x1),
      TF: x0 => x0.button,
      TG: (map, o, v) => map.set(o, v),
      TH: (x0,x1) => x0.createImageBitmap(x1),
      TI: (x0,x1,x2,x3) => x0.decrypt(x1,x2,x3),
      TJ: x0 => x0.sctp,
      TK: (x0,x1) => { x0.onicegatheringstatechange = x1 },
      TL: x0 => x0.headerExtensions,
      TM: x0 => x0.status,
      TN: (x0,x1) => { x0.playsInline = x1 },
      TO: x0 => new ClipboardItem(x0),
      TP: x0 => x0.selectionEnd,
      TQ: (x0,x1) => x0.requestVideoFrameCallback(x1),
      TR: (x0,x1) => x0.removeItem(x1),
      TS: x0 => x0.audioWorklet,
      TT: x0 => x0.createReader(),
      U: (x0,x1,x2) => x0.call(x1,x2),
      UB: (b, o, l) => new DataView(b, o, l),
      UC: (x0,x1) => x0.exec(x1),
      UD: (decoder, codeUnits) => decoder.decode(codeUnits),
      UE: x0 => x0.preventDefault(),
      UF: (x0,x1) => x0.prepend(x1),
      UG: () => new WeakMap(),
      UH: x0 => new Blob(x0),
      UI: (x0,x1,x2,x3,x4,x5) => x0.importKey(x1,x2,x3,x4,x5),
      UJ: x0 => x0.signalingState,
      UK: x0 => x0.iceGatheringState,
      UL: x0 => x0.reducedSize,
      UM: x0 => x0.arrayBuffer(),
      UN: (x0,x1) => { x0.muted = x1 },
      UO: (x0,x1) => x0.write(x1),
      UP: (x0,x1) => { x0.name = x1 },
      UQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UR: x0 => ({name: x0}),
      US: x0 => x0.suspend(),
      UT: () => new Blob(),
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
      VJ: (x0,x1) => ({type: x0,sdp: x1}),
      VK: x0 => x0.candidate,
      VL: x0 => x0.cname,
      VM: (x0,x1) => x0.fetch(x1),
      VN: (x0,x1) => x0.fetch(x1),
      VO: x0 => x0.clipboard,
      VP: (x0,x1) => { x0.placeholder = x1 },
      VQ: (x0,x1) => x0.requestAnimationFrame(x1),
      VR: (x0,x1) => x0.query(x1),
      VS: (x0,x1) => x0.getFloatTimeDomainData(x1),
      VT: (x0,x1,x2,x3) => x0.slice(x1,x2,x3),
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
      WJ: (x0,x1) => x0.setLocalDescription(x1),
      WK: x0 => x0.channel,
      WL: x0 => x0.rtcp,
      WM: x0 => x0.fontFallbackBaseUrl,
      WN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      WO: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      WP: (x0,x1) => { x0.autocomplete = x1 },
      WQ: x0 => x0.currentTime,
      WR: x0 => ({audio: x0}),
      WS: x0 => x0.fftSize,
      WT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      XJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      XK: (x0,x1) => x0.createOffer(x1),
      XL: (x0,x1) => x0.setCodecPreferences(x1),
      XM: (x0,x1,x2) => x0.slice(x1,x2),
      XN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      XO: (x0,x1) => x0.append(x1),
      XP: (x0,x1) => { x0.type = x1 },
      XQ: x0 => x0.readyState,
      XR: (o,s,v) => o[s] = v,
      XS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      XT: (x0,x1) => x0.file(x1),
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
      YJ: x0 => x0.input,
      YK: x0 => x0.restartIce(),
      YL: x0 => globalThis.RTCRtpReceiver.getCapabilities(x0),
      YM: (x0,x1) => x0.decode(x1),
      YN: x0 => ({capture: x0}),
      YO: (x0,x1,x2) => x0.insertRule(x1,x2),
      YP: (x0,x1) => { x0.name = x1 },
      YQ: (x0,x1) => { x0.height = x1 },
      YR: () => Symbol("jsBoxedDartObjectProperty"),
      YS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      YT: x0 => x0.fullPath,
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
      ZJ: (x0,x1) => x0.createAnswer(x1),
      ZK: (x0,x1,x2) => x0.addTransceiver(x1,x2),
      ZL: x0 => x0.headerExtensions,
      ZM: (x0,x1) => x0.adoptText(x1),
      ZN: x0 => ({capture: x0}),
      ZO: (x0,x1) => x0.add(x1),
      ZP: (x0,x1) => { x0.placeholder = x1 },
      ZQ: (x0,x1) => { x0.width = x1 },
      ZR: x0 => x0.state,
      ZS: (x0,x1,x2) => x0.getCurrentPosition(x1,x2),
      ZT: x0 => x0.name,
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
      aJ: x0 => x0.type,
      aK: x0 => x0.getVideoTracks(),
      aL: x0 => x0.codecs,
      aM: x0 => x0.first(),
      aN: (x0,x1) => x0.item(x1),
      aO: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aP: (x0,x1) => { x0.scrollTop = x1 },
      aQ: (x0,x1,x2) => x0.insertBefore(x1,x2),
      aR: x0 => x0.permissions,
      aS: x0 => ({video: x0}),
      aT: (a, l) => a.length = l,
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
      bJ: x0 => x0.sdp,
      bK: (x0,x1) => x0.getUserMedia(x1),
      bL: x0 => x0.mid,
      bM: x0 => x0.next(),
      bN: x0 => x0.preventDefault(),
      bO: x0 => x0.preventDefault(),
      bP: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      bQ: x0 => x0.id,
      bR: x0 => x0.stop(),
      bS: x0 => x0.active,
      bT: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      cJ: (x0,x1) => x0.setConfiguration(x1),
      cK: (x0,x1) => ({video: x0,audio: x1}),
      cL: x0 => x0.receiver,
      cM: x0 => x0.current(),
      cN: x0 => x0.name,
      cO: x0 => x0.createRange(),
      cP: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      cQ: x0 => x0.offsetHeight,
      cR: x0 => x0.createMediaStreamDestination(),
      cS: x0 => x0.geolocation,
      cT: (x0,x1) => x0.readEntries(x1),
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
      dJ: x0 => x0.bufferedAmountLowThreshold,
      dK: x0 => x0.mediaDevices,
      dL: x0 => x0.getTransceivers(),
      dM: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      dN: (x0,x1,x2) => x0.slice(x1,x2),
      dO: (x0,x1) => x0.selectNode(x1),
      dP: x0 => x0.keyCode,
      dQ: x0 => x0.offsetWidth,
      dR: (x0,x1,x2) => ({mimeType: x0,audioBitsPerSecond: x1,bitsPerSecond: x2}),
      dS: (x0,x1) => x0.querySelector(x1),
      dT: x0 => x0.isDirectory,
      e: () => globalThis,
      eB: Function.prototype.call.bind(DataView.prototype.getInt32),
      eC: (string, token) => string.split(token),
      eD: x0 => x0.classList,
      eE: x0 => x0.x,
      eF: (x0,x1) => { x0.content = x1 },
      eG: x0 => x0.active,
      eH: x0 => x0.name,
      eI: (x0,x1,x2) => ({crv: x0,kty: x1,x: x2}),
      eJ: x0 => x0.bufferedAmount,
      eK: (a, i) => a.splice(i, 1),
      eL: x0 => x0.id,
      eM: x0 => x0.v8BreakIterator,
      eN: x0 => x0.size,
      eO: x0 => x0.getSelection(),
      eP: (x0,x1) => x0.scrollIntoView(x1),
      eQ: x0 => x0.stopPropagation(),
      eR: (x0,x1) => new MediaRecorder(x0,x1),
      eS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      eT: (x0,x1) => x0[x1],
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
      fJ: (x0,x1) => { x0.bufferedAmountLowThreshold = x1 },
      fK: x0 => x0.getSettings(),
      fL: x0 => x0.localDescription,
      fM: () => globalThis.Intl,
      fN: x0 => x0.length,
      fO: x0 => x0.removeAllRanges(),
      fP: x0 => x0.multiViewEnabled,
      fQ: x0 => x0.disabled,
      fR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      fS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      fT: x0 => x0.length,
      g: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gB: o => o instanceof Uint16Array,
      gC: (a, i) => a[i],
      gD: x0 => x0.hasFocus(),
      gE: x0 => x0.left,
      gF: (x0,x1) => x0.removeChild(x1),
      gG: (x0,x1,x2,x3) => x0.putImageData(x1,x2,x3),
      gH: x0 => x0.frameCount,
      gI: x0 => ({name: x0}),
      gJ: (x0,x1,x2,x3) => ({ordered: x0,protocol: x1,negotiated: x2,id: x3}),
      gK: x0 => x0.groupId,
      gL: x0 => x0.label,
      gM: (x0,x1) => x0.segment(x1),
      gN: x0 => x0.files,
      gO: (x0,x1) => x0.addRange(x1),
      gP: (x0,x1) => x0.replaceWith(x1),
      gQ: (x0,x1) => { x0.min = x1 },
      gR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gT: x0 => x0.items,
      h: (x0,x1) => ({addView: x0,removeView: x1}),
      hB: Function.prototype.call.bind(DataView.prototype.getUint16),
      hC: a => a.length,
      hD: x0 => x0.shiftKey,
      hE: x0 => x0.scrollTop,
      hF: x0 => x0.firstChild,
      hG: x0 => x0.arrayBuffer(),
      hH: x0 => x0.selectedTrack,
      hI: x0 => x0.stop(),
      hJ: (x0,x1,x2) => x0.createDataChannel(x1,x2),
      hK: x0 => x0.deviceId,
      hL: x0 => x0.kind,
      hM: x0 => x0.index,
      hN: x0 => x0.dataTransfer,
      hO: () => globalThis.window,
      hP: (x0,x1) => { x0.className = x1 },
      hQ: (x0,x1) => { x0.max = x1 },
      hR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      hS: (x0,x1) => { x0.onerror = x1 },
      hT: x0 => x0.onLine,
      i: (l, r) => l === r,
      iB: o => o instanceof Int16Array,
      iC: (x0,x1) => x0.test(x1),
      iD: x0 => x0.body,
      iE: x0 => x0.offsetTop,
      iF: x0 => x0.viewConstraints,
      iG: (x0,x1) => x0.transferFromImageBitmap(x1),
      iH: x0 => x0.completed,
      iI: x0 => x0.appVersion,
      iJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      iK: x0 => x0.resizeMode,
      iL: x0 => x0.groupId,
      iM: x0 => x0.next(),
      iN: (x0,x1) => x0.getData(x1),
      iO: (x0,x1) => { x0.innerText = x1 },
      iP: (x0,x1) => { x0.tabIndex = x1 },
      iQ: (x0,x1) => { x0.disabled = x1 },
      iR: x0 => x0.resume(),
      iS: (x0,x1) => { x0.oncancel = x1 },
      iT: (x0,x1) => x0.createMediaElementSource(x1),
      j: x0 => x0.random(),
      jB: Function.prototype.call.bind(DataView.prototype.getInt16),
      jC: x0 => x0.userAgent,
      jD: x0 => x0.visibilityState,
      jE: x0 => x0.scrollLeft,
      jF: x0 => x0.hostElement,
      jG: x0 => x0.rasterEndMilliseconds,
      jH: x0 => x0.ready,
      jI: x0 => x0.vendor,
      jJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      jK: x0 => x0.facingMode,
      jL: x0 => x0.deviceId,
      jM: x0 => x0.value,
      jN: x0 => x0.clipboardData,
      jO: x0 => x0.offsetY,
      jP: (x0,x1) => { x0.action = x1 },
      jQ: (x0,x1) => { x0.scrollLeft = x1 },
      jR: (x0,x1) => x0.createMediaStreamSource(x1),
      jS: (x0,x1) => { x0.onchange = x1 },
      jT: x0 => x0.createGain(),
      k: o => o,
      kB: o => o instanceof Uint8ClampedArray,
      kC: x0 => x0.navigator,
      kD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      kE: x0 => x0.offsetLeft,
      kF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kG: x0 => x0.rasterStartMilliseconds,
      kH: x0 => x0.tracks,
      kI: x0 => x0.userAgent,
      kJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kK: x0 => x0.frameRate,
      kL: x0 => x0.enumerateDevices(),
      kM: x0 => x0.done,
      kN: (a, i) => a.splice(i, 1)[0],
      kO: x0 => x0.offsetX,
      kP: (x0,x1) => { x0.method = x1 },
      kQ: (x0,x1) => { x0.spellcheck = x1 },
      kR: (x0,x1) => x0.start(x1),
      kS: x0 => x0.lastModified,
      kT: x0 => x0.createStereoPanner(),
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
      lI: (x0,x1) => x0.send(x1),
      lJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lK: x0 => x0.aspectRatio,
      lL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lM: x0 => x0.iterator,
      lN: () => globalThis.Notification.requestPermission(),
      lO: x0 => x0.button,
      lP: (x0,x1) => { x0.noValidate = x1 },
      lQ: (x0,x1) => { x0.disabled = x1 },
      lR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lS: x0 => x0.files,
      lT: (x0,x1) => { x0.value = x1 },
      m: () => globalThis.Math,
      mB: Function.prototype.call.bind(DataView.prototype.setInt32),
      mC: Object.is,
      mD: x0 => new Intl.Locale(x0),
      mE: x0 => x0.offsetY,
      mF: (x0,x1) => x0.requestAnimationFrame(x1),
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
      mI: x0 => x0.getStats(),
      mJ: (x0,x1) => { x0.onbufferedamountlow = x1 },
      mK: x0 => x0.height,
      mL: (x0,x1) => { x0.ondevicechange = x1 },
      mM: () => globalThis.Symbol,
      mN: () => new XMLHttpRequest(),
      mO: x0 => x0.classList,
      mP: x0 => x0.click(),
      mQ: (x0,x1) => x0.cancelVideoFrameCallback(x1),
      mR: (x0,x1) => { x0.onended = x1 },
      mS: x0 => x0.target,
      mT: x0 => x0.gain,
      n: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      nB: Function.prototype.call.bind(DataView.prototype.setUint32),
      nC: x0 => x0.vendor,
      nD: x0 => x0.region,
      nE: x0 => x0.offsetX,
      nF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      nG: (x0,x1) => { x0.height = x1 },
      nH: () => globalThis.window.ImageDecoder,
      nI: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      nJ: (x0,x1) => { x0.onmessage = x1 },
      nK: x0 => x0.width,
      nL: x0 => ({type: x0}),
      nM: (x0,x1) => new Intl.Segmenter(x0,x1),
      nN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      nO: x0 => x0.sheet,
      nP: (x0,x1) => x0.getElementsByClassName(x1),
      nQ: (x0,x1) => x0.cancelAnimationFrame(x1),
      nR: x0 => x0.disconnect(),
      nS: (x0,x1) => x0.replaceChildren(x1),
      nT: (x0,x1) => { x0.crossOrigin = x1 },
      o: b => !!b,
      oB: Function.prototype.call.bind(DataView.prototype.setInt16),
      oC: (x0,x1) => x0.createTextNode(x1),
      oD: x0 => x0.script,
      oE: (o, p, r) => o.replace(p, () => r),
      oF: x0 => x0.now(),
      oG: (x0,x1) => { x0.width = x1 },
      oH: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      oI: x0 => x0.connectionState,
      oJ: x0 => x0.arrayBuffer(),
      oK: x0 => x0.channelCount,
      oL: (x0,x1) => new Blob(x0,x1),
      oM: x0 => x0.Segmenter,
      oN: x0 => x0.send(),
      oO: x0 => x0.head,
      oP: (x0,x1) => x0.dispatchEvent(x1),
      oQ: x0 => x0.canvasKitMaximumSurfaces,
      oR: (x0,x1) => x0.removeTrack(x1),
      oS: (x0,x1) => { x0.accept = x1 },
      oT: x0 => x0.extraAssets,
      p: () => globalThis.document,
      pB: Function.prototype.call.bind(DataView.prototype.setUint16),
      pC: (x0,x1) => { x0.id = x1 },
      pD: x0 => x0.language,
      pE: (o, p, r) => o.replaceAll(p, () => r),
      pF: x0 => x0.performance,
      pG: x0 => x0.convertToBlob(),
      pH: (a, s, e) => a.slice(s, e),
      pI: x0 => x0.iceConnectionState,
      pJ: (x0,x1) => { x0.onopen = x1 },
      pK: x0 => x0.latency,
      pL: x0 => globalThis.URL.createObjectURL(x0),
      pM: () => new TextDecoder(),
      pN: x0 => x0.type,
      pO: x0 => globalThis.destinovaSecrets.read(x0),
      pP: (x0,x1) => x0.createEvent(x1),
      pQ: x0 => x0.nextSibling,
      pR: x0 => x0.close(),
      pS: (x0,x1) => { x0.multiple = x1 },
      pT: x0 => x0.fontManifest,
      q: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qB: Function.prototype.call.bind(DataView.prototype.setUint8),
      qC: (x0,x1) => { x0.nonce = x1 },
      qD: x0 => x0.languages,
      qE: x0 => x0.deltaMode,
      qF: (a, l) => a.length = l,
      qG: (x0,x1,x2) => new ImageData(x0,x1,x2),
      qH: () => new AbortController(),
      qI: x0 => new WebSocket(x0),
      qJ: (x0,x1) => { x0.onclose = x1 },
      qK: x0 => x0.noiseSuppression,
      qL: x0 => globalThis.URL.revokeObjectURL(x0),
      qM: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      qN: x0 => x0.response,
      qO: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      qP: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      qQ: (x0,x1) => x0.debug(x1),
      qR: (x0,x1) => x0.warn(x1),
      qS: (x0,x1) => { x0.type = x1 },
      qT: x0 => x0.assetManifest,
      r: (x0,x1) => x0.focus(x1),
      rB: Function.prototype.call.bind(DataView.prototype.setInt8),
      rC: x0 => x0.nonce,
      rD: (x0,x1) => x0.observe(x1),
      rE: x0 => x0.deltaY,
      rF: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      rG: (x0,x1) => x0.getContext(x1),
      rH: x0 => x0.abort(),
      rI: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      rJ: (x0,x1) => { x0.maxPacketLifeTime = x1 },
      rK: x0 => x0.autoGainControl,
      rL: x0 => x0.stop(),
      rM: a => a.pop(),
      rN: (x0,x1) => { x0.responseType = x1 },
      rO: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      rP: x0 => x0.readText(),
      rQ: x0 => x0.hostElement,
      rR: () => globalThis.console,
      rS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      rT: x0 => x0.buildConfig,
      s: () => ({}),
      sB: Function.prototype.call.bind(DataView.prototype.getInt8),
      sC: () => globalThis.window.flutterConfiguration,
      sD: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sE: x0 => x0.deltaX,
      sF: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF64ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      sG: (x0,x1) => new OffscreenCanvas(x0,x1),
      sH: () => new Headers(),
      sI: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      sJ: (x0,x1) => { x0.maxRetransmits = x1 },
      sK: x0 => x0.echoCancellation,
      sL: x0 => x0.direction,
      sM: x0 => globalThis.window.crypto.getRandomValues(x0),
      sN: x0 => x0.decode(),
      sO: x0 => x0.history,
      sP: x0 => x0.clipboard,
      sQ: x0 => x0.location,
      sR: (x0,x1) => x0.connect(x1),
      sS: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      sT: x0 => x0.length,
      t: (o, p, v) => o[p] = v,
      tB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int8Array) return 1;
        return 2;
      },
      tC: (x0,x1) => x0.attachShadow(x1),
      tD: x0 => new ResizeObserver(x0),
      tE: x0 => x0.wheelDeltaY,
      tF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      tG: x0 => x0.allocationSize(),
      tH: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      tI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tJ: (x0,x1) => { x0.binaryType = x1 },
      tK: x0 => x0.sampleSize,
      tL: x0 => x0.track,
      tM: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      tN: (x0,x1) => { x0.src = x1 },
      tO: x0 => x0.search,
      tP: (x0,x1) => x0.writeText(x1),
      tQ: (x0,x1) => x0.getModifierState(x1),
      tR: x0 => x0.createAnalyser(),
      tS: x0 => x0.height,
      tT: x0 => x0.getReader(),
      u: () => [],
      uB: (o, start, length) => new Float64Array(o.buffer, o.byteOffset + start, length),
      uC: (x0,x1) => x0.createElement(x1),
      uD: (x0,x1) => x0.getPropertyValue(x1),
      uE: x0 => x0.wheelDeltaX,
      uF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      uG: (x0,x1) => x0.copyTo(x1),
      uH: (x0,x1,x2) => x0.fetch(x1,x2),
      uI: x0 => x0.close(),
      uJ: x0 => x0.label,
      uK: x0 => x0.sampleRate,
      uL: x0 => globalThis.RTCRtpSender.getCapabilities(x0),
      uM: x0 => x0.x,
      uN: (x0,x1) => x0.createElement(x1),
      uO: x0 => x0.location,
      uP: x0 => x0.unlock(),
      uQ: x0 => x0.metaKey,
      uR: (x0,x1) => { x0.smoothingTimeConstant = x1 },
      uS: x0 => x0.width,
      uT: x0 => x0.value,
      v: (a, i) => a.push(i),
      vB: (o, start, length) => new Float32Array(o.buffer, o.byteOffset + start, length),
      vC: x0 => x0.scale,
      vD: x0 => globalThis.parseFloat(x0),
      vE: x0 => x0.bottom,
      vF: (o, start, length) => new BigInt64Array(o.buffer, o.byteOffset + start, length),
      vG: (x0,x1) => { x0.height = x1 },
      vH: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      vI: x0 => x0.readyState,
      vJ: x0 => x0.close(),
      vK: (x0,x1) => x0.applyConstraints(x1),
      vL: x0 => x0.state,
      vM: x0 => x0.d,
      vN: () => globalThis.document,
      vO: x0 => x0.pathname,
      vP: (x0,x1) => x0.lock(x1),
      vQ: x0 => x0.altKey,
      vR: (x0,x1) => { x0.fftSize = x1 },
      vS: (x0,x1) => { x0.src = x1 },
      vT: x0 => x0.done,
      w: x0 => new Int8Array(x0),
      wB: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      wC: x0 => x0.visualViewport,
      wD: (x0,x1) => x0.getComputedStyle(x1),
      wE: x0 => x0.right,
      wF: x0 => new WeakRef(x0),
      wG: (x0,x1) => { x0.width = x1 },
      wH: (x0,x1) => x0.forEach(x1),
      wI: (x0,x1) => { x0.binaryType = x1 },
      wJ: (x0,x1) => x0.removeTrack(x1),
      wK: x0 => x0.getConstraints(),
      wL: () => new AudioContext(),
      wM: (x0,x1) => globalThis.crypto.subtle.exportKey(x0,x1),
      wN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      wO: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      wP: x0 => x0.orientation,
      wQ: x0 => x0.ctrlKey,
      wR: (x0,x1) => { x0.onerror = x1 },
      wS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      wT: x0 => x0.read(),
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
      xF: x0 => x0.deref(),
      xG: (x0,x1) => x0.toDataURL(x1),
      xH: x0 => x0.arrayBuffer(),
      xI: (x0,x1,x2) => ({candidate: x0,sdpMid: x1,sdpMLineIndex: x2}),
      xJ: x0 => x0.track,
      xK: x0 => x0.sender,
      xL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      xM: x0 => x0.privateKey,
      xN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      xO: x0 => x0.state,
      xP: (x0,x1) => x0.querySelector(x1),
      xQ: x0 => x0.isComposing,
      xR: x0 => x0.message,
      xS: x0 => x0.maxTouchPoints,
      xT: x0 => x0.body,
      y: x0 => new Uint8Array(x0),
      yB: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      yC: x0 => x0.height,
      yD: x0 => x0.computedStyleMap(),
      yE: x0 => x0.clientX,
      yF: () => globalThis.WeakRef,
      yG: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      yH: x0 => x0.statusText,
      yI: (x0,x1) => x0.addIceCandidate(x1),
      yJ: x0 => new RTCPeerConnection(x0),
      yK: x0 => x0.getStats(),
      yL: x0 => x0.payload,
      yM: (x0,x1,x2) => globalThis.crypto.subtle.generateKey(x0,x1,x2),
      yN: (x0,x1,x2) => x0.addEventListener(x1,x2),
      yO: x0 => x0.hash,
      yP: (x0,x1) => { x0.title = x1 },
      yQ: x0 => x0.code,
      yR: (x0,x1) => { x0.onstop = x1 },
      yS: x0 => x0.hardwareConcurrency,
      yT: x0 => x0.assetBase,
      z: x0 => new Uint8ClampedArray(x0),
      zB: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      zC: x0 => x0.width,
      zD: (x0,x1) => x0.get(x1),
      zE: x0 => x0.changedTouches,
      zF: (d, digits) => d.toFixed(digits),
      zG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9) => x0.drawImage(x1,x2,x3,x4,x5,x6,x7,x8,x9),
      zH: x0 => x0.status,
      zI: x0 => x0.type,
      zJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      zK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      zL: x0 => x0.reply,
      zM: (x0,x1,x2,x3) => x0.encrypt(x1,x2,x3),
      zN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      zO: x0 => x0.state,
      zP: (x0,x1) => x0.vibrate(x1),
      zQ: x0 => x0.repeat,
      zR: x0 => x0.mimeType,
      zS: x0 => x0.vendorSub,
      zT: x0 => x0.loader,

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

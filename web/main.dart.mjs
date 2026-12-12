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
      AH: x0 => x0.naturalHeight,
      AI: x0 => x0.close(),
      AJ: (x0,x1) => { x0.maxRetransmits = x1 },
      AK: x0 => x0.getVideoTracks(),
      AL: o => o.byteLength,
      AM: (x0,x1) => x0.decode(x1),
      AN: x0 => ({capture: x0}),
      AO: x0 => x0.pathname,
      AP: x0 => x0.unlock(),
      AQ: (x0,x1) => { x0.width = x1 },
      AR: () => Symbol("jsBoxedDartObjectProperty"),
      AS: (x0,x1) => x0.querySelector(x1),
      AT: (x0,x1) => x0.readEntries(x1),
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
      BH: x0 => x0.naturalWidth,
      BI: x0 => x0.readyState,
      BJ: (x0,x1) => { x0.binaryType = x1 },
      BK: x0 => x0.getAudioTracks(),
      BL: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      BM: (x0,x1) => x0.adoptText(x1),
      BN: x0 => x0.preventDefault(),
      BO: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      BP: (x0,x1) => x0.lock(x1),
      BQ: (x0,x1) => x0.applyConstraints(x1),
      BR: x0 => x0.state,
      BS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BT: x0 => x0.isDirectory,
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: x0 => new Uint16Array(x0),
      CC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      CD: x0 => x0.tabIndex,
      CE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CF: x0 => x0.touches,
      CG: x0 => x0.deref(),
      CH: x0 => x0.displayWidth,
      CI: (x0,x1) => x0.send(x1),
      CJ: x0 => x0.id,
      CK: (x0,x1) => x0.getUserMedia(x1),
      CL: (x0,x1,x2) => globalThis.crypto.subtle.decrypt(x0,x1,x2),
      CM: x0 => x0.first(),
      CN: (x0,x1) => x0.item(x1),
      CO: x0 => x0.state,
      CP: x0 => x0.orientation,
      CQ: (x0,x1,x2) => x0.insertBefore(x1,x2),
      CR: x0 => x0.permissions,
      CS: (x0,x1,x2,x3) => x0.toBlob(x1,x2,x3),
      CT: (x0,x1) => x0[x1],
      D: Function.prototype.call.bind(BigInt.prototype.toString),
      DB: x0 => new Int32Array(x0),
      DC: (x0,x1) => x0.querySelector(x1),
      DD: (x0,x1) => x0.contains(x1),
      DE: x0 => x0.matches,
      DF: x0 => x0.pressure,
      DG: () => globalThis.WeakRef,
      DH: x0 => x0.width,
      DI: (x0,x1) => { x0.binaryType = x1 },
      DJ: x0 => x0.label,
      DK: (x0,x1) => ({video: x0,audio: x1}),
      DL: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      DM: x0 => x0.next(),
      DN: x0 => x0.name,
      DO: x0 => x0.hash,
      DP: (x0,x1) => x0.querySelector(x1),
      DQ: x0 => x0.id,
      DR: x0 => x0.stop(),
      DS: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      DT: x0 => x0.length,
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
      EH: x0 => x0.close(),
      EI: (x0,x1,x2) => x0.addTransceiver(x1,x2),
      EJ: x0 => x0.close(),
      EK: x0 => x0.mediaDevices,
      EL: () => globalThis.window.isSecureContext,
      EM: x0 => x0.current(),
      EN: x0 => x0.size,
      EO: x0 => x0.state,
      EP: (x0,x1) => { x0.title = x1 },
      EQ: x0 => x0.offsetHeight,
      ER: x0 => x0.createMediaStreamDestination(),
      ES: x0 => x0.height,
      ET: x0 => x0.items,
      F: () => new Error().stack,
      FB: x0 => new Uint32Array(x0),
      FC: x0 => x0.length,
      FD: x0 => x0.parentNode,
      FE: x0 => x0.matches,
      FF: x0 => x0.tiltX,
      FG: (o, m, a) => o[m].apply(o, a),
      FH: x0 => new Uint8Array(x0),
      FI: (x0,x1,x2) => ({candidate: x0,sdpMid: x1,sdpMLineIndex: x2}),
      FJ: x0 => x0.track,
      FK: (x0,x1) => x0.getDisplayMedia(x1),
      FL: () => globalThis.crypto.subtle,
      FM: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      FN: x0 => x0.type,
      FO: (x0,x1) => x0.go(x1),
      FP: (x0,x1) => x0.vibrate(x1),
      FQ: x0 => x0.offsetWidth,
      FR: (x0,x1,x2) => ({mimeType: x0,audioBitsPerSecond: x1,bitsPerSecond: x2}),
      FS: x0 => x0.width,
      FT: x0 => x0.onLine,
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
      GH: (x0,x1,x2) => x0.set(x1,x2),
      GI: (x0,x1) => x0.addIceCandidate(x1),
      GJ: x0 => new RTCPeerConnection(x0),
      GK: x0 => x0.appVersion,
      GL: (x0,x1,x2) => globalThis.crypto.subtle.sign(x0,x1,x2),
      GM: x0 => x0.v8BreakIterator,
      GN: x0 => x0.length,
      GO: (x0,x1) => x0.querySelectorAll(x1),
      GP: x0 => x0.content,
      GQ: x0 => x0.stopPropagation(),
      GR: (x0,x1) => new MediaRecorder(x0,x1),
      GS: (x0,x1) => { x0.src = x1 },
      GT: (x0,x1) => x0.createMediaElementSource(x1),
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
      HH: x0 => x0.buffer,
      HI: x0 => x0.type,
      HJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      HK: x0 => x0.vendor,
      HL: (x0,x1) => ({name: x0,hash: x1}),
      HM: () => globalThis.Intl,
      HN: x0 => x0.files,
      HO: x0 => x0.maxHeight,
      HP: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      HQ: x0 => x0.disabled,
      HR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      HS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      HT: x0 => x0.createGain(),
      I: Function.prototype.call.bind(String.prototype.indexOf),
      IB: x0 => new Float64Array(x0),
      IC: x0 => x0.remove(),
      ID: x0 => x0.clientY,
      IE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IF: x0 => x0.getCoalescedEvents(),
      IG: (x0,x1) => x0.append(x1),
      IH: x0 => x0.wasmMemory,
      II: x0 => x0.sdp,
      IJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IK: x0 => x0.getParameters(),
      IL: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,info: x3}),
      IM: (x0,x1) => x0.segment(x1),
      IN: x0 => x0.dataTransfer,
      IO: x0 => x0.maxWidth,
      IP: (x0,x1) => x0.append(x1),
      IQ: (x0,x1) => { x0.min = x1 },
      IR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      IT: x0 => x0.createStereoPanner(),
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
      JH: () => globalThis.window._flutter_skwasmInstance,
      JI: x0 => x0.remoteDescription,
      JJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      JK: (x0,x1) => x0.setParameters(x1),
      JL: (x0,x1,x2) => globalThis.crypto.subtle.deriveBits(x0,x1,x2),
      JM: x0 => x0.index,
      JN: (x0,x1) => x0.getData(x1),
      JO: x0 => x0.minHeight,
      JP: (x0,x1,x2) => x0.insertRule(x1,x2),
      JQ: (x0,x1) => { x0.max = x1 },
      JR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      JS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      JT: (x0,x1) => { x0.value = x1 },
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
      KH: (x0,x1,x2,x3,x4,x5) => x0.createImageBitmap(x1,x2,x3,x4,x5),
      KI: (x0,x1) => ({type: x0,sdp: x1}),
      KJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      KK: (x0,x1) => { x0.encodings = x1 },
      KL: (x0,x1,x2,x3) => ({crv: x0,d: x1,kty: x2,x: x3}),
      KM: x0 => x0.next(),
      KN: x0 => x0.clipboardData,
      KO: x0 => x0.minWidth,
      KP: (x0,x1) => x0.add(x1),
      KQ: (x0,x1) => { x0.disabled = x1 },
      KR: x0 => x0.resume(),
      KS: (x0,x1) => { x0.onerror = x1 },
      KT: x0 => x0.gain,
      L: o => o === undefined,
      LB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      LC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      LD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      LE: (o, i) => o[i],
      LF: x0 => x0.index,
      LG: x0 => x0.body,
      LH: (x0,x1,x2) => x0.createImageBitmap(x1,x2),
      LI: (x0,x1) => x0.setRemoteDescription(x1),
      LJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LK: x0 => x0.clockRate,
      LL: (x0,x1,x2) => ({crv: x0,kty: x1,x: x2}),
      LM: x0 => x0.value,
      LN: () => globalThis.Notification.requestPermission(),
      LO: (x0,x1) => x0.removeProperty(x1),
      LP: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LQ: (x0,x1) => { x0.scrollLeft = x1 },
      LR: (x0,x1) => x0.createMediaStreamSource(x1),
      LS: (x0,x1) => { x0.oncancel = x1 },
      LT: (x0,x1) => { x0.crossOrigin = x1 },
      M: o => String(o),
      MB: (x0,x1,x2) => new DataView(x0,x1,x2),
      MC: x0 => x0.style,
      MD: (x0,x1) => x0.closest(x1),
      ME: o => o.length,
      MF: s => s.toUpperCase(),
      MG: (x0,x1) => { x0.display = x1 },
      MH: (x0,x1) => x0.createImageBitmap(x1),
      MI: (x0,x1,x2) => x0.addEventListener(x1,x2),
      MJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      MK: x0 => x0.payloadType,
      ML: (x0,x1) => ({name: x0,public: x1}),
      MM: x0 => x0.done,
      MN: () => new XMLHttpRequest(),
      MO: (x0,x1) => x0.add(x1),
      MP: x0 => x0.preventDefault(),
      MQ: (x0,x1) => { x0.spellcheck = x1 },
      MR: (x0,x1) => x0.start(x1),
      MS: (x0,x1) => { x0.onchange = x1 },
      MT: x0 => x0.extraAssets,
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
      NH: x0 => new Blob(x0),
      NI: x0 => x0.getSelectedCandidatePair(),
      NJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NK: x0 => x0.active,
      NL: x0 => ({name: x0}),
      NM: x0 => x0.iterator,
      NN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      NO: x0 => x0.data,
      NP: x0 => x0.createRange(),
      NQ: (x0,x1) => { x0.disabled = x1 },
      NR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      NS: x0 => x0.lastModified,
      NT: x0 => x0.fontManifest,
      O: (x0,x1) => x0.didCreateEngineInitializer(x1),
      OB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      OC: o => o,
      OD: (handle) => clearTimeout(handle),
      OE: x0 => x0.language,
      OF: (a, s) => a.join(s),
      OG: () => globalThis.document,
      OH: x0 => x0.close(),
      OI: x0 => x0.usernameFragment,
      OJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      OK: x0 => x0.headerExtensions,
      OL: x0 => globalThis.RTCRtpSender.getCapabilities(x0),
      OM: () => globalThis.Symbol,
      ON: x0 => x0.send(),
      OO: (x0,x1) => x0.removeAttribute(x1),
      OP: (x0,x1) => x0.selectNode(x1),
      OQ: (x0,x1) => x0.cancelVideoFrameCallback(x1),
      OR: (x0,x1) => { x0.onended = x1 },
      OS: x0 => x0.files,
      OT: x0 => x0.assetManifest,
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
      PG: x0 => x0.pop(),
      PH: (x0,x1) => { x0.src = x1 },
      PI: x0 => x0.sdpMLineIndex,
      PJ: x0 => x0.id,
      PK: x0 => x0.reducedSize,
      PL: x0 => x0.state,
      PM: (x0,x1) => new Intl.Segmenter(x0,x1),
      PN: x0 => x0.type,
      PO: (x0,x1) => { x0.value = x1 },
      PP: x0 => x0.getSelection(),
      PQ: (x0,x1) => x0.cancelAnimationFrame(x1),
      PR: x0 => x0.disconnect(),
      PS: x0 => x0.target,
      PT: x0 => x0.buildConfig,
      Q: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      QB: o => o.byteOffset,
      QC: (x0,x1) => x0.warn(x1),
      QD: x0 => x0.platform,
      QE: () => globalThis.window.FinalizationRegistry,
      QF: () => globalThis.console,
      QG: x0 => x0.close(),
      QH: x0 => x0.duration,
      QI: x0 => x0.sdpMid,
      QJ: x0 => x0.streams,
      QK: x0 => x0.cname,
      QL: () => new AudioContext(),
      QM: x0 => x0.Segmenter,
      QN: x0 => x0.response,
      QO: (x0,x1) => { x0.value = x1 },
      QP: x0 => x0.removeAllRanges(),
      QQ: x0 => x0.canvasKitMaximumSurfaces,
      QR: (x0,x1) => x0.removeTrack(x1),
      QS: (x0,x1) => x0.replaceChildren(x1),
      QT: x0 => x0.length,
      R: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      RB: o => o.buffer,
      RC: x0 => x0.console,
      RD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      RE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RF: s => s.trimRight(),
      RG: x0 => x0.tag,
      RH: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      RI: x0 => x0.candidate,
      RJ: x0 => x0.transceiver,
      RK: x0 => x0.rtcp,
      RL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      RM: () => new TextDecoder(),
      RN: (x0,x1) => { x0.responseType = x1 },
      RO: x0 => x0.value,
      RP: (x0,x1) => x0.addRange(x1),
      RQ: x0 => x0.nextSibling,
      RR: x0 => x0.close(),
      RS: (x0,x1) => { x0.accept = x1 },
      RT: x0 => x0.getReader(),
      S: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SB: Function.prototype.call.bind(DataView.prototype.getUint8),
      SC: () => globalThis.window,
      SD: Date.now,
      SE: x0 => new window.FinalizationRegistry(x0),
      SF: x0 => x0.blur(),
      SG: x0 => x0.getNotifications(),
      SH: (x0,x1) => x0.decode(x1),
      SI: x0 => x0.remote,
      SJ: x0 => x0.receiver,
      SK: (x0,x1) => x0.setCodecPreferences(x1),
      SL: x0 => x0.payload,
      SM: a => a.pop(),
      SN: x0 => x0.naturalHeight,
      SO: x0 => x0.selectionDirection,
      SP: () => globalThis.window,
      SQ: (x0,x1) => x0.debug(x1),
      SR: (x0,x1) => x0.warn(x1),
      SS: (x0,x1) => { x0.multiple = x1 },
      ST: x0 => x0.value,
      T: x0 => new Promise(x0),
      TB: (b, o) => new DataView(b, o),
      TC: (o, c) => o instanceof c,
      TD: (x0,x1) => x0.contains(x1),
      TE: (x0,x1) => x0.unregister(x1),
      TF: x0 => x0.button,
      TG: (o, p, v) => o[p] = v,
      TH: x0 => x0.image,
      TI: x0 => x0.local,
      TJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      TK: x0 => globalThis.RTCRtpReceiver.getCapabilities(x0),
      TL: x0 => x0.reply,
      TM: x0 => globalThis.URL.revokeObjectURL(x0),
      TN: x0 => x0.naturalWidth,
      TO: x0 => x0.selectionStart,
      TP: (x0,x1) => { x0.innerText = x1 },
      TQ: x0 => x0.hostElement,
      TR: () => globalThis.console,
      TS: (x0,x1) => { x0.type = x1 },
      TT: x0 => x0.done,
      U: (x0,x1,x2) => x0.call(x1,x2),
      UB: (b, o, l) => new DataView(b, o, l),
      UC: (x0,x1) => x0.exec(x1),
      UD: (decoder, codeUnits) => decoder.decode(codeUnits),
      UE: x0 => x0.preventDefault(),
      UF: (x0,x1) => x0.prepend(x1),
      UG: (map, o, v) => map.set(o, v),
      UH: x0 => x0.close(),
      UI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UK: x0 => x0.headerExtensions,
      UL: x0 => x0.id,
      UM: x0 => ({type: x0}),
      UN: (x0,x1) => x0.createElement(x1),
      UO: x0 => x0.selectionEnd,
      UP: x0 => x0.offsetY,
      UQ: x0 => x0.location,
      UR: (x0,x1) => x0.connect(x1),
      US: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      UT: x0 => x0.read(),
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
      VG: (x0,x1,x2) => x0.showNotification(x1,x2),
      VH: (x0,x1,x2,x3,x4) => ({type: x0,data: x1,premultiplyAlpha: x2,colorSpaceConversion: x3,preferAnimation: x4}),
      VI: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      VJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      VK: x0 => x0.codecs,
      VL: x0 => x0.action,
      VM: (x0,x1) => new Blob(x0,x1),
      VN: (x0,x1) => { x0.pointerEvents = x1 },
      VO: x0 => x0.value,
      VP: x0 => x0.offsetX,
      VQ: (x0,x1) => x0.getModifierState(x1),
      VR: x0 => x0.createAnalyser(),
      VS: x0 => x0.maxTouchPoints,
      VT: x0 => x0.body,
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
      WG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9,x10,x11,x12) => ({dir: x0,lang: x1,body: x2,tag: x3,image: x4,icon: x5,badge: x6,timestamp: x7,renotify: x8,silent: x9,requireInteraction: x10,data: x11,actions: x12}),
      WH: x0 => new window.ImageDecoder(x0),
      WI: (o, a) => o === a,
      WJ: x0 => x0.muted,
      WK: x0 => x0.mid,
      WL: x0 => x0.data,
      WM: x0 => globalThis.URL.createObjectURL(x0),
      WN: (x0,x1) => { x0.height = x1 },
      WO: x0 => x0.selectionDirection,
      WP: x0 => x0.button,
      WQ: x0 => x0.metaKey,
      WR: (x0,x1) => { x0.smoothingTimeConstant = x1 },
      WS: x0 => x0.hardwareConcurrency,
      WT: x0 => x0.assetBase,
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
      XG: x0 => x0.active,
      XH: x0 => x0.name,
      XI: x0 => x0.getSenders(),
      XJ: x0 => x0.enabled,
      XK: x0 => x0.receiver,
      XL: x0 => x0.serviceWorker,
      XM: x0 => globalThis.window.crypto.getRandomValues(x0),
      XN: (x0,x1) => { x0.width = x1 },
      XO: x0 => x0.selectionStart,
      XP: x0 => x0.classList,
      XQ: x0 => x0.altKey,
      XR: (x0,x1) => { x0.fftSize = x1 },
      XS: x0 => x0.vendorSub,
      XT: x0 => x0.loader,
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
      YG: () => globalThis.Notification.permission,
      YH: x0 => x0.repetitionCount,
      YI: x0 => x0.transport,
      YJ: x0 => x0.label,
      YK: x0 => x0.getTransceivers(),
      YL: x0 => x0.navigator,
      YM: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      YN: x0 => x0.style,
      YO: x0 => x0.selectionEnd,
      YP: x0 => x0.sheet,
      YQ: x0 => x0.ctrlKey,
      YR: (x0,x1) => { x0.onerror = x1 },
      YS: x0 => x0.productSub,
      YT: () => globalThis._flutter,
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
      ZG: (x0,x1,x2,x3) => x0.putImageData(x1,x2,x3),
      ZH: x0 => x0.frameCount,
      ZI: x0 => x0.iceTransport,
      ZJ: x0 => x0.kind,
      ZK: x0 => x0.id,
      ZL: () => globalThis.window,
      ZM: x0 => x0.x,
      ZN: (x0,x1) => { x0.src = x1 },
      ZO: (x0,x1) => { x0.name = x1 },
      ZP: x0 => x0.head,
      ZQ: x0 => x0.isComposing,
      ZR: x0 => x0.message,
      ZS: x0 => x0.product,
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
      aG: x0 => x0.arrayBuffer(),
      aH: x0 => x0.selectedTrack,
      aI: x0 => x0.transport,
      aJ: x0 => x0.track,
      aK: x0 => x0.localDescription,
      aL: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      aM: x0 => x0.d,
      aN: () => globalThis.document,
      aO: (x0,x1) => { x0.placeholder = x1 },
      aP: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      aQ: x0 => x0.code,
      aR: (x0,x1) => { x0.onstop = x1 },
      aS: x0 => x0.platform,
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
      bG: (x0,x1) => x0.transferFromImageBitmap(x1),
      bH: x0 => x0.completed,
      bI: x0 => x0.sctp,
      bJ: (x0,x1) => { x0.onicegatheringstatechange = x1 },
      bK: x0 => x0.getSettings(),
      bL: x0 => x0.abort(),
      bM: (x0,x1) => globalThis.crypto.subtle.exportKey(x0,x1),
      bN: x0 => x0.src,
      bO: (x0,x1) => { x0.autocomplete = x1 },
      bP: (x0,x1) => { x0.visibility = x1 },
      bQ: x0 => x0.repeat,
      bR: x0 => x0.mimeType,
      bS: x0 => x0.languages,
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
      cG: x0 => x0.rasterEndMilliseconds,
      cH: x0 => x0.ready,
      cI: x0 => x0.signalingState,
      cJ: x0 => x0.iceGatheringState,
      cK: x0 => x0.groupId,
      cL: () => new AbortController(),
      cM: x0 => x0.privateKey,
      cN: x0 => x0.decode(),
      cO: (x0,x1) => { x0.type = x1 },
      cP: x0 => x0.visibility,
      cQ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      cR: (x0,x1) => { x0.ondataavailable = x1 },
      cS: x0 => x0.language,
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
      dG: x0 => x0.rasterStartMilliseconds,
      dH: x0 => x0.tracks,
      dI: (x0,x1) => ({type: x0,sdp: x1}),
      dJ: x0 => x0.candidate,
      dK: x0 => x0.deviceId,
      dL: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      dM: (x0,x1,x2) => globalThis.crypto.subtle.generateKey(x0,x1,x2),
      dN: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      dO: (x0,x1) => { x0.name = x1 },
      dP: (x0,x1) => { x0.top = x1 },
      dQ: (x0,x1) => { x0.loop = x1 },
      dR: x0 => x0.data,
      dS: x0 => x0.deviceMemory,
      e: () => globalThis,
      eB: Function.prototype.call.bind(DataView.prototype.getInt32),
      eC: (string, token) => string.split(token),
      eD: x0 => x0.classList,
      eE: x0 => x0.x,
      eF: (x0,x1) => { x0.content = x1 },
      eG: x0 => x0.imageBitmaps,
      eH: o => {
        const proto = Object.getPrototypeOf(o);
        return proto === Object.prototype || proto === null;
      },
      eI: (x0,x1) => x0.setLocalDescription(x1),
      eJ: x0 => x0.channel,
      eK: x0 => x0.resizeMode,
      eL: (x0,x1) => globalThis.fetch(x0,x1),
      eM: (x0,x1,x2,x3,x4,x5) => x0.drawImage(x1,x2,x3,x4,x5),
      eN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      eO: (x0,x1) => { x0.placeholder = x1 },
      eP: (x0,x1) => { x0.left = x1 },
      eQ: (x0,x1) => x0.start(x1),
      eR: x0 => x0.stream,
      eS: x0 => x0.appName,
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
      fG: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof ArrayBuffer) return 1;
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
          return 2;
        }
        return 3;
      },
      fH: o => Object.keys(o),
      fI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      fJ: (x0,x1) => x0.createOffer(x1),
      fK: x0 => x0.facingMode,
      fL: (x0,x1) => x0.get(x1),
      fM: (x0,x1,x2) => x0.toDataURL(x1,x2),
      fN: (x0,x1,x2) => x0.addEventListener(x1,x2),
      fO: (x0,x1) => { x0.scrollTop = x1 },
      fP: (x0,x1) => { x0.position = x1 },
      fQ: (x0,x1) => x0.end(x1),
      fR: (x0,x1) => { x0.channelCount = x1 },
      fS: x0 => x0.appCodeName,
      g: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gB: o => o instanceof Uint16Array,
      gC: (a, i) => a[i],
      gD: x0 => x0.hasFocus(),
      gE: x0 => x0.left,
      gF: (x0,x1) => x0.removeChild(x1),
      gG: (x0,x1) => { x0.height = x1 },
      gH: () => globalThis.window.ImageDecoder,
      gI: x0 => x0.input,
      gJ: x0 => x0.restartIce(),
      gK: x0 => x0.frameRate,
      gL: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      gM: (x0,x1) => x0.removeAttribute(x1),
      gN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      gO: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      gP: (x0,x1) => { x0.opacity = x1 },
      gQ: x0 => x0.length,
      gR: x0 => globalThis.MediaRecorder.isTypeSupported(x0),
      gS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      h: (x0,x1) => ({addView: x0,removeView: x1}),
      hB: Function.prototype.call.bind(DataView.prototype.getUint16),
      hC: a => a.length,
      hD: x0 => x0.shiftKey,
      hE: x0 => x0.scrollTop,
      hF: x0 => x0.firstChild,
      hG: (x0,x1) => { x0.width = x1 },
      hH: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      hI: (x0,x1) => x0.createAnswer(x1),
      hJ: (x0,x1) => x0.removeTrack(x1),
      hK: x0 => x0.aspectRatio,
      hL: (x0,x1) => x0.forEach(x1),
      hM: x0 => x0.load(),
      hN: x0 => x0.send(),
      hO: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      hP: (x0,x1) => { x0.pointerEvents = x1 },
      hQ: x0 => x0.buffered,
      hR: x0 => x0.sampleRate,
      hS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      i: (l, r) => l === r,
      iB: o => o instanceof Int16Array,
      iC: (x0,x1) => x0.test(x1),
      iD: x0 => x0.body,
      iE: x0 => x0.offsetTop,
      iF: x0 => x0.viewConstraints,
      iG: x0 => x0.convertToBlob(),
      iH: (a, s, e) => a.slice(s, e),
      iI: x0 => x0.type,
      iJ: x0 => x0.sender,
      iK: x0 => x0.height,
      iL: x0 => x0.name,
      iM: x0 => x0.height,
      iN: x0 => x0.status,
      iO: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      iP: (x0,x1) => { x0.transform = x1 },
      iQ: (x0,x1) => { x0.width = x1 },
      iR: x0 => ({sampleRate: x0}),
      iS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      j: x0 => x0.random(),
      jB: Function.prototype.call.bind(DataView.prototype.getInt16),
      jC: x0 => x0.userAgent,
      jD: x0 => x0.visibilityState,
      jE: x0 => x0.scrollLeft,
      jF: x0 => x0.hostElement,
      jG: (x0,x1,x2) => new ImageData(x0,x1,x2),
      jH: x0 => x0.getRegistration(),
      jI: x0 => x0.sdp,
      jJ: x0 => x0.stop(),
      jK: x0 => x0.width,
      jL: x0 => x0.statusText,
      jM: x0 => x0.width,
      jN: x0 => x0.response,
      jO: x0 => x0.keyCode,
      jP: (x0,x1) => x0.appendChild(x1),
      jQ: (x0,x1) => { x0.height = x1 },
      jR: x0 => new AudioContext(x0),
      jS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      k: o => o,
      kB: o => o instanceof Uint8ClampedArray,
      kC: x0 => x0.navigator,
      kD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      kE: x0 => x0.offsetLeft,
      kF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kG: (x0,x1) => x0.getContext(x1),
      kH: (x0,x1) => x0.register(x1),
      kI: (x0,x1) => x0.setConfiguration(x1),
      kJ: (x0,x1) => x0.getRandomValues(x1),
      kK: x0 => x0.channelCount,
      kL: x0 => x0.url,
      kM: (x0,x1) => x0.getContext(x1),
      kN: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      kO: (x0,x1) => x0.scrollIntoView(x1),
      kP: x0 => x0.document,
      kQ: (x0,x1) => { x0.border = x1 },
      kR: x0 => x0.state,
      kS: (x0,x1) => { x0.ondragleave = x1 },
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
      lG: (x0,x1) => new OffscreenCanvas(x0,x1),
      lH: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lI: x0 => x0.bufferedAmountLowThreshold,
      lJ: () => globalThis.crypto,
      lK: x0 => x0.latency,
      lL: x0 => x0.status,
      lM: (x0,x1) => { x0.height = x1 },
      lN: (x0,x1) => { x0.responseType = x1 },
      lO: x0 => x0.multiViewEnabled,
      lP: (x0,x1,x2) => x0.setAttribute(x1,x2),
      lQ: (x0,x1) => { x0.volume = x1 },
      lR: x0 => x0.pause(),
      lS: x0 => x0.clientY,
      m: () => globalThis.Math,
      mB: Function.prototype.call.bind(DataView.prototype.setInt32),
      mC: Object.is,
      mD: x0 => new Intl.Locale(x0),
      mE: x0 => x0.offsetY,
      mF: () => typeof dartUseDateNowForTicks !== "undefined",
      mG: x0 => x0.allocationSize(),
      mH: (x0,x1) => { x0.onmessage = x1 },
      mI: x0 => x0.bufferedAmount,
      mJ: l => new DataView(new ArrayBuffer(l)),
      mK: x0 => x0.noiseSuppression,
      mL: x0 => x0.getReader(),
      mM: (x0,x1) => { x0.width = x1 },
      mN: () => new XMLHttpRequest(),
      mO: (x0,x1) => x0.replaceWith(x1),
      mP: x0 => x0.message,
      mQ: (x0,x1) => { x0.playbackRate = x1 },
      mR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      mS: x0 => x0.clientX,
      n: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      nB: Function.prototype.call.bind(DataView.prototype.setUint32),
      nC: x0 => x0.vendor,
      nD: x0 => x0.region,
      nE: x0 => x0.offsetX,
      nF: () => Date.now(),
      nG: (x0,x1) => x0.copyTo(x1),
      nH: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      nI: (x0,x1) => { x0.bufferedAmountLowThreshold = x1 },
      nJ: (a, i) => a.splice(i, 1),
      nK: x0 => x0.autoGainControl,
      nL: x0 => x0.read(),
      nM: x0 => x0.videoHeight,
      nN: () => new FileReader(),
      nO: (x0,x1) => { x0.className = x1 },
      nP: x0 => x0.code,
      nQ: x0 => x0.pause(),
      nR: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      nS: (x0,x1) => { x0.ondragover = x1 },
      o: b => !!b,
      oB: Function.prototype.call.bind(DataView.prototype.setInt16),
      oC: (x0,x1) => x0.createTextNode(x1),
      oD: x0 => x0.script,
      oE: (o, p, r) => o.replace(p, () => r),
      oF: () => 1000 * performance.now(),
      oG: (x0,x1) => { x0.height = x1 },
      oH: () => Date.now(),
      oI: (x0,x1,x2,x3) => ({ordered: x0,protocol: x1,negotiated: x2,id: x3}),
      oJ: (x0,x1) => x0.getElementById(x1),
      oK: x0 => x0.echoCancellation,
      oL: x0 => x0.value,
      oM: x0 => x0.videoWidth,
      oN: (x0,x1) => x0.readAsArrayBuffer(x1),
      oO: (x0,x1) => { x0.tabIndex = x1 },
      oP: x0 => x0.error,
      oQ: x0 => x0.message,
      oR: x0 => x0.destination,
      oS: (x0,x1) => { x0.ondragenter = x1 },
      p: () => globalThis.document,
      pB: Function.prototype.call.bind(DataView.prototype.setUint16),
      pC: (x0,x1) => { x0.id = x1 },
      pD: x0 => x0.language,
      pE: (o, p, r) => o.replaceAll(p, () => r),
      pF: (x0,x1) => x0.requestAnimationFrame(x1),
      pG: (x0,x1) => { x0.width = x1 },
      pH: (handle) => clearInterval(handle),
      pI: (x0,x1,x2) => x0.createDataChannel(x1,x2),
      pJ: (x0,x1) => x0.setSinkId(x1),
      pK: x0 => x0.sampleSize,
      pL: x0 => x0.done,
      pM: (x0,x1) => { x0.currentTime = x1 },
      pN: x0 => x0.result,
      pO: (x0,x1) => { x0.action = x1 },
      pP: (x0,x1) => { x0.controls = x1 },
      pQ: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      pR: (x0,x1) => { x0.onmessage = x1 },
      pS: (x0,x1) => { x0.ondrop = x1 },
      q: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qB: Function.prototype.call.bind(DataView.prototype.setUint8),
      qC: (x0,x1) => { x0.nonce = x1 },
      qD: x0 => x0.languages,
      qE: x0 => x0.deltaMode,
      qF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qG: (x0,x1) => x0.toDataURL(x1),
      qH: (x0,x1) => x0.send(x1),
      qI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qJ: () => new MediaStream(),
      qK: x0 => x0.sampleRate,
      qL: x0 => x0.cancel(),
      qM: x0 => x0.duration,
      qN: x0 => x0.click(),
      qO: (x0,x1) => { x0.method = x1 },
      qP: x0 => x0.hasChildNodes(),
      qQ: (x0,x1) => x0.getItem(x1),
      qR: x0 => x0.port,
      qS: x0 => x0.webkitGetAsEntry(),
      r: (x0,x1) => x0.focus(x1),
      rB: Function.prototype.call.bind(DataView.prototype.setInt8),
      rC: x0 => x0.nonce,
      rD: (x0,x1) => x0.observe(x1),
      rE: x0 => x0.deltaY,
      rF: x0 => x0.now(),
      rG: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      rH: x0 => x0.getStats(),
      rI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      rJ: (x0,x1) => x0.addTrack(x1),
      rK: x0 => x0.getStats(),
      rL: x0 => x0.body,
      rM: (x0,x1) => { x0.src = x1 },
      rN: (x0,x1) => { x0.download = x1 },
      rO: (x0,x1) => { x0.noValidate = x1 },
      rP: (x0,x1) => { x0.objectFit = x1 },
      rQ: x0 => x0.localStorage,
      rR: x0 => new Blob(x0),
      rS: x0 => x0.createReader(),
      s: () => ({}),
      sB: Function.prototype.call.bind(DataView.prototype.getInt8),
      sC: () => globalThis.window.flutterConfiguration,
      sD: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sE: x0 => x0.deltaX,
      sF: x0 => x0.performance,
      sG: (x0,x1,x2,x3,x4,x5,x6,x7,x8,x9) => x0.drawImage(x1,x2,x3,x4,x5,x6,x7,x8,x9),
      sH: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      sJ: x0 => x0.play(),
      sK: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sL: x0 => x0.headers,
      sM: (x0,x1) => { x0.preload = x1 },
      sN: (x0,x1) => { x0.href = x1 },
      sO: x0 => x0.click(),
      sP: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      sQ: (x0,x1) => x0.key(x1),
      sR: (x0,x1) => x0.addModule(x1),
      sS: () => new Blob(),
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
      tG: (x0,x1) => x0.getContext(x1),
      tH: x0 => x0.connectionState,
      tI: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tJ: (x0,x1) => { x0.srcObject = x1 },
      tK: x0 => x0.label,
      tL: x0 => x0.signal,
      tM: (x0,x1) => { x0.playsInline = x1 },
      tN: x0 => new ClipboardItem(x0),
      tO: (x0,x1) => x0.getElementsByClassName(x1),
      tP: (x0,x1) => x0.requestVideoFrameCallback(x1),
      tQ: x0 => x0.length,
      tR: x0 => ({parameterData: x0}),
      tS: (x0,x1,x2,x3) => x0.slice(x1,x2,x3),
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
      uG: x0 => x0.document,
      uH: x0 => x0.iceConnectionState,
      uI: (x0,x1) => { x0.onbufferedamountlow = x1 },
      uJ: (x0,x1) => { x0.autoplay = x1 },
      uK: x0 => x0.kind,
      uL: x0 => x0.debugSkipFontRetryDelay,
      uM: (x0,x1) => { x0.muted = x1 },
      uN: (x0,x1) => x0.write(x1),
      uO: (x0,x1) => x0.dispatchEvent(x1),
      uP: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      uQ: (x0,x1,x2) => x0.setItem(x1,x2),
      uR: (x0,x1,x2) => new AudioWorkletNode(x0,x1,x2),
      uS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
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
      vG: x0 => x0.displayHeight,
      vH: x0 => x0.userAgent,
      vI: (x0,x1) => { x0.onmessage = x1 },
      vJ: (x0,x1) => { x0.id = x1 },
      vK: x0 => x0.groupId,
      vL: x0 => x0.status,
      vM: (x0,x1) => x0.fetch(x1),
      vN: x0 => x0.clipboard,
      vO: (x0,x1) => x0.createEvent(x1),
      vP: (x0,x1) => x0.requestAnimationFrame(x1),
      vQ: (x0,x1) => x0.removeItem(x1),
      vR: x0 => x0.audioWorklet,
      vS: (x0,x1) => x0.file(x1),
      w: x0 => new Int8Array(x0),
      wB: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      wC: x0 => x0.visualViewport,
      wD: (x0,x1) => x0.getComputedStyle(x1),
      wE: x0 => x0.right,
      wF: (map, o) => map.get(o),
      wG: x0 => x0.format,
      wH: x0 => new WebSocket(x0),
      wI: x0 => x0.arrayBuffer(),
      wJ: (x0,x1) => { x0.enabled = x1 },
      wK: x0 => x0.deviceId,
      wL: x0 => x0.arrayBuffer(),
      wM: x0 => x0.arrayBuffer(),
      wN: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      wO: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      wP: (x0,x1,x2,x3) => x0.call(x1,x2,x3),
      wQ: x0 => ({name: x0}),
      wR: x0 => x0.suspend(),
      wS: x0 => x0.fullPath,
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
      xG: x0 => x0.height,
      xH: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      xI: (x0,x1) => { x0.onopen = x1 },
      xJ: x0 => x0.getStats(),
      xK: x0 => x0.enumerateDevices(),
      xL: (x0,x1) => x0.fetch(x1),
      xM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      xN: x0 => x0.history,
      xO: x0 => x0.readText(),
      xP: x0 => x0.currentTime,
      xQ: (x0,x1) => x0.query(x1),
      xR: (x0,x1) => x0.getFloatTimeDomainData(x1),
      xS: x0 => x0.name,
      y: x0 => new Uint8Array(x0),
      yB: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      yC: x0 => x0.height,
      yD: x0 => x0.computedStyleMap(),
      yE: x0 => x0.clientX,
      yF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      yG: (x0,x1,x2,x3,x4) => x0.getImageData(x1,x2,x3,x4),
      yH: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      yI: (x0,x1) => { x0.onclose = x1 },
      yJ: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      yK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      yL: x0 => x0.fontFallbackBaseUrl,
      yM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      yN: x0 => x0.search,
      yO: x0 => x0.clipboard,
      yP: x0 => x0.readyState,
      yQ: x0 => ({audio: x0}),
      yR: x0 => x0.fftSize,
      yS: (a, l) => a.length = l,
      z: x0 => new Uint8ClampedArray(x0),
      zB: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      zC: x0 => x0.width,
      zD: (x0,x1) => x0.get(x1),
      zE: x0 => x0.changedTouches,
      zF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      zG: x0 => x0.data,
      zH: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      zI: (x0,x1) => { x0.maxPacketLifeTime = x1 },
      zJ: (x0,x1) => x0.replaceTrack(x1),
      zK: (x0,x1) => { x0.ondevicechange = x1 },
      zL: (x0,x1,x2) => x0.slice(x1,x2),
      zM: x0 => ({capture: x0}),
      zN: x0 => x0.location,
      zO: (x0,x1) => x0.writeText(x1),
      zP: (x0,x1) => { x0.height = x1 },
      zQ: (o,s,v) => o[s] = v,
      zR: x0 => x0.geolocation,
      zS: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),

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

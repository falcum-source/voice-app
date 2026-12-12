// Streams in the browser version are played in H.264, never H.265.
// A screen shared in H.265 from the Windows app goes out with an H.264 copy for anyone who can't play H.265. Recent
// Chrome and Edge say they can play H.265 (when the graphics card can), so LiveKit sent them the H.265 one, and it
// stayed black. Here the browser's answer to the server leaves H.265 out, so it gets the H.264 copy (played on the
// graphics card too). The website never sends H.265 itself.
(() => {
  const Pc = window.RTCPeerConnection;
  if (!Pc || !Pc.prototype.createAnswer) return;

  // The SDP without H.265 (and its resend codec) in each video section; a section left with no codec stays as it was.
  function withoutH265(sdp) {
    const eol = sdp.includes('\r\n') ? '\r\n' : '\n';
    const lines = sdp.split(eol);
    const out = [];
    let section = [];
    const flush = () => { out.push(...cleanSection(section)); section = []; };
    for (const line of lines) {
      if (line.startsWith('m=')) flush();
      section.push(line);
    }
    flush();
    return out.join(eol);
  }

  function cleanSection(lines) {
    if (!lines.length || !lines[0].startsWith('m=video')) return lines;
    const drop = new Set();
    for (const line of lines) {
      const m = /^a=rtpmap:(\d+) (H265|HEVC)\//i.exec(line);
      if (m) drop.add(m[1]);
    }
    if (!drop.size) return lines;
    for (const line of lines) {
      const m = /^a=fmtp:(\d+) .*\bapt=(\d+)/.exec(line);
      if (m && drop.has(m[2])) drop.add(m[1]);
    }
    const parts = lines[0].split(' ');
    const kept = parts.slice(3).filter((pt) => !drop.has(pt));
    if (!kept.length) return lines;
    const first = [...parts.slice(0, 3), ...kept].join(' ');
    return [first, ...lines.slice(1).filter((line) => {
      const m = /^a=(?:rtpmap|fmtp|rtcp-fb):(\d+)[ \s]/.exec(line);
      return !(m && drop.has(m[1]));
    })];
  }

  const createAnswer = Pc.prototype.createAnswer;
  Pc.prototype.createAnswer = function (...args) {
    // The old callback form is left as it is.
    if (typeof args[0] === 'function') return createAnswer.apply(this, args);
    return createAnswer.apply(this, args).then((answer) => {
      if (!answer || !answer.sdp) return answer;
      const sdp = withoutH265(answer.sdp);
      if (sdp === answer.sdp) return answer;
      return window.RTCSessionDescription
        ? new RTCSessionDescription({ type: answer.type, sdp })
        : { type: answer.type, sdp };
    });
  };

  window.destinovaWithoutH265 = withoutH265; // for checking it by hand in the console
})();

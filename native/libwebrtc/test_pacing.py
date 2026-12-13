"""Run with python test_pacing.py PATH_TO_PATCHED_LIBWEBRTC on Linux with g++.
Test the generated C++ methods using a fake Media Foundation event source.
"""
from pathlib import Path
import subprocess
import sys
import tempfile


def run_encoder(source, name):
    def between(left, right):
        start = source.index(left) + len(left)
        return source[start:source.index(right, start)]

    pump = between(f'HRESULT {name}::EncodeAsync(const VideoFrame& frame) {{', '\n}')
    rates = between('  // Some drivers start a new GOP', '\n}')
    flush = between('  if (deferred_bps_', ';')
    code = r"""
#include <cassert>
#include <cstdint>
using HRESULT = int;
constexpr int MF_E_NO_EVENTS_AVAILABLE=-1, MF_E_NOTACCEPTING=-2, E_FAIL=-3, S_OK=0;
constexpr int kMaxEventsPerEncode=256;
bool FAILED(int v) { return v < 0; }
int64_t clock_ms=0;
namespace webrtc { int64_t TimeMillis() { return clock_ms; } }
struct Encoder {
  int pending_input_requests_=0, last=-1, events=0, writes=0;
  int64_t blocked_since_ms_=-1, last_rate_ms_=-1;
  uint32_t target_bitrate_bps_=1000, deferred_bps_=0;
  int PumpEvent(bool wait) {
    assert(!wait);
    if (!events) return MF_E_NO_EVENTS_AVAILABLE;
    if (--events == 0) ++pending_input_requests_;
    return S_OK;
  }
  int ProcessInput(int frame) { last=frame; return S_OK; }
  int encode(int frame) { @PUMP@
  }
  void rate(uint32_t bps) { //@RATE@
  }
  void tick() { if (deferred_bps_@FLUSH@; }
  void ApplyRate(uint32_t bps) {
    ++writes;
    deferred_bps_=0;
    target_bitrate_bps_=bps;
    last_rate_ms_=clock_ms;
  }
};
int main() {
  Encoder e;
  assert(e.encode(1)==MF_E_NOTACCEPTING && e.last==-1);
  e.events=3;
  clock_ms=20;
  assert(e.encode(2)==S_OK && e.last==2);
  clock_ms=2500;
  assert(e.encode(3)==MF_E_NOTACCEPTING);
  clock_ms+=2000;
  assert(e.encode(4)==E_FAIL);
  e.rate(1000);
  assert(!e.writes);
  e.rate(800);
  e.rate(830);
  clock_ms+=499;
  e.tick();
  assert(e.writes==1 && e.target_bitrate_bps_==800);
  ++clock_ms;
  e.tick();
  assert(e.writes==2 && e.target_bitrate_bps_==830);
  e.rate(840);
  e.rate(600);
  clock_ms+=501;
  e.tick();
  assert(e.writes==3 && e.target_bitrate_bps_==600);
}
"""
    code = code.replace('@PUMP@', pump).replace('@RATE@', rates).replace('@FLUSH@', flush)
    with tempfile.TemporaryDirectory() as d:
        binary = Path(d) / 'test'
        subprocess.run(['g++', '-std=c++17', '-Wall', '-Werror', '-x', 'c++', '-', '-o', binary],
                       input=code, text=True, check=True)
        subprocess.run([binary], check=True)
    print(name, 'passed')


if __name__ == '__main__':
    for codec in ('av1', 'h265'):
        path = Path(sys.argv[1]) / 'src' / 'win' / f'wmf_{codec}_encoder.cc'
        run_encoder(path.read_text(encoding='utf-8'), f'Wmf{codec.capitalize()}Encoder')

#include "../src/radeon_hevc.h"

#include <cassert>

int main() {
  std::vector<uint8_t> vps, sps, pps;
  auto scan = [&](const std::vector<uint8_t>& bytes) {
    return destinova::ScanHevc(bytes.data(), bytes.size(), vps, sps, pps);
  };
  assert(!scan({}).key);
  assert(!scan({0, 0, 1}).key);
  auto units = scan({0,0,0,1,64,1,9, 0,0,1,66,1,8, 0,0,0,1,68,1,7});
  assert(!units.key && units.vps && units.sps && units.pps);
  assert(vps == std::vector<uint8_t>({64,1,9}));
  assert(sps == std::vector<uint8_t>({66,1,8}));
  assert(pps == std::vector<uint8_t>({68,1,7}));
  for (int kind = 0; kind < 64; ++kind) {
    auto picture = scan({0,0,1,static_cast<uint8_t>(kind << 1),1});
    assert(picture.key == (kind >= 16 && kind <= 23));
  }
  units = scan({0,0,1,64,1,5,0,0,3,1, 0,0,0,1,38,1});
  assert(units.vps && units.key && !units.sps && !units.pps);
  assert(vps == std::vector<uint8_t>({64,1,5,0,0,3,1}));
  assert(!scan({0,0,1,2,1,0,0,3,1,38,1}).key);
  assert(vps.size() == 7);
}

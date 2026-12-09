import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Middle is the standard settings', () {
    final chain = const MicProcessing().chain;
    expect(chain['eqLow'], MicProcessing.defaultEqLow);
    expect(chain['levelTarget'], -20.0);
    expect(chain['compRatio'], 3.0);
  });

  test('a ready-made strength is used, and Custom keeps your own settings', () {
    const own = MicProcessing(eqLow: 5, compRatio: 8, levelMax: 3);
    final hard = own.copyWith(eqProfile: EffectProfile.hard, compProfile: EffectProfile.hard).chain;
    expect(hard['eqLow'], -4.0);
    expect(hard['compRatio'], 5.0);
    final custom = own.copyWith(
      eqProfile: EffectProfile.custom,
      compProfile: EffectProfile.custom,
      autoGainProfile: EffectProfile.custom,
    ).chain;
    expect(custom['eqLow'], 5.0);
    expect(custom['compRatio'], 8.0);
    expect(custom['levelMax'], 3.0);
  });

  test('unknown saved names fall back to Middle', () {
    expect(EffectProfile.parse('loud'), EffectProfile.middle);
    expect(EffectProfile.parse('custom'), EffectProfile.custom);
  });
}

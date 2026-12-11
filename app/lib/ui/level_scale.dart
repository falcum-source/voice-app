/// A volume slider's scale that reaches a high maximum (500%) while keeping small steps up to 100%: steps of [lowStep]
/// from [min] to 100% (1), then steps of [highStep] up to [max]. The slider itself runs from 0 to [divisions].
class LevelScale {
  const LevelScale({this.min = 0, required this.max, this.lowStep = .01, this.highStep = .05});

  final double min;
  final double max;
  final double lowStep;
  final double highStep;

  int get _lowSteps => min >= 1 ? 0 : ((1 - min) / lowStep).round();
  int get _highSteps => max <= 1 ? 0 : ((max - (min > 1 ? min : 1)) / highStep).round();
  double get _highStart => min > 1 ? min : 1;

  int get divisions => _lowSteps + _highSteps;

  /// Where [value] is on the slider.
  double position(double value) {
    final v = value.clamp(min, max);
    final at = v <= _highStart ? (v - min) / lowStep : _lowSteps + (v - _highStart) / highStep;
    return at.clamp(0.0, divisions.toDouble());
  }

  /// The value at [position] on the slider.
  double value(double position) {
    final step = position.round();
    final v = step <= _lowSteps ? min + step * lowStep : _highStart + (step - _lowSteps) * highStep;
    // To a whole percent: 3.05, not 3.0500000000000003.
    return ((v * 100).round() / 100).clamp(min, max);
  }
}

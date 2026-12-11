import 'package:destinova/ui/window_active.dart';
import 'package:flutter_test/flutter_test.dart';

// What the performance report calls whatever asked for a frame (FrameAsks), from a release build's stack trace.
void main() {
  test('a setState is named after the app code that called it', () {
    final trace = StackTrace.fromString('''
#0      PacedBinding.scheduleFrame (package:destinova/ui/window_active.dart:380)
#1      SchedulerBinding.ensureVisualUpdate (package:flutter/src/scheduler/binding.dart:880)
#2      WidgetsBinding._handleBuildScheduled (package:flutter/src/widgets/binding.dart:1200)
#3      BuildOwner.scheduleBuildFor (package:flutter/src/widgets/framework.dart:2900)
#4      Element.markNeedsBuild (package:flutter/src/widgets/framework.dart:5300)
#5      State.setState (package:flutter/src/widgets/framework.dart:1200)
#6      _MembersViewState._onSpeaking (package:destinova/ui/members_view.dart:412)
#7      ChangeNotifier.notifyListeners (package:flutter/src/foundation/change_notifier.dart:430)
#8      VoiceController._levels (package:destinova/voice.dart:2100)
#9      _Timer._runTimers (dart:isolate-patch/timer_impl.dart:423)
''');
    expect(
      FrameAsks.nameOf(trace),
      'setState from _MembersViewState._onSpeaking (members_view.dart) < VoiceController._levels (voice.dart)',
    );
  });

  test('with none of the app\'s code on the way, the framework\'s first steps', () {
    final trace = StackTrace.fromString('''
#0      PacedBinding.scheduleFrame (package:destinova/ui/window_active.dart:380)
#1      SchedulerBinding.ensureVisualUpdate (package:flutter/src/scheduler/binding.dart:880)
#2      RendererBinding.ensureVisualUpdate (package:flutter/src/rendering/binding.dart:500)
#3      PipelineOwner.requestVisualUpdate (package:flutter/src/rendering/object.dart:1100)
#4      RenderObject.markNeedsPaint (package:flutter/src/rendering/object.dart:3200)
#5      RenderImage.image= (package:flutter/src/rendering/image.dart:90)
#6      _ImageState._handleImageFrame (package:flutter/src/widgets/image.dart:1300)
<asynchronous suspension>
''');
    expect(FrameAsks.nameOf(trace), 'repaint from RenderImage.image= < _ImageState._handleImageFrame');
  });
}

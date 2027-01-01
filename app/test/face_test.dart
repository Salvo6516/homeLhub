import 'package:flutter_test/flutter_test.dart';
import 'package:homelhub/devices.dart';
import 'package:homelhub/ui/face.dart';
import 'package:homelhub/ui/fields.dart';
import 'package:homelhub/vitals.dart';
import 'package:material_ui/material_ui.dart';

Map<String, dynamic> stats({num cpu = 10, num? temp, num? battery, bool plugged = false}) => {
      'cpu': {'usage_percent': cpu, 'temperature_c': ?temp},
      if (battery != null) 'battery': {'percent': battery, 'plugged': plugged},
    };

void main() {
  final device = Device(id: 'a', name: 'pc', host: 'h', token: 't');

  /// Five equal readings, as after a quarter of a minute.
  DeviceState after(Map<String, dynamic> s, {Map<String, dynamic>? media, int times = 5}) {
    final state = DeviceState()
      ..status = Status.online
      ..stats = s
      ..media = media;
    for (var i = 0; i < times; i++) {
      state.watch.online(Vitals(s));
    }
    return state;
  }

  Map<String, dynamic> media(String? kind, [String state = 'playing']) => {'available': true, 'state': state, 'kind': kind};
  Mood mood(DeviceState s) => moodOf(device, s);

  test('the most urgent situation wins', () {
    final song = media('music'), film = media('video');
    expect(mood(after(stats(cpu: 95, temp: 95, battery: 5), media: film)), Mood.hot);
    expect(mood(after(stats(cpu: 95, temp: 60, battery: 5), media: film)), Mood.strained);
    expect(mood(after(stats(battery: 12), media: film)), Mood.weak);
    expect(mood(after(stats(battery: 20), media: film)), Mood.video);
    expect(mood(after(stats(battery: 20), media: song)), Mood.music);
    expect(mood(after(stats(battery: 20), media: media('video', 'paused'))), Mood.sleepy);
    expect(mood(after(stats(battery: 25))), Mood.sleepy);
    expect(mood(after(stats(battery: 26))), Mood.awake);
    expect(mood(after(stats(battery: 5, plugged: true))), Mood.awake);
    expect(mood(after(stats())), Mood.awake);
  });

  test('music or video: an older agent does not say, and it stays music', () {
    expect(mood(after(stats(), media: media(null))), Mood.music);
  });

  test('without an answer or without measures', () {
    final off = DeviceState()..status = Status.offline;
    expect(mood(off), Mood.asleep);
    expect(moodOf(Device(id: 'a', name: 'pc', host: 'h', token: 't', enabled: false), after(stats())), Mood.asleep);
    expect(mood(DeviceState()..status = Status.pending), Mood.waiting);
    expect(mood(DeviceState()..status = Status.auth), Mood.unsure);
    expect(mood(DeviceState()..status = Status.online..media = media('video')), Mood.video);
  });

  test('a spike is not enough, and it calms down when the value really drops', () {
    final w = Watch();
    void read(num t, int times) {
      for (var i = 0; i < times; i++) {
        w.online(Vitals(stats(temp: t)));
      }
    }

    read(95, 4);
    expect(w.hot, isFalse);
    read(95, 1);
    expect(w.hot, isTrue);
    read(87, 3);
    expect(w.hot, isTrue);
    read(84, 1);
    expect(w.hot, isFalse);
  });

  test('charging shows when you plug the cable in, not if it was already there', () {
    final always = after(stats(battery: 60, plugged: true));
    expect(mood(always), Mood.awake);
    final now = after(stats(battery: 60));
    now.stats = stats(battery: 60, plugged: true);
    now.watch.online(now.vitals);
    expect(mood(now), Mood.charging);
    now.stats = stats(battery: 60);
    now.watch.online(now.vitals);
    expect(mood(now), Mood.awake);
  });

  test('surprise: a new notification, or coming back', () {
    final s = after(stats(cpu: 95));
    s.watch.notifications(2);
    expect(mood(s), Mood.strained);
    s.watch.notifications(3);
    expect(mood(s), Mood.surprise);
    final back = after(stats());
    back.watch
      ..offline(known: true)
      ..offline(known: true)
      ..online(back.vitals);
    expect(mood(back), Mood.surprise);
  });

  testWidgets('all of them draw at any moment, and stay still between gestures', (t) async {
    for (final size in [24.0, 104.0]) {
      await t.pumpWidget(MaterialApp(
          home: Wrap(children: [for (final m in Mood.values) Face(m, size: size, color: const Color(0xFF000000))])));
      for (var i = 0; i < 260; i++) {
        await t.pump(const Duration(milliseconds: 50)); // thirteen seconds: even the rarest gestures
      }
      expect(t.takeException(), isNull);
    }
    await t.pumpWidget(const MaterialApp(home: Face(Mood.awake, size: 40)));
    await t.pump(const Duration(milliseconds: 1500)); // after the initial wait
    await t.pump(const Duration(milliseconds: 400)); // and the first blink
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('laughs if you tap it, then is back as it was; without animations too', (t) async {
    for (final calm in [false, true]) {
      await t.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(disableAnimations: calm),
              child: const Center(child: Face(Mood.asleep, size: 60, ticklish: true)))));
      double width() => t.getSize(find.byType(Face)).width;
      final before = width();
      await t.tap(find.byType(Face));
      await t.pump();
      expect(width(), lessThan(before)); // while laughing it has no z next to it
      await t.pump(const Duration(milliseconds: 1000));
      await t.pump(const Duration(milliseconds: 1000));
      await t.pump();
      expect(width(), before);
      await t.pumpWidget(const SizedBox());
    }
  });
}

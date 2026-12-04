import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pc_power_mobile/features/remote_desktop/domain/desktop.dart';
import 'package:pc_power_mobile/features/remote_desktop/presentation/desktop_page.dart';
import 'package:pc_power_mobile/features/remote_desktop/presentation/desktop_viewport.dart';
import 'package:pc_power_mobile/features/remote_desktop/presentation/keyboard_relay.dart';
import 'package:pc_power_ui/pc_power_ui.dart';

void main() {
  const sizes = [Size(360, 780), Size(780, 360)];
  for (final (size, mode) in [
    for (final size in sizes)
      for (final mode in [ThemeMode.light, ThemeMode.dark]) (size, mode),
  ]) {
    testWidgets(
      'Compact quality controls at ${size.width}×${size.height} with ${mode.name} theme',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final transport = _ViewerTransport();
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: PcPowerTheme.light,
              darkTheme: PcPowerTheme.dark,
              themeMode: mode,
              home: DesktopPage(args: DesktopRouteArgs('Test PC', transport)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Turn on PC audio'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Mute PC audio'), findsOneWidget);
        await tester.tap(find.byTooltip('Mute PC audio'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Turn on PC audio'), findsOneWidget);

        final screen = find.byTooltip('Choose screen');
        expect(screen, findsOneWidget);
        if (size.width > size.height) {
          expect(tester.getTopLeft(screen).dx, lessThan(52));
          expect(find.byTooltip('End control'), findsOneWidget);
        } else {
          expect(tester.getTopLeft(screen).dy, lessThan(90));
        }
        await tester.ensureVisible(find.byIcon(Icons.high_quality_outlined));
        await tester.tap(find.byIcon(Icons.high_quality_outlined));
        await tester.pumpAndSettle();
        await tester.tap(
          find.ancestor(
            of: find.text('Sharp (up to 1080p)'),
            matching: find.byType(CheckedPopupMenuItem<StreamQuality>),
          ),
        );
        await tester.pumpAndSettle();
        expect(transport.selected, StreamQuality.sharp);
        expect(tester.takeException(), isNull);
      },
    );
  }

  const fit = ViewportGeometry(
    viewport: Size(400, 800),
    source: Size(1920, 1080),
  );

  test('letterbox touches stay outside the Windows image', () {
    expect(fit.point(const Offset(200, 400)), (x: .5, y: .5));
    expect(fit.point(const Offset(200, 100)), isNull);
    expect(fit.point(Offset(fit.image.right, fit.image.bottom), clamp: true), (
      x: 1.0,
      y: 1.0,
    ));
  });

  test(
    'pinch keeps the focused source point under the fingers and clamps zoom',
    () {
      const initial = Offset(240, 410);
      const current = Offset(210, 405);
      final target = fit.point(initial)!;
      final zoomed = fit.pinch(initial, current, 4);
      final actual = zoomed.point(current)!;
      expect(actual.x, closeTo(target.x, .001));
      expect(actual.y, closeTo(target.y, .001));
      expect(zoomed.pinch(current, current, 20).zoom, 5);
      expect(zoomed.pinch(current, current, .5).image, fit.image);
    },
  );

  test(
    'committed edits preserve Arabic and count joined emoji as one deletion',
    () {
      const emoji = '👩🏽‍💻';
      expect(committedEdit('مرحبا', 'مرحبا يا'), (
        backspaces: 0,
        insert: ' يا',
      ));
      expect(committedEdit('مرحبا$emoji', 'مرحبا'), (
        backspaces: 1,
        insert: '',
      ));
      expect(committedEdit('desk', 'desktop'), (backspaces: 0, insert: 'top'));
    },
  );
}

class _ViewerTransport
    implements RemoteDesktopTransport, DesktopAudioTransport {
  final _events = StreamController<DesktopEvent>();
  StreamQuality? selected;

  @override
  final ValueNotifier<DesktopAudioState> audioState = ValueNotifier(DesktopAudioState.off);

  @override
  void toggleAudio() {
    audioState.value = audioState.value == DesktopAudioState.off
        ? DesktopAudioState.playing
        : DesktopAudioState.off;
  }

  @override
  Stream<DesktopEvent> get updates => _events.stream;

  @override
  void start() => _events.add(
    const DesktopSelection(
      [
        DesktopDisplay(
          id: 'primary',
          label: 'Screen 1',
          width: 1920,
          height: 1080,
          primary: true,
        ),
      ],
      'primary',
      1,
      null,
      quality: StreamQuality.balanced,
    ),
  );

  @override
  void setQuality(StreamQuality quality) => selected = quality;

  @override
  void close() => unawaited(_events.close());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

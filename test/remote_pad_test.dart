import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:noemt_remote/i18n/strings.dart';
import 'package:noemt_remote/theme.dart';
import 'package:noemt_remote/ui/remote_pad.dart';

Widget _host(Widget child) => MaterialApp(
  theme: NoemtTheme.light(),
  home: Scaffold(body: child),
);

void main() {
  setUp(() => L.setLanguage('en'));

  group('Touchpad', () {
    late List<String> sent;
    late ScrollController scroll;

    Future<void> pumpPad(WidgetTester tester, {bool enabled = true}) async {
      sent = [];
      scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        _host(
          ListView(
            controller: scroll,
            children: [
              Touchpad(
                enabled: enabled,
                height: 300,
                send: (a, v) async {
                  sent.add('$a:$v');
                  return true;
                },
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      );
    }

    testWidgets('vertical swipe sends arrow steps and does not scroll the page', (tester) async {
      await pumpPad(tester);
      await tester.drag(find.byKey(const Key('touchpad')), const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(sent, ['key:down', 'key:down', 'key:down']);
      expect(scroll.offset, 0);
    });

    testWidgets('tap sends OK exactly once', (tester) async {
      await pumpPad(tester);
      await tester.tap(find.byKey(const Key('touchpad')));
      await tester.pumpAndSettle();
      expect(sent, ['key:ok']);
    });

    testWidgets('long-press sends Back and no OK', (tester) async {
      await pumpPad(tester);
      await tester.longPress(find.byKey(const Key('touchpad')));
      await tester.pumpAndSettle();
      expect(sent, ['key:back']);
    });

    testWidgets('disabled pad sends nothing', (tester) async {
      await pumpPad(tester, enabled: false);
      await tester.tap(find.byKey(const Key('touchpad')));
      await tester.drag(find.byKey(const Key('touchpad')), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
    });
  });

  group('HoldRepeatButton', () {
    testWidgets('a tap fires once; holding repeats until release', (tester) async {
      var fired = 0;
      await tester.pumpWidget(
        _host(
          Center(
            child: HoldRepeatButton(
              key: const Key('vol'),
              icon: Icons.volume_up_rounded,
              label: 'Volume up',
              onFire: () => fired++,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('vol')));
      await tester.pumpAndSettle();
      expect(fired, 1);

      fired = 0;
      final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('vol'))));
      await tester.pump(const Duration(milliseconds: 150)); // tap-down after the press timeout
      expect(fired, 1);
      await tester.pump(kHoldRepeatDelay);
      await tester.pump(kHoldRepeatEvery * 3);
      expect(fired, greaterThanOrEqualTo(3));
      await g.up();
      final afterRelease = fired;
      await tester.pump(const Duration(seconds: 1));
      expect(fired, afterRelease);
    });

    testWidgets('non-repeating keys fire once even when held', (tester) async {
      var fired = 0;
      await tester.pumpWidget(
        _host(
          Center(
            child: HoldRepeatButton(
              key: const Key('home'),
              icon: Icons.home_rounded,
              label: 'Home',
              repeat: false,
              onFire: () => fired++,
            ),
          ),
        ),
      );
      final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('home'))));
      await tester.pump(const Duration(seconds: 2));
      await g.up();
      await tester.pumpAndSettle();
      expect(fired, 1);
    });

    testWidgets('exposes its label to screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(Center(child: HoldRepeatButton(icon: Icons.home_rounded, label: 'Home', onFire: () {}))),
      );
      expect(find.bySemanticsLabel('Home'), findsOneWidget);
      handle.dispose();
    });
  });

  testWidgets('PowerButton needs a second tap and shows the confirm hint', (tester) async {
    var powered = 0;
    await tester.pumpWidget(_host(Center(child: PowerButton(onPower: () => powered++))));
    await tester.tap(find.byKey(const Key('power-button')));
    await tester.pump();
    expect(powered, 0);
    expect(find.text(L.t('power_confirm')), findsWidgets);

    await tester.tap(find.byKey(const Key('power-button')));
    await tester.pump();
    expect(powered, 1);

    // The armed state times out.
    await tester.tap(find.byKey(const Key('power-button')));
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const Key('power-button')));
    await tester.pumpAndSettle();
    expect(powered, 1);
  });

  testWidgets('DPad sends arrows and OK', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(
      _host(
        Center(
          child: DPad(
            send: (a, v) async {
              sent.add(v);
              return true;
            },
          ),
        ),
      ),
    );
    for (final k in ['up', 'down', 'left', 'right', 'ok']) {
      await tester.tap(find.byKey(Key('dpad-$k')));
      await tester.pumpAndSettle();
    }
    expect(sent, ['up', 'down', 'left', 'right', 'ok']);
  });
}

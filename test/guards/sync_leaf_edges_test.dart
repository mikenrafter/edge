// The reset gate, the band label and the log writer live in cores. These walks
// keep Bluetooth, storage, compute and everything below them off the old
// lib/sync/ paths, and sync itself off app state, however the route is spelled.
import 'package:flutter_test/flutter_test.dart';

import '../../tool/borders/fast_edges.dart';
import '../../tool/borders/sync_reach.dart';
import '../support/edge_fixture.dart';

void main() {
  late final SyncGraph tree;
  setUpAll(() {
    tree = syncGraph(scanEdges());
  });

  SyncGraph planted(Map<String, String> files) => {
    ...tree,
    for (final MapEntry(key: path, value: targets) in syncGraph(
      edgeFixture(files),
    ).entries)
      path: {...?tree[path], ...targets},
  };

  test('the same sync verdict is used at the command line', () {
    expect(syncViolations(tree).map((v) => v.text), isEmpty);
  });

  group('leaf_backedges_do_not_hide_behind_exports', () {
    test('nothing in the app uses the old reset gate path', () {
      expect([
        for (final MapEntry(key: file, value: targets) in tree.entries)
          if (targets.contains(resetGate)) file,
      ], isEmpty);
    });

    for (final target in [resetGate, pairedDevice, fileLog]) {
      test('no route below sync reaches $target', () {
        expect(tree, contains(target));
        expect(reaching(tree, [target]), isEmpty);
      });
    }

    test('nothing in the app uses the old policy path', () {
      expect([
        for (final MapEntry(key: file, value: targets) in tree.entries)
          if (targets.contains(syncPolicy)) file,
      ], isEmpty);
    });

    test('a wrapper is caught in every spelling', () {
      for (final directive in [
        "import '../sync/file_log.dart';",
        "export '../sync/file_log.dart';",
        "export 'package:openstrap_edge/sync/file_log.dart' show FileLog;",
        "import 'none.dart' if (dart.library.io) '../sync/file_log.dart' as l;",
        "part '../sync/file_log.dart';",
      ]) {
        final found = reaching(
          planted({
            'lib/data/log_port.dart': directive,
            'lib/data/recent_slice.dart': "import 'log_port.dart';",
          }),
          [fileLog],
        );
        expect(
          found['lib/data/recent_slice.dart'],
          'lib/data/recent_slice.dart > lib/data/log_port.dart > $fileLog',
          reason: directive,
        );
      }
    });

    test('the coach detour from compute is caught', () {
      final found = reaching(
        planted({
          'lib/coach/coach_chatgpt.dart': "import '../sync/reset_gate.dart';",
        }),
        [resetGate],
      );
      expect(
        found['lib/compute/derivation_engine.dart'],
        endsWith('> lib/coach/coach_chatgpt.dart > $resetGate'),
      );
    });

    test('only the iOS restore file may start a headless sync from ble', () {
      final found = reaching(
        planted({
          'lib/ble/hrs_link.dart': "import '../sync/background_sync.dart';",
        }),
        [pairedDevice],
      );
      expect(found, contains('lib/ble/hrs_link.dart'));
      expect(found, isNot(contains('lib/ble/ios_ble_restore.dart')));
    });
  });

  group('only_two_ios_restore_edges_remain', () {
    Set<(String, String)> fromBle(SyncGraph graph) => {
      for (final MapEntry(key: file, value: targets) in graph.entries)
        if (file.startsWith('lib/ble/'))
          for (final to in targets)
            if (to.startsWith('lib/sync/')) (file, to),
    };
    Iterable<String> sync(SyncGraph graph) =>
        graph.keys.where((file) => file.startsWith('lib/sync/'));

    test('Bluetooth names sync only in the iOS restore file', () {
      expect(fromBle(tree), restoreWake);
    });

    test('nothing below sync reaches any sync file another way', () {
      expect(reaching(tree, sync(tree)), isEmpty);
    });

    test('a new edge is caught in every spelling', () {
      for (final directive in [
        "import '../sync/headless_gate.dart';",
        "import '../sync/headless_gate.dart' as gate show HeadlessSyncGate;",
        "export 'package:openstrap_edge/sync/headless_gate.dart';",
        "import 'dart:io' if (dart.library.js) '../sync/headless_gate.dart';",
        "part '../sync/headless_gate.dart';",
      ]) {
        final graph = planted({'lib/ble/hrs_link.dart': directive});
        expect(fromBle(graph).difference(restoreWake), {
          ('lib/ble/hrs_link.dart', 'lib/sync/headless_gate.dart'),
        }, reason: directive);
        expect(reaching(graph, sync(graph)), contains('lib/ble/hrs_link.dart'));
      }
    });

    test('swapping a restore edge for another one is caught', () {
      final graph = {
        ...tree,
        'lib/ble/ios_ble_restore.dart': {
          for (final to in tree['lib/ble/ios_ble_restore.dart']!)
            to == 'lib/sync/headless_gate.dart'
                ? 'lib/sync/ios_bg_task.dart'
                : to,
        },
      };
      expect(fromBle(graph), hasLength(restoreWake.length));
      expect(fromBle(graph), isNot(restoreWake));
      expect(
        reaching(graph, sync(graph)),
        contains('lib/ble/ios_ble_restore.dart'),
      );
    });

    test('a route from storage, compute or notifications is caught', () {
      for (final file in [
        'lib/data/db.dart',
        'lib/compute/derivation_engine.dart',
        'lib/notify/notification_center.dart',
      ]) {
        final graph = planted({
          'lib/platform/bridge.dart': "export '../sync/sync_progress.dart';",
          file: "import 'package:openstrap_edge/platform/bridge.dart' as b;",
        });
        expect(reaching(graph, sync(graph)), contains(file));
      }
    });
  });

  group('sync_has_no_state_path', () {
    const wakes = [
      'lib/sync/ios_bg_task.dart',
      'lib/sync/ios_shortcut_sync.dart',
    ];

    test('no sync file reaches app state by any route', () {
      expect(
        tree.keys.where((file) => file.startsWith('lib/state/')),
        isNotEmpty,
      );
      expect(syncToState(tree), isEmpty);
    });

    test('a direct edge is caught in every spelling', () {
      for (final directive in [
        "import '../state/units_controller.dart';",
        "export 'package:openstrap_edge/state/units_controller.dart';",
        "import 'dart:io' if (dart.library.js) '../state/units_controller.dart';",
        "part '../state/units_controller.dart';",
      ]) {
        for (final wake in wakes) {
          expect(
            syncToState(planted({wake: directive}))[wake],
            '$wake > lib/state/units_controller.dart',
            reason: directive,
          );
        }
      }
    });

    test('the widget service brings app state back', () {
      for (final wake in wakes) {
        final route = syncToState(
          planted({wake: "import '../widget/widget_service.dart';"}),
        )[wake];
        expect(route, startsWith('$wake > lib/widget/widget_service.dart > '));
        expect(route, contains(' > lib/state/'));
      }
    });

    test('a part is on its library\'s side, however it names it', () {
      const part = 'lib/sync/unit_helper.dart';
      const units = 'lib/state/units_controller.dart';
      const widget = 'lib/widget/widget_service.dart';
      for (final (owner, ownerSource, partSource) in const [
        (
          units,
          "part '../sync/unit_helper.dart';",
          "part of '../state/units_controller.dart';",
        ),
        (
          units,
          "library openstrap.units; part '../sync/unit_helper.dart';",
          'part of openstrap.units;',
        ),
        // The part alone, before its library lists it.
        (
          units,
          '',
          "part of 'package:openstrap_edge/state/units_controller.dart';",
        ),
        (
          widget,
          "library openstrap.widget; part '../sync/unit_helper.dart';",
          'part of openstrap.widget;',
        ),
      ]) {
        final found = syncToState(
          planted({owner: ownerSource, part: partSource}),
        );
        expect(found.keys, [part], reason: partSource);
        expect(
          found[part],
          owner == units
              ? '$part > $units'
              : allOf(
                  startsWith('$part > $widget > '),
                  contains(' > lib/state/'),
                ),
        );
      }
    });

    test('a detour through a file sync already uses is caught', () {
      final found = syncToState(
        planted({
          'lib/data/db.dart': "import '../widget/widget_service.dart';",
        }),
      );
      expect(found.keys, containsAll(wakes));
      expect(found, contains('lib/sync/background_sync.dart'));
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/widget_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/days/core/favorite_activities.dart';
import 'package:openstrap_edge/state/favorite_activities.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/l10n/locale_controller.dart';
import 'package:openstrap_edge/platform/prefs.dart';
import 'package:openstrap_edge/ui2/activity/catalogue.dart';
import 'package:openstrap_edge/ui2/activity/favorites.dart';
import 'package:openstrap_edge/ui2/activity/live.dart';
import 'package:openstrap_edge/ui2/activity/picker.dart';
import 'package:openstrap_edge/ui2/activity/setup.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart' show ActivityResult, ActivitySummary;
import 'package:openstrap_edge/ui2/profile/profile.dart' show ProfileHome;
import 'package:openstrap_edge/ui2/screens/start_card.dart';
import 'package:openstrap_edge/ui2/screens/screens.dart';
import 'package:openstrap_edge/ui2/ui2.dart';

import 'backup/backup_support.dart';

class _EmptyRepo extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getProfile() async => {'weight_kg': 70.0};

  @override
  Future<Map<String, dynamic>> getWorkouts({String range = 'month'}) async =>
      {'workouts': const <Map<String, dynamic>>[]};
}

final _liveHost = ActivityHost(onStart: (_) async => true);

/// A store whose writes fail — models a full disk or refused platform commit.
class _RefusingStore extends SharedPreferencesStorePlatform {
  final Map<String, Object> stored;
  _RefusingStore([this.stored = const {}]);
  @override
  Future<bool> clear() async => false;
  @override
  Future<Map<String, Object>> getAll() async => Map<String, Object>.from(stored);
  @override
  Future<bool> remove(String key) async => false;
  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

/// The first [refuse] writes are refused; reads can be held back so a second
/// toggle can land while the rollback reload is still pending.
class _GatedStore extends SharedPreferencesStorePlatform {
  _GatedStore({this.refuse = 1});
  final int refuse;
  final Map<String, Object> stored = {};
  final gate = Completer<void>();
  var _writes = 0;
  var reads = 0;
  @override
  Future<bool> clear() async => false;
  @override
  Future<Map<String, Object>> getAll() async {
    final snap = Map<String, Object>.from(stored);
    if (++reads > 1) await gate.future;
    return snap;
  }

  @override
  Future<bool> remove(String key) async => false;
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (_writes++ < refuse) return false;
    stored[key] = value;
    return true;
  }
}

class _PendingWrite extends _RefusingStore {
  _PendingWrite() : super({});
  final result = Completer<bool>();
  var writes = 0;
  var failReload = false;

  @override
  Future<Map<String, Object>> getAll() async {
    if (failReload) throw StateError('reload refused');
    return super.getAll();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (++writes == 1) return result.future;
    stored[key] = value;
    return true;
  }
}

Future<_PendingWrite> _holdWrite() async {
  final real = SharedPreferencesStorePlatform.instance;
  final store = _PendingWrite();
  SharedPreferencesStorePlatform.instance = store;
  addTearDown(() async {
    SharedPreferencesStorePlatform.instance = real;
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });
  await Prefs.reload();
  return store;
}

class _Binding implements FavoriteActivityKeys {
  final listeners = <VoidCallback>[];
  @override
  final keys = <String>[];

  @override
  void addListener(VoidCallback listener) => listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => listeners.remove(listener);

  @override
  Future<bool> toggle(String key) async {
    keys.add(key);
    for (final notify in listeners.toList()) {
      notify();
    }
    return true;
  }
}

Widget _frame(Widget child, {Locale? locale}) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(Brightness.light),
      home: child,
    );

Widget _workoutApp(AppState app) => MaterialApp(
      theme: buildTheme(Brightness.light),
      home: MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<LocaleController>.value(
            value: LocaleController.seed(null),
          ),
        ],
        child: const Scaffold(body: WorkoutScreen()),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });

  test('favorite_keys_round_trip_in_order', () async {
    const raw = '["Trail running","walking","UNKNOWN",false,"TRAIL_RUNNING","Yoga"]';
    final keys = decodeFavoriteActivities(raw.padRight(4096));
    expect(keys, ['trail_running', 'walking', 'yoga']);
    expect(decodeFavoriteActivities(raw.padRight(4097)), isEmpty);
    expect(decodeFavoriteActivities('[invalid]'), isEmpty);
    final next = toggleFavoriteKey(toggleFavoriteKey(keys, 'Walking'), 'WALKING');
    expect(encodeFavoriteActivities(next), '["trail_running","yoga","walking"]');
    expect(decodeFavoriteActivities(encodeFavoriteActivities(next)), next);
    final owner = FavoriteActivities.instance;
    final store = await _holdWrite();
    expect(await owner.toggle('unknown'), isFalse);
    expect(store.writes, 0);
    final pending = owner.toggle('Trail running');
    expect(owner.keys, ['trail_running']);
    store.result.complete(false);
    expect(await pending, isFalse);
    expect(owner.keys, isEmpty);
  });

  test('restore_beats_pending_toggle_once', () async {
    final store = await _holdWrite();
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    final favorites = app.favoriteActivities;
    expect(favorites, same(FavoriteActivities.instance));
    final seen = <List<String>>[];
    void record() => seen.add(favorites.keys);
    favorites.addListener(record);
    addTearDown(() => favorites.removeListener(record));

    final pending = favorites.toggle('walking');
    expect(await favorites.toggle('running'), isTrue);
    const restored = '["Yoga","Trail running","yoga"]';
    store.stored['flutter.${Prefs.favoriteActivities}'] = restored;
    await Prefs.reload();
    FavoriteActivities.instance.reloaded();
    store.result.complete(false);
    expect(await pending, isFalse);
    expect(seen, [
      ['walking'],
      ['walking', 'running'],
      ['yoga', 'trail_running'],
    ]);
    expect(favorites.keys, seen.last);
    expect(store.writes, 2);
    expect(Prefs.getString(Prefs.favoriteActivities, ''), restored);
  });

  test('a failed rollback read reinstates the previous stored order', () async {
    final store = await _holdWrite();
    const previous = '["Yoga","walking"]';
    store.stored['flutter.${Prefs.favoriteActivities}'] = previous;
    await Prefs.reload();
    final favorites = FavoriteActivities.instance;
    final pending = favorites.toggle('running');
    expect(favorites.keys, ['yoga', 'walking', 'running']);
    store.failReload = true;
    store.result.complete(false);
    expect(await pending, isFalse);
    expect(store.writes, 2);
    expect(favorites.keys, ['yoga', 'walking']);
    expect(Prefs.getString(Prefs.favoriteActivities, ''), previous);
  });

  group('pure favorite activity helpers', () {
    test('decode canonicalizes, drops unknowns, rejects oversized payloads, and deduplicates in order', () {
      expect(decodeFavoriteActivities(''), isEmpty);
      expect(decodeFavoriteActivities('not json'), isEmpty);
      expect(decodeFavoriteActivities('{"walking": true}'), isEmpty);
      expect(
        decodeFavoriteActivities('[${'"walking",' * 500}"walking"]'),
        isEmpty,
      );
      expect(
        decodeFavoriteActivities(
          '["Walking", "", 42, "does_not_exist", "running", "walking"]',
        ),
        ['walking', 'running'],
      );
    });

    test('toggle adds at the end, removes in place, and canonicalizes', () {
      var keys = const <String>[];
      keys = toggleFavoriteKey(keys, 'walking');
      keys = toggleFavoriteKey(keys, 'yoga');
      keys = toggleFavoriteKey(keys, 'running');
      expect(keys, ['walking', 'yoga', 'running']);

      keys = toggleFavoriteKey(keys, 'yoga');
      expect(keys, ['walking', 'running']);

      // Non-canonical stored key is cleanly removed instead of stranded.
      expect(toggleFavoriteKey(['Walking'], 'walking'), isEmpty);
      expect(toggleFavoriteKey(keys, ''), ['walking', 'running']);
    });

    test('forYouQuickActivities puts favorites first and pads up to 3', () {
      final walking = activityByName('walking')!;
      final cycling = activityByName('cycling')!;
      final yoga = activityByName('yoga')!;
      final hiking = activityByName('hiking')!;
      final swimming = activityByName('swimming')!;

      expect(
        forYouQuickActivities(const []).map((a) => a.typeKey).toList(),
        ['running', 'weight_training', 'cycling'],
      );
      expect(
        forYouQuickActivities([walking]).map((a) => a.typeKey).toList(),
        ['walking', 'running', 'weight_training'],
      );
      expect(
        forYouQuickActivities([cycling]).map((a) => a.typeKey).toList(),
        ['cycling', 'running', 'weight_training'],
      );
      expect(
        forYouQuickActivities([walking, yoga, hiking, swimming])
            .map((a) => a.typeKey)
            .toList(),
        ['walking', 'yoga', 'hiking'],
      );
    });
  });

  group('FavoriteActivities store', () {
    test('toggle persists to Prefs and removes non-canonical restored keys',
        () async {
      SharedPreferences.setMockInitialValues({
        Prefs.favoriteActivities: '["Walking"]',
      });
      await Prefs.reload();

      final walking = activityByName('walking')!;
      expect(FavoriteActivities.instance.keys, ['walking']);
      expect(FavoriteActivities.instance.keys.contains(walking.typeKey), isTrue);

      var calls = 0;
      void listener() => calls++;
      FavoriteActivities.instance.addListener(listener);
      addTearDown(() => FavoriteActivities.instance.removeListener(listener));

      final ok = await FavoriteActivities.instance.toggle(walking.typeKey);
      expect(ok, isTrue);
      expect(calls, 1);
      expect(FavoriteActivities.instance.keys.contains(walking.typeKey), isFalse);
      expect(FavoriteActivities.instance.keys, isEmpty);
      expect(Prefs.getString(Prefs.favoriteActivities, ''), '[]');
    });

    test('refused platform write rolls back optimistic favorite change',
        () async {
      final real = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = _RefusingStore({
        'flutter.${Prefs.favoriteActivities}': '["running"]',
      });
      addTearDown(() async {
        SharedPreferencesStorePlatform.instance = real;
        SharedPreferences.setMockInitialValues({});
        await Prefs.reload();
      });
      await Prefs.reload();

      final walking = activityByName('walking')!;
      var notifications = 0;
      void listener() => notifications++;
      FavoriteActivities.instance.addListener(listener);
      addTearDown(() => FavoriteActivities.instance.removeListener(listener));

      expect(FavoriteActivities.instance.keys, ['running']);
      final ok = await FavoriteActivities.instance.toggle(walking.typeKey);
      expect(ok, isFalse);
      // Optimistic flip + rollback reload both notify listeners, and state
      // settles back to what is actually persisted.
      expect(notifications, 2);
      expect(FavoriteActivities.instance.keys, ['running']);
      expect(FavoriteActivities.instance.keys.contains(walking.typeKey), isFalse);
    });
  });

  group('favorites hardening', () {
    test('successful rollback reload does not undo a newer toggle', () async {
      final real = SharedPreferencesStorePlatform.instance;
      final store = _GatedStore();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() async {
        SharedPreferencesStorePlatform.instance = real;
        SharedPreferences.setMockInitialValues({});
        await Prefs.reload();
      });
      await Prefs.reload();

      final a = FavoriteActivities.instance.toggle('walking');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      // A was refused and is now blocked inside its reload.
      expect(await FavoriteActivities.instance.toggle('running'),
          isTrue);
      store.gate.complete();
      expect(await a, isFalse);
      expect(FavoriteActivities.instance.keys, ['walking', 'running']);
    });

    test('a backup restore during a rollback reload is not overwritten', () async {
      final real = SharedPreferencesStorePlatform.instance;
      final store = _GatedStore();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() async {
        SharedPreferencesStorePlatform.instance = real;
        SharedPreferences.setMockInitialValues({});
        await Prefs.reload();
      });
      await Prefs.reload();

      final a = FavoriteActivities.instance.toggle('walking');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      // the restore lands while A's rollback reload is still pending
      const stored = 'flutter.${Prefs.favoriteActivities}';
      await Prefs.setStringAcked(Prefs.favoriteActivities, '["running"]');
      FavoriteActivities.instance.reloaded();
      store.gate.complete();
      expect(await a, isFalse);
      expect(store.stored[stored], '["running"]');
      // the stale reload snapshot must not leave the cache behind the restore
      expect(FavoriteActivities.instance.keys, ['running']);
    });

    test('a refused newer toggle is not reapplied by an older reload', () async {
      final real = SharedPreferencesStorePlatform.instance;
      final store = _GatedStore(refuse: 2);
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() async {
        SharedPreferencesStorePlatform.instance = real;
        SharedPreferences.setMockInitialValues({});
        await Prefs.reload();
      });
      await Prefs.reload();

      final a = FavoriteActivities.instance.toggle('walking');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final b = FavoriteActivities.instance.toggle('running');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      store.gate.complete();
      expect(await a, isFalse);
      expect(await b, isFalse);
      expect(store.stored['flutter.${Prefs.favoriteActivities}'], isNull);
    });

    test('oversized stored json decodes to empty', () {
      final big = '[${List.filled(1000, '"walking"').join(',')}]';
      expect(big.length > 4096, isTrue);
      expect(decodeFavoriteActivities(big), isEmpty);
      expect(decodeFavoriteActivities('[' * 3000), isEmpty);
    });
  });

  testWidgets('a weight set from the picker reaches it through the host',
      (t) async {
    t.view.physicalSize = const Size(390 * 3, 3000 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    double? stored;
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<LocaleController>.value(
            value: LocaleController.seed(null)),
      ],
      child: _frame(ActivityPicker(
          favorites: null,
          host: ActivityHost(
              onStart: (_) async => true, readWeightKg: () async => stored))),
    ));
    await t.pumpAndSettle();

    Future<void> openAndLeaveProfile() async {
      await t.tap(find.text('Add weight in profile'));
      await t.pumpAndSettle();
      Navigator.of(t.element(find.byType(ProfileHome))).pop();
      await t.pumpAndSettle();
    }

    await openAndLeaveProfile();
    expect(find.text('Add weight in profile'), findsOneWidget,
        reason: 'the profile still has no weight');
    stored = 72.4;
    await openAndLeaveProfile();
    expect(find.text('Add weight in profile'), findsNothing);
    expect(
        t.widgetList<ActivityRow>(find.byType(ActivityRow)).map((r) => r.weightKg),
        everyElement(72.4));
  });

  test("the app's host reads the stored weight, and null without a store",
      () async {
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    expect(await activityHost(app).readWeightKg!(), isNull);
    app.repo = _EmptyRepo();
    expect(await activityHost(app).readWeightKg!(), 70.0);
  });

  testWidgets('live favorites detach on host or binding change and disposal', (t) async {
    t.view.physicalSize = const Size(390 * 3, 1400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final a = _Binding();
    final b = _Binding();
    final walking = activityByName('walking')!;
    Future<void> mount(Widget w, int first, int second) async {
      await t.pumpWidget(_frame(w));
      await t.pumpAndSettle();
      expect(a.listeners, hasLength(first));
      expect(b.listeners, hasLength(second));
    }

    await mount(ActivityPicker(favorites: a), 0, 0);
    await mount(ActivityPicker(favorites: a, host: _liveHost), 1, 0);
    await mount(ActivityPicker(favorites: b, host: _liveHost), 0, 1);
    await t.enterText(find.byType(TextField), 'Walking');
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Add Walking to favorites'));
    await t.pumpAndSettle();
    expect(b.keys, ['walking']);
    await mount(ActivityPicker(favorites: b), 0, 0);
    expect(find.byType(FavoriteStarButton), findsNothing);
    await mount(ActivityPicker(favorites: a, onPick: (_, _) {}), 1, 0);
    await mount(ActivitySetup(walking, favorites: a), 0, 0);
    await mount(ActivitySetup(walking, favorites: a, host: _liveHost), 1, 0);
    await mount(ActivitySetup(walking, favorites: b, host: _liveHost), 0, 1);
    expect(find.bySemanticsLabel('Remove Walking from favorites'), findsOneWidget);
    await mount(ActivitySetup(walking, favorites: b), 0, 0);
    await mount(ActivitySetup(walking, favorites: a, host: _liveHost), 1, 0);
    await mount(const SizedBox.shrink(), 0, 0);
    expect(a.keys, isEmpty);
    expect(Prefs.getString(Prefs.favoriteActivities, ''), isEmpty);
  });

  testWidgets('the summary retag route receives the app binding without a host', (t) async {
    t.view.physicalSize = const Size(390 * 3, 1400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    app.repo = _EmptyRepo();
    await t.pumpWidget(_frame(ChangeNotifierProvider<AppState>.value(
      value: app,
      child: ActivitySummary(ActivityResult(activityByName('yoga')!,
          start: DateTime(2026, 6, 8), duration: const Duration(minutes: 30),
          sessionId: 'retag')),
    )));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Change activity type'));
    await t.pumpAndSettle();
    final picker = t.widget<ActivityPicker>(find.byType(ActivityPicker));
    expect(picker.favorites, same(app.favoriteActivities));
    expect(picker.host.onStart, isNull);
    expect(picker.onPick, isNotNull);
    await t.enterText(find.byType(TextField), 'Walking');
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Add Walking to favorites'));
    await t.pumpAndSettle();
    expect(app.favoriteActivities.keys, ['walking']);
    expect(find.byType(ActivityPicker), findsOneWidget);
  });

  group('ActivityPicker and ActivitySetup favorites', () {
    testWidgets('starring from search shows FAVORITES with only starred items',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      final mostUsed = [
        activityByName('running')!,
        activityByName('cycling')!,
      ];
      await t.pumpWidget(
        _frame(
          ActivityPicker(weightKg: 70, host: _liveHost, favorites: FavoriteActivities.instance, mostUsed: mostUsed),
        ),
      );
      await t.pumpAndSettle();

      expect(find.text('MOST DONE'), findsOneWidget);
      expect(find.text('FAVORITES'), findsNothing);

      await t.enterText(find.byType(TextField), 'Walking');
      await t.pumpAndSettle();

      await t.tap(find.bySemanticsLabel('Add Walking to favorites'));
      await t.pumpAndSettle();
      expect(FavoriteActivities.instance.keys, ['walking']);

      await t.enterText(find.byType(TextField), '');
      await t.pumpAndSettle();

      expect(find.text('FAVORITES'), findsOneWidget);
      expect(find.text('MOST DONE'), findsNothing);
      expect(find.text('QUICK START'), findsNothing);
      expect(find.text('Walking'), findsOneWidget);
      expect(find.text('Running'), findsNothing);
    });

    testWidgets('ActivitySetup star button in NavBar toggles favorite state',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      final walking = activityByName('walking')!;
      await t.pumpWidget(
        _frame(ActivitySetup(walking, weightKg: 70, host: _liveHost, favorites: FavoriteActivities.instance)),
      );
      await t.pumpAndSettle();

      await t.tap(find.bySemanticsLabel('Add Walking to favorites'));
      await t.pumpAndSettle();
      expect(FavoriteActivities.instance.keys.contains(walking.typeKey), isTrue);

      await t.tap(find.bySemanticsLabel('Remove Walking from favorites'));
      await t.pumpAndSettle();
      expect(FavoriteActivities.instance.keys.contains(walking.typeKey), isFalse);
    });

    testWidgets(
        'didUpdateWidget reconciles listener when eligibility flips on picker and setup',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      final walking = activityByName('walking')!;
      // Start ineligible (gallery host), then flip to eligible (live host).
      await t.pumpWidget(_frame(ActivitySetup(walking, favorites: null)));
      await t.pumpAndSettle();
      expect(find.byType(FavoriteStarButton), findsNothing);

      await t.pumpWidget(
        _frame(ActivitySetup(walking, host: _liveHost, favorites: FavoriteActivities.instance)),
      );
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('Add Walking to favorites'));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('Remove Walking from favorites'), findsOneWidget);

      // Flip back to ineligible and unmount cleanly.
      await t.pumpWidget(_frame(ActivitySetup(walking, favorites: null)));
      await t.pumpAndSettle();
      expect(find.byType(FavoriteStarButton), findsNothing);

      // Same transition on ActivityPicker.
      await t.pumpWidget(_frame(const ActivityPicker(favorites: null)));
      await t.pumpAndSettle();
      await t.pumpWidget(_frame(ActivityPicker(host: _liveHost, favorites: FavoriteActivities.instance)));
      await t.pumpAndSettle();
      expect(find.text('FAVORITES'), findsOneWidget);
      await t.runAsync(() => FavoriteActivities.instance.toggle(walking.typeKey));
      await t.pumpAndSettle();
      expect(find.text('QUICK START'), findsOneWidget);
    });

    testWidgets('gallery previews with ActivityHost.none never write favorites',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      final walking = activityByName('walking')!;
      await t.pumpWidget(_frame(ActivitySetup(walking, favorites: null)));
      await t.pumpAndSettle();
      expect(find.byType(FavoriteStarButton), findsNothing);

      await t.pumpWidget(_frame(const ActivityPicker(favorites: null)));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Walking');
      await t.pumpAndSettle();
      expect(find.byType(ActivityRow), findsWidgets);
      expect(find.byType(FavoriteStarButton), findsNothing);
      expect(Prefs.getString(Prefs.favoriteActivities, ''), isEmpty);
    });

    testWidgets(
        'narrow localized retag picker keeps star toggle and row pick separate',
        (t) async {
      t.view.physicalSize = const Size(320 * 3, 1400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      Activity? picked;
      await t.pumpWidget(
        _frame(
          ActivityPicker(
            weightKg: 70,
            favorites: FavoriteActivities.instance,
            onPick: (_, a) => picked = a,
          ),
          locale: const Locale('de'),
        ),
      );
      await t.pumpAndSettle();

      await t.enterText(find.byType(TextField), 'Gehen');
      await t.pumpAndSettle();

      final star = find.bySemanticsLabel('Gehen zu Favoriten hinzufügen');
      expect(star, findsOneWidget);
      await t.tap(star);
      await t.pumpAndSettle();
      expect(FavoriteActivities.instance.keys, ['walking']);
      expect(picked, isNull);

      final row = find.ancestor(
        of: find.text('Gehen'),
        matching: find.byType(ActivityRow),
      );
      await t.tapAt(t.getRect(row).center);
      await t.pumpAndSettle();
      expect(picked?.typeKey, 'walking');
      expect(FavoriteActivities.instance.keys, ['walking']);
      expect(t.takeException(), isNull);
    });
  });

  group('WorkoutScreen favorites and backup restore', () {
    testWidgets(
        'For you puts favorites first padded to 3',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      final app = AppState.forTesting();
      addTearDown(app.dispose);
      app.repo = _EmptyRepo();

      await t.pumpWidget(_workoutApp(app));
      await t.pumpAndSettle();

      List<String> quickTileNames() => t
          .widgetList<WorkoutQuickTile>(find.byType(WorkoutQuickTile))
          .map((w) => w.a.name)
          .toList();

      expect(quickTileNames(), ['Running', 'Weight training', 'Cycling']);

      await t.tap(find.byType(StartCard));
      await t.pumpAndSettle();
      final picker = t.widget<ActivityPicker>(find.byType(ActivityPicker));
      expect(picker.favorites, same(app.favoriteActivities));
      await t.enterText(find.byType(TextField), 'Yoga');
      await t.pumpAndSettle();
      await t.tap(find.descendant(
        of: find.byType(ActivityRow),
        matching: find.text('Yoga'),
      ));
      await t.pumpAndSettle();
      expect(t.widget<ActivitySetup>(find.byType(ActivitySetup)).favorites,
          same(app.favoriteActivities));
      Navigator.of(t.element(find.byType(ActivitySetup))).pop();
      await t.pumpAndSettle();
      Navigator.of(t.element(find.byType(ActivityPicker))).pop();
      await t.pumpAndSettle();

      await app.favoriteActivities.toggle('walking');
      await t.pumpAndSettle();
      expect(quickTileNames(), ['Walking', 'Running', 'Weight training']);
    });

    testWidgets(
        'backup restore updates ordered favorites on an already-mounted WorkoutScreen',
        (t) async {
      t.view.physicalSize = const Size(390 * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      late BackupEnv env;
      late String backupPath;
      await t.runAsync(() async {
        env = await BackupEnv.create('fav_backup_roundtrip.db');
        await env.seedData();
        await Prefs.reload();
        await FavoriteActivities.instance.toggle('yoga');
        await FavoriteActivities.instance.toggle('walking');
        backupPath = await LocalDb.exportCopy();
        await env.wipe();
        await Prefs.reload();
        await warmWidgetStore();
      });
      addTearDown(() => t.runAsync(() => env.dispose()));

      final app = AppState.forTesting();
      addTearDown(app.dispose);
      app.repo = _EmptyRepo();

      await t.pumpWidget(_workoutApp(app));
      // LocalDb uses sqfliteFfi (real isolate I/O), so let _loadWorkoutData
      // finish outside FakeAsync before asserting on the loaded screen.
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await t.pump();
        if (find.byType(WorkoutQuickTile).evaluate().isNotEmpty) break;
      }

      List<String> quickTileNames() => t
          .widgetList<WorkoutQuickTile>(find.byType(WorkoutQuickTile))
          .map((w) => w.a.name)
          .toList();

      expect(quickTileNames(), ['Running', 'Weight training', 'Cycling']);

      // Drive the real AppState backup-restore path so _adoptRestoredSettings
      // itself is what notifies the mounted WorkoutScreen.
      var refreshes = 0;
      void refreshed() => refreshes++;
      app.favoriteActivities.addListener(refreshed);
      addTearDown(() => app.favoriteActivities.removeListener(refreshed));
      await t.runAsync(() => app.importEdgeBackup(backupPath));
      expect(refreshes, 1);
      await t.pump();

      expect(quickTileNames(), ['Yoga', 'Walking', 'Running']);
    });
  });
}

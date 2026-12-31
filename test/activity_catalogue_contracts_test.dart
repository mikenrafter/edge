import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/days/core/activity_catalogue.dart' show sessionCarriedLoad;
import 'package:openstrap_edge/days/core/activity_catalogue.dart' as core;
import 'package:openstrap_edge/ui2/activity/catalogue.dart' as ui;
import 'package:openstrap_edge/ui2/theme.dart' show C;

// Ordered UI snapshot at ec2b2a2e5. Flags denote GPS, steps and private.
typedef _Row = (String, String, double?, String, IconData, Color);
const _groups = <String, (IconData, List<_Row>)>{
  'Cardio': (LucideIcons.heartPulse, [
    ('Running', 'distance', 9.8, 'GS', LucideIcons.footprints, C.green),
    ('Trail running', 'distance', 10.5, 'GS', LucideIcons.mountain, C.green),
    ('Walking', 'distance', 3.5, 'GS', LucideIcons.footprints, C.teal),
    ('Nordic walking', 'distance', null, 'G', LucideIcons.footprints, C.teal),
    ('Hiking', 'distance', 6.0, 'GS', LucideIcons.mountainSnow, C.green),
    ('Rucking', 'distance', 7.0, 'GS', LucideIcons.backpack, C.green),
    ('Cycling', 'distance', 8.0, 'G', LucideIcons.bike, C.blue),
    ('Indoor bike', 'duration', 7.0, '', LucideIcons.bike, C.blue),
    ('Rowing', 'distance', 7.0, '', LucideIcons.sailboat, C.teal),
    ('Swimming', 'distance', 8.3, '', LucideIcons.waves, C.blue),
    ('Elliptical', 'duration', 5.0, '', LucideIcons.activity, C.purple),
    ('Stair climber', 'duration', 9.0, '', LucideIcons.trendingUp, C.orange),
    ('Treadmill', 'duration', 8.3, 'S', LucideIcons.footprints, C.green),
    ('Treadmill ruck', 'duration', 7.0, 'S', LucideIcons.backpack, C.green),
    ('Jump rope', 'interval', 12.3, '', LucideIcons.circleDashed, C.red),
  ]),
  'Strength': (LucideIcons.dumbbell, [
    ('Weight training', 'sets', 6.0, '', LucideIcons.dumbbell, C.purple),
    ('Powerlifting', 'sets', 6.0, '', LucideIcons.dumbbell, C.purple),
    ('Bodyweight', 'sets', 4.5, '', LucideIcons.personStanding, C.purple),
    ('Calisthenics', 'sets', 5.0, '', LucideIcons.personStanding, C.purple),
    ('Kettlebell', 'interval', 8.0, '', LucideIcons.dumbbell, C.orange),
    ('CrossFit', 'interval', 9.0, '', LucideIcons.flame, C.red),
    ('HIIT', 'interval', 10.0, '', LucideIcons.zap, C.red),
    ('Circuit training', 'interval', 7.5, '', LucideIcons.repeat2, C.orange),
    ('Functional', 'sets', 5.5, '', LucideIcons.boxes, C.purple),
  ]),
  'Sports': (LucideIcons.trophy, [
    ('Football', 'duration', 8.0, '', LucideIcons.volleyball, C.green),
    ('Soccer', 'duration', 8.0, '', LucideIcons.volleyball, C.green),
    ('Basketball', 'duration', 8.0, '', LucideIcons.volleyball, C.orange),
    ('Cricket', 'duration', 5.0, '', LucideIcons.target, C.green),
    ('Tennis', 'duration', 7.3, '', LucideIcons.volleyball, C.yellow),
    ('Badminton', 'duration', 5.5, '', LucideIcons.volleyball, C.teal),
    ('Table tennis', 'duration', 4.0, '', LucideIcons.volleyball, C.blue),
    ('Squash', 'duration', 12.0, '', LucideIcons.volleyball, C.red),
    ('Padel', 'duration', null, '', LucideIcons.volleyball, C.yellow),
    ('Pickleball', 'duration', null, '', LucideIcons.volleyball, C.green),
    ('Volleyball', 'duration', 6.0, '', LucideIcons.volleyball, C.orange),
    ('Hockey', 'duration', 8.0, '', LucideIcons.target, C.blue),
    ('Baseball', 'duration', 5.0, '', LucideIcons.target, C.red),
    ('Rugby', 'duration', 8.3, '', LucideIcons.volleyball, C.green),
    ('Golf', 'duration', 4.8, '', LucideIcons.flag, C.green),
    ('Bowling', 'duration', 3.8, '', LucideIcons.circleDot, C.indigo),
    ('Boxing', 'interval', 12.8, '', LucideIcons.hand, C.red),
    ('Martial arts', 'duration', 10.3, '', LucideIcons.hand, C.red),
    ('Wrestling', 'duration', 6.0, '', LucideIcons.users, C.orange),
    ('Climbing', 'duration', 8.0, '', LucideIcons.mountain, C.orange),
  ]),
  'Athletics': (LucideIcons.medal, [
    ('Sprinting', 'interval', 23.0, '', LucideIcons.zap, C.red),
    ('Track intervals', 'interval', 11.8, '', LucideIcons.timer, C.red),
    ('Cross country', 'distance', 9.0, 'GS', LucideIcons.mountain, C.green),
    ('Hurdles', 'interval', 10.0, '', LucideIcons.zap, C.orange),
    ('Long jump', 'duration', 6.0, '', LucideIcons.moveUpRight, C.orange),
    ('Shot put', 'duration', 4.0, '', LucideIcons.circle, C.purple),
    ('Javelin', 'duration', 4.0, '', LucideIcons.moveUpRight, C.purple),
    ('Pole vault', 'duration', 6.0, '', LucideIcons.moveUp, C.orange),
  ]),
  'Outdoor': (LucideIcons.trees, [
    ('Mountain biking', 'distance', 8.5, 'G', LucideIcons.bike, C.green),
    ('Kayaking', 'distance', 5.0, 'G', LucideIcons.sailboat, C.blue),
    ('Surfing', 'duration', 5.0, '', LucideIcons.waves, C.blue),
    ('Paddleboard', 'distance', 6.0, 'G', LucideIcons.sailboat, C.teal),
    ('Skiing', 'distance', 7.0, 'G', LucideIcons.snowflake, C.blue),
    ('Snowboarding', 'distance', 5.3, 'G', LucideIcons.snowflake, C.indigo),
    ('Skating', 'distance', 7.0, 'G', LucideIcons.circleDashed, C.purple),
    ('Skateboarding', 'duration', 5.0, '', LucideIcons.circleDashed, C.orange),
    ('Horse riding', 'duration', 5.5, '', LucideIcons.rabbit, C.orange),
  ]),
  'Mind & body': (LucideIcons.leaf, [
    ('Yoga', 'stillness', 3.0, '', LucideIcons.personStanding, C.teal),
    ('Pilates', 'stillness', 3.8, '', LucideIcons.personStanding, C.teal),
    ('Stretching', 'stillness', 2.3, '', LucideIcons.personStanding, C.green),
    ('Mobility', 'stillness', 3.0, '', LucideIcons.personStanding, C.green),
    ('Tai chi', 'stillness', 3.0, '', LucideIcons.wind, C.teal),
    ('Breathwork', 'stillness', 1.5, '', LucideIcons.wind, C.teal),
    ('Meditation', 'stillness', 1.3, '', LucideIcons.brain, C.purple),
  ]),
  'Everyday': (LucideIcons.house, [
    ('Housework', 'duration', 3.3, '', LucideIcons.house, C.n500),
    ('Gardening', 'duration', 3.8, '', LucideIcons.sprout, C.green),
    ('Dog walking', 'distance', 3.0, 'GS', LucideIcons.dog, C.teal),
    ('Childcare', 'duration', 3.0, '', LucideIcons.baby, C.pink),
    ('DIY', 'duration', 4.5, '', LucideIcons.hammer, C.orange),
    ('Shopping', 'duration', 2.3, '', LucideIcons.shoppingBag, C.n500),
    ('Stairs', 'duration', 8.0, '', LucideIcons.trendingUp, C.orange),
  ]),
  'Other': (LucideIcons.ellipsis, [
    ('General workout', 'duration', null, '', LucideIcons.activity, C.purple),
    ('Dancing', 'duration', 7.8, '', LucideIcons.music, C.pink),
    ('Intimacy', 'duration', 5.8, 'P', LucideIcons.heart, C.pink),
    ('Physiotherapy', 'duration', 3.0, '', LucideIcons.stethoscope, C.blue),
    ('Sauna', 'stillness', 1.5, '', LucideIcons.thermometer, C.orange),
    ('Cold plunge', 'stillness', 2.0, '', LucideIcons.snowflake, C.blue),
  ]),
};

void main() {
  test('catalogue_keys_load_and_tracking_match', () {
    expect(ui.activityLibrary.map((g) => g.name), _groups.keys);
    expect(core.activityLibrary.map((g) => g.name), _groups.keys);
    expect(core.allActivities, hasLength(81));
    expect(ui.allActivities, hasLength(81));
    var index = 0;
    for (final (i, entry) in _groups.entries.indexed) {
      final group = ui.activityLibrary[i];
      final facts = core.activityLibrary[i];
      final (groupIcon, rows) = entry.value;
      expect(group.icon, groupIcon);
      expect(group.items, hasLength(rows.length));
      expect(facts.items, hasLength(rows.length));
      for (final (j, row) in rows.indexed) {
        final (name, track, met, flags, icon, color) = row;
        final key = name.toLowerCase().replaceAll(' ', '_');
        final a = group.items[j];
        final f = facts.items[j];
        expect(ui.allActivities[index], same(a));
        expect(core.allActivities[index++], same(f));
        expect((a.icon, a.color), (icon, color), reason: name);
        for (final value in [a, f]) {
          expect((value.name, value.typeKey, value.track.name, value.met),
              (name, key, track, met));
          expect((value.gps, value.gait, value.private),
              (flags.contains('G'), flags.contains('S'), flags.contains('P')),
              reason: name);
          for (final kg in [null, -1.0, 0.0, 72.5]) {
            final expected = kg == null || kg <= 0 || met == null
                ? null
                : (met * 3.5 * kg / 200 * 43).round();
            expect(value.kcal(kg, 43), expected, reason: name);
          }
        }
        for (final spelling in [name, key, name.toUpperCase()]) {
          expect(core.activityByName(spelling), same(f));
          expect(ui.activityByName(spelling), same(a));
          expect(sessionCarriedLoad({'type': spelling}),
              {'Rucking', 'Treadmill ruck'}.contains(name));
        }
      }
    }
    const picks = ['Running', 'Weight training', 'Cycling',
      'Walking', 'Football', 'Yoga'];
    expect(core.quickStart, picks.map(core.activityByName));
    expect(ui.quickStart, picks.map(ui.activityByName));
    expect(core.loadCarried, {'Rucking', 'Treadmill ruck'});
    expect(core.distanceEntered, {'Treadmill ruck'});
    for (final type in [null, '', 'unknown', ' Running', 'Trail  running',
      'Trail\trunning', 'Running ']) {
      expect(core.activityByName(type), isNull);
      expect(ui.activityByName(type), isNull);
      for (final kg in [null, -1, 0, 0.1]) {
        expect(sessionCarriedLoad({'type': type, 'load_kg': kg}),
            kg != null && kg > 0);
      }
    }
    expect(sessionCarriedLoad({'type': 'walking', 'load_kg': 4}), isTrue);
    expect(sessionCarriedLoad({'type': 'rucking', 'load_kg': 0}), isTrue);
  });
}

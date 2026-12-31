import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';

const _state = 'lib/state/app_state.dart';
const _repo = 'lib/data/local_repository_impl.dart';
const _type = 'LocalRepositoryImpl';

String _compact(AstNode node) =>
    node.toSource().replaceAll(RegExp(r'\s+|,(?=\))'), '');

CompilationUnit _parse(String text) => parseString(content: text).unit;
CompilationUnit _unit(String path) => _parse(File(path).readAsStringSync());

// Before resolution the analyzer parses implicit construction as a call,
// and named tear-offs can look like property reads. Keep static reads legal.
class _Uses extends RecursiveAstVisitor<void> {
  _Uses(this.types);
  final Set<String> types;
  final uses = <AstNode>[];
  final calls = <MethodInvocation>[];
  static const statics = {
    'crossDayMaxAgeDays',
    'bundleDecodes',
    'intensityShape',
    'crossDayStaleReason',
  };
  bool owner(Expression? e) =>
      e != null && types.contains(e.toSource().split('.').last);

  @override
  void visitComment(Comment node) {}

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression n) {
    if (n.constructorName.toSource().split('.').any(types.contains)) {
      uses.add(n);
    }
    super.visitInstanceCreationExpression(n);
  }

  @override
  void visitConstructorReference(ConstructorReference n) {
    if (n.constructorName.toSource().split('.').any(types.contains)) {
      uses.add(n);
    }
    super.visitConstructorReference(n);
  }

  @override
  void visitMethodInvocation(MethodInvocation n) {
    calls.add(n);
    if (types.contains(n.methodName.name) ||
        (owner(n.target) && !statics.contains(n.methodName.name))) {
      uses.add(n);
    }
    super.visitMethodInvocation(n);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier n) {
    if (owner(n.prefix) && !statics.contains(n.identifier.name)) uses.add(n);
    super.visitPrefixedIdentifier(n);
  }

  @override
  void visitPropertyAccess(PropertyAccess n) {
    if (owner(n.target) && !statics.contains(n.propertyName.name)) uses.add(n);
    super.visitPropertyAccess(n);
  }
}

// Follow type aliases even when the call lives in another file.
Map<String, List<AstNode>> _construction(Map<String, String> files) {
  final types = {_type};
  final units = <String, CompilationUnit>{};
  while (true) {
    final count = types.length;
    for (final MapEntry(key: path, value: source) in files.entries) {
      if (!types.any(source.contains)) continue;
      final unit = units.putIfAbsent(path, () => _parse(source));
      for (final alias in unit.declarations.whereType<GenericTypeAlias>()) {
        final type = alias.type;
        if (type is NamedType && types.contains(type.name.lexeme)) {
          types.add(alias.name.lexeme);
        }
      }
    }
    if (count == types.length) break;
  }
  final out = <String, List<AstNode>>{};
  for (final MapEntry(key: path, value: unit) in units.entries) {
    final visitor = _Uses(types);
    unit.accept(visitor);
    if (visitor.uses.isNotEmpty) out[path] = visitor.uses;
  }
  return out;
}

List<String> _calls(String path, String name) {
  final visitor = _Uses({_type});
  _unit(path).accept(visitor);
  return [
    for (final n in visitor.calls)
      if (n.methodName.name == name) _compact(n),
  ];
}

void main() {
  test('constructor audit catches calls and tear-offs through aliases', () {
    for (final expression in [
      'R()',
      'R.named()',
      'new R()',
      'new R.named()',
      'R.new',
      'R.named',
      'p.R()',
      'p.R.named()',
      'new p.R.named()',
      'new p.R()',
      'p.R.new',
      'p.R.named',
      'p.LocalRepositoryImpl()',
      'p.LocalRepositoryImpl.named',
      'LocalRepositoryImpl.new',
    ]) {
      expect(
        _construction({
          'owner': 'typedef Alias = p.LocalRepositoryImpl; typedef R = Alias;',
          'caller': 'final x = $expression;',
        }).keys,
        contains('caller'),
        reason: expression,
      );
    }
    expect(
      _construction({
        'ok':
            '/// [LocalRepositoryImpl.getNightBeats]\nfinal count = LocalRepositoryImpl.bundleDecodes; // LocalRepositoryImpl()',
      }),
      isEmpty,
    );
  });

  test('only_the_upper_factory_constructs_the_repository', () {
    final found = _construction({
      for (final root in ['lib', 'test', 'tool'])
        for (final file in Directory(
          root,
        ).listSync(recursive: true, followLinks: false).whereType<File>())
          if (file.path.endsWith('.dart') &&
              !file.path.contains('/.dart_tool/'))
            file.path: file.readAsStringSync(),
    });
    expect(
      found.keys,
      [_state],
      reason: [
        for (final e in found.entries)
          for (final node in e.value)
            '${e.key}:${node.offset} ${node.toSource()}',
      ].join('\n'),
    );
    final call = found[_state]!.single;
    expect(
      call.thisOrAncestorOfType<FunctionDeclaration>()!.name.lexeme,
      'createLocalRepository',
    );
    expect(
      _compact(call),
      'LocalRepositoryImpl(journalDays:journalDays,getProfileMap:getProfileMap,saveProfileFields:saveProfileFields,onActivitiesChanged:onActivitiesChanged,wearableClasses:wearableClassesFor,wearableBeats:_wearableBeats,trainingZones:trainingZones,skinTempBaselineNights:skinTempBaselineNights,athleteReadings:DerivationEngine.athleteReadings,commands:_ManualActivityCommands.new)',
    );
    final repo = _unit(_repo).declarations
        .whereType<ClassDeclaration>()
        .singleWhere((c) => c.namePart.typeName.lexeme == _type);
    final ctor = (repo.body as BlockClassBody).members
        .whereType<ConstructorDeclaration>()
        .single;
    for (final name in [
      'journalDays',
      'wearableClasses',
      'trainingZones',
      'skinTempBaselineNights',
    ]) {
      expect(_compact(ctor), contains('requiredthis.$name'));
    }
  });

  test('all_processes_bind_the_projection_reader_and_the_widget', () {
    const bg = 'lib/sync/ios_bg_task.dart';
    const shortcut = 'lib/sync/ios_shortcut_sync.dart';
    expect(
      _calls(_state, 'createLocalRepository'),
      contains(
        'createLocalRepository(journalDays:journalDays,getProfileMap:()=>user,saveProfileFields:updateProfile,onActivitiesChanged:refreshActivityReviews)',
      ),
    );
    expect(
      _calls('tool/guides/capture_activity.dart', 'createLocalRepository'),
      ['createLocalRepository(getProfileMap:()=>{})'],
    );
    for (final name in ['IosShortcutSync', 'IosBgTask']) {
      expect(
        _calls('lib/main.dart', '_safeInit'),
        contains(
          "_safeInit('$name',()=>$name.init(createLocalRepository,WidgetService.refresh))",
        ),
      );
    }
    for (final file in [bg, shortcut]) {
      expect(_calls(file, 'repository'), [
        'repository(getProfileMap:()=>profile.toMap())',
      ]);
      expect(
        _compact(_unit(file)),
        contains(
          'init(HeadlessRepositoryFactoryrepository,HeadlessWidgetRefreshrefreshWidget)',
        ),
      );
      expect(_calls(file, 'refreshWidget'), [
        'refreshWidget(repository(getProfileMap:()=>profile.toMap()))',
      ]);
    }
    expect(
      _calls(bg, 'run'),
      contains("run(repository,refreshWidget,syncOnly:mode=='sync')"),
    );
    expect(
      _calls(bg, '_refreshWidgetSnapshot'),
      List.filled(2, '_refreshWidgetSnapshot(profile,repository,refreshWidget)'),
    );
    expect(
      _calls(shortcut, 'run'),
      contains(
        'run(id,Duration(milliseconds:milliseconds),repository,refreshWidget)',
      ),
    );
    expect(_calls(shortcut, '_sync'), [
      '_sync(task,repository,refreshWidget)',
    ]);
    expect(_calls(shortcut, '_headless'), [
      '_headless(task,paired,resetGen,repository,refreshWidget)',
    ]);
    expect(
      _calls(shortcut, '_derive'),
      List.filled(2, '_derive(task,resetGen,repository,refreshWidget)'),
    );
  });

  test('both_zone_calls_forward_the_original_anchors', () {
    final fields =
        (_unit(_repo).declarations.whereType<ClassDeclaration>().first.body
                as BlockClassBody)
            .members
            .whereType<FieldDeclaration>();
    expect(fields.map(_compact), contains('finalTrainingZonestrainingZones;'));
    expect(_calls(_repo, 'trainingZones'), [
      'trainingZones(age:_profileAge(),deviceFamily:deviceFamily,observedCeilingBpm:a.observedCeilingBpm,restingHrHistory:a.restingHrHistory,manualZoneLowerBpm:manualZoneBoundsFromProfile(getProfileMap()),enteredMaxHr:enteredMaxHrFromProfile(getProfileMap()))',
      'trainingZones(age:_profileAge(),deviceFamily:family,observedCeilingBpm:ceiling?.bpm,restingHrHistory:rhrHistory,manualZoneLowerBpm:manualZoneBpm,enteredMaxHr:enteredMaxHrFromProfile(getProfileMap()))',
    ]);
  });
}

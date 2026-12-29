import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

String _compact(AstNode node) => node.toSource().replaceAll(RegExp(r'\s+'), '');

bool _ordered(String code, List<String> calls) {
  var at = 0;
  for (final call in calls) {
    final i = code.indexOf(call, at);
    if (i < 0) return false;
    at = i + call.length;
  }
  return true;
}

bool _noOpenerOrTransaction(String source) => !RegExp(
  r'openDatabase\(|LocalDb\.instance|\.(?:scopedTransaction|transaction)\(',
).hasMatch(source);

void main() {
  test('reconcile_and_erase_parts_keep_transaction_ownership', () {
    CompilationUnit unit(String file) =>
        parseString(content: File('lib/data/$file').readAsStringSync()).unit;
    final parent = unit('db.dart');
    const parts = ['db_restore_reconcile.dart', 'db_erase.dart'];
    expect(
      parent.directives.whereType<PartDirective>().map(
        (d) => d.uri.stringValue,
      ),
      containsAll(parts),
    );
    for (final part in parts) {
      expect(
        _noOpenerOrTransaction(_compact(unit(part))),
        isTrue,
        reason: part,
      );
    }
    for (final probe in [
      'db.transaction(f)',
      'db.scopedTransaction(f)',
      'openDatabase(path)',
      'await LocalDb.instance',
    ]) {
      expect(_noOpenerOrTransaction(probe), isFalse);
    }
    final cls = parent.declarations.whereType<ClassDeclaration>().singleWhere(
      (c) => c.namePart.typeName.lexeme == 'LocalDb',
    );
    final methods = {
      for (final m
          in (cls.body as BlockClassBody).members
              .whereType<MethodDeclaration>())
        m.name.lexeme: _compact(m.body),
    };
    bool erase(String code) => _ordered(code, [
      'awaitdb.scopedTransaction((txn)async{',
      'await_rotateStoreIdentity(txn);',
      'await_ldbDeleteDays(txn,sorted,dayIds,',
      'returndeleted;',
    ]);
    final deletion = methods['deleteDays']!;
    expect(erase(deletion), isTrue);
    expect(
      erase(deletion.replaceFirst('_ldbDeleteDays(txn,', '_ldbDeleteDays(db,')),
      isFalse,
    );
    expect(
      methods['clearDerivedDays'],
      contains('db.scopedTransaction((txn)=>_ldbClearDerivedDays(txn,sorted))'),
    );
    expect(
      methods['wipeAll'],
      contains('_withReaderInvalidated(()=>_withCommitGate(_wipeAllLocked))'),
    );
    expect(
      _ordered(methods['_wipeAllLocked']!, [
        'await_ldbWipeTables(db)',
        'awaitdb.scopedTransaction((txn)async{',
        'await_ldbWipeRows(txn,rows)',
        'await_rotateStoreIdentity(txn)',
        'awaitmarkBuildLineIn(txn)',
        '});_markStoreReplaced();',
      ]),
      isTrue,
    );

    bool reconcile(String code) => _ordered(code, [
      'await_ldbRestoreRaces(db,removedBeforeWrite)',
      'await_ldbRestorePolicy(db,t,_ldbRestoreEditedKeys()[t],',
      'while(page.isNotEmpty)',
      'await_ldbRestoreOwners(src,t,page,sourceHasActivityDecisions)',
      'await_ldbCommitRestorePage(db,t,',
      'keepsLocal:policy.keepsLocal,',
      'prepare:(txn,queue)async{',
      'awaitpolicy.accept(txn,row,activityOwners,queue)',
      'awaitraces.accept(txn,t,row)',
      'awaitbulk.cleanup(',
      "progress?.phase='finishing';",
      'await_ldbFinishRestore(db,counts,',
      'db.scopedTransaction((tx)async{',
      'awaitActivityStore.markDayChanged(tx,',
      'finalwornOn=restoredWornOn;',
    ]);
    final merge = methods['_mergeFromDbFileBody']!;
    expect(reconcile(merge), isTrue);
    for (final probe in [
      '_ldbRestoreOwners(src,',
      'policy.accept(txn,',
      'races.accept(txn,',
    ]) {
      expect(
        reconcile(
          merge.replaceFirst(probe, probe.replaceAll(RegExp('txn|src'), 'db')),
        ),
        isFalse,
      );
    }
  });
}

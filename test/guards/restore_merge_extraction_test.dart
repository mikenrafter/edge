import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

String _compact(AstNode node) => node.toSource().replaceAll(RegExp(r'\s+'), '');

bool _ordered(String source, List<String> steps) {
  var at = 0;
  for (final step in steps) {
    final index = source.indexOf(step, at);
    if (index < 0) return false;
    at = index + step.length;
  }
  return true;
}

bool _handles(String body) => _ordered(body, [
  'finaldb=awaitinstance;',
  'finalsrc=awaitopenDatabase(path,readOnly:true);',
  '_ldbRestoreAttachment(db,src,path,',
  'insert:(txn,insertSql,lower,upper)=>txn.execute(insertSql,[lower,upper])',
  'awaitbulk.attach();',
  'awaitdb.scopedTransaction(',
  'awaitbulk.detach();',
  'awaitdebugBeforeSourceReads?.call(src);',
  'awaitbulk.detach();',
  'await_ldbMergeRawArchive(src,db,',
  'awaitbulk.detach();',
  'awaitbulk.merge(t)',
  'awaitbulk.detach();',
  'await_ldbRestorePages(src,t,tolerant:tolerant)',
  'await_ldbPrimaryKeyColumns(db,t)',
  'await_ldbCommitRestorePage(db,t,',
  'prepare:(txn,',
  'awaitSubstrateArchive.restoreRows(txn,src,',
  'await_ldbTakeOverSnapshots(db,src,',
  'awaitbulk.cleanup(',
]);

void main() {
  test('merge_pages_keep_parent_gates_and_handles', () {
    final parent = parseString(
      content: File('lib/data/db.dart').readAsStringSync(),
    ).unit;
    const part = 'db_restore_merge.dart';
    expect(
      parent.directives.whereType<PartDirective>().map(
        (d) => d.uri.stringValue,
      ),
      contains(part),
    );
    final methods = parent.declarations
        .whereType<ClassDeclaration>()
        .singleWhere((node) => node.namePart.typeName.lexeme == 'LocalDb')
        .body;
    final source = _compact(methods);
    expect(
      _ordered(source, [
        '_mergeFromDbFile(Stringpath,',
        '_withReaderInvalidated(()=>_mergeFromDbFileImpl(path,',
        'varpageCommitted=false;',
        'await_mergeFromDbFileBody(path,',
        'if(!pageCommitted)await_rotateStoreIdentity(txn);',
        'awaitdebugBeforePageCommit?.call(txn);',
        'onPageCommitted:(){if(!pageCommitted){',
        'pageCommitted=true;_markStoreReplaced();}',
        'finally{if(pageCommitted){',
        "await(awaitinstance).delete('day_checkpoint')",
      ]),
      isTrue,
    );
    final body = source.substring(
      source.indexOf('_mergeFromDbFileBody(Stringpath,'),
    );
    expect(_handles(body), isTrue);
    for (final pair in [
      ('_ldbRestoreAttachment(db,src,', '_ldbRestoreAttachment(src,db,'),
      ('_ldbMergeRawArchive(src,db,', '_ldbMergeRawArchive(db,src,'),
      ('_ldbRestorePages(src,t,tolerant:tolerant)', '_ldbRestorePages(db,t,tolerant:tolerant)'),
      ('_ldbTakeOverSnapshots(db,src,', '_ldbTakeOverSnapshots(src,db,'),
      ('_ldbCommitRestorePage(db,t,', '_ldbCommitRestorePage(src,t,'),
      ('txn.execute(insertSql,', 'db.execute(insertSql,'),
      ('restoreRows(txn,src,', 'restoreRows(db,src,'),
    ]) {
      expect(
        _handles(body.replaceFirst(pair.$1, pair.$2)),
        isFalse,
        reason: pair.$1,
      );
    }

    final unit = parseString(
      content: File('lib/data/$part').readAsStringSync(),
    ).unit;
    final helpers = {
      for (final f in unit.declarations.whereType<FunctionDeclaration>())
        f.name.lexeme: _compact(f),
    };
    for (final name in [
      '_ldbMergeRawArchive',
      '_ldbRestoreAttachment',
      '_ldbCommitRestorePage',
      '_ldbTakeOverSnapshots',
    ]) {
      expect(
        _ordered(helpers[name]!, [
          'awaitdb.scopedTransaction((txn)async{',
          'awaitbeforePageCommit(txn);',
          '});onPageCommitted();',
        ]),
        isTrue,
        reason: name,
      );
      expect(helpers[name]!.split('scopedTransaction('), hasLength(2));
    }
    final code = _compact(unit);
    expect(code, isNot(contains('openDatabase(')));
    expect(code, isNot(contains('LocalDb.instance')));
    expect(code, isNot(contains('.transaction(')));
    expect(code, contains("db.execute('ATTACHDATABASE?ASimp',[path])"));
    expect(code, contains("db.execute('DETACHDATABASEimp')"));
    expect(code, contains('awaitinsert(txn,insertSql,lower,upper);'));
    expect(code, contains('awaitprepare(txn,'));
    expect(code, contains('await_ldbCountChangingRows(txn,t,'));
    expect(code, contains('constchunkOps=4000;'));
    expect(code, contains('constchunkRows=25000;'));
  });
}

import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/app_owners.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final owners = buildOwners();
  tearDownAll(owners.close);
  await testMain();
}

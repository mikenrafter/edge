import 'package:flutter/material.dart';

import 'theme.dart';

/// The question asked before a back gesture throws typed input away. True only
/// when the user chose to discard.
Future<bool> confirmDiscard(
  BuildContext c, {
  required String title,
  required String cancel,
  required String discard,
}) async =>
    await showDialog<bool>(
      context: c,
      animationStyle: sheetMotion(c),
      builder: (dc) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dc, false),
            child: Text(cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dc, true),
            child: Text(discard),
          ),
        ],
      ),
    ) ??
    false;

// The athlete type screens' words, handed down by whoever opens them.
import 'package:flutter/widgets.dart' show BuildContext;

import '../../days/core/athlete_type.dart';

/// Reads the texts for a context, so an open screen follows a language change.
typedef AthleteTextsOf = AthleteTexts Function(BuildContext c);

class AthleteTexts {
  const AthleteTexts({
    required this.title,
    required this.failedTitle,
    required this.failedBody,
    required this.tryAgain,
    required this.share,
    required this.shareFailed,
    required this.noneTitle,
    required this.noneBody,
    required this.line,
    required this.readings,
    required this.axis,
    required this.high,
    required this.low,
    required this.needs,
    required this.closest,
    required this.window,
  });

  final String title, failedTitle, failedBody, tryAgain, share, shareFailed;
  final String noneTitle, readings, high, low, window;

  /// Under "no type yet": how many of the three are measured.
  final String Function(int measured) noneBody;
  final String Function(AthleteType type) line;

  /// An axis' name, and what a missing one still needs.
  final String Function(AthleteAxis axis) axis, needs;

  /// The axis nearest its line, by its name.
  final String Function(String axis) closest;
}

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../days/core/favorite_activities.dart';
import '../../l10n/app_localizations.dart';
import '../grammar.dart';
import '../theme.dart';
import 'catalogue.dart';

export '../../days/core/favorite_activities.dart' show FavoriteActivityKeys;

/// A preview can become live in place, or switch to another binding. Always
/// detach from the source that was actually subscribed.
mixin FavoriteActivityListener<W extends StatefulWidget> on State<W> {
  FavoriteActivityKeys? get favoriteSource;
  FavoriteActivityKeys? _listening;

  void _onFavorites() {
    if (mounted) setState(() {});
  }

  void _bind() {
    final source = favoriteSource;
    if (identical(_listening, source)) return;
    _listening?.removeListener(_onFavorites);
    _listening = source;
    source?.addListener(_onFavorites);
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(W oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bind();
  }

  @override
  void dispose() {
    _listening?.removeListener(_onFavorites);
    super.dispose();
  }
}

List<Activity> resolveFavoriteActivities(List<String> keys) => [
  for (final key in canonicalFavoriteKeys(keys)) activityByName(key)!,
];

/// The three quick tiles on the Activity › For you tab: user favorites first
/// (in order), padded with non-duplicate defaults from [quickStart] up to 3.
List<Activity> forYouQuickActivities(List<Activity> favorites) {
  const count = 3;
  final seen = <String>{};
  final out = <Activity>[];
  for (final a in favorites) {
    if (out.length >= count) break;
    if (seen.add(a.typeKey)) out.add(a);
  }
  for (final a in quickStart) {
    if (out.length >= count) break;
    if (seen.add(a.typeKey)) out.add(a);
  }
  return out;
}

/// Shared star toggle used on catalogue rows and the activity setup bar.
class FavoriteStarButton extends StatelessWidget {
  final Activity activity;
  final bool favorite;
  final VoidCallback onTap;

  const FavoriteStarButton({
    super.key,
    required this.activity,
    required this.favorite,
    required this.onTap,
  });

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = AppLocalizations.of(c);
    final name = activity.displayName(c);
    return Pressable(
      onTap: onTap,
      semanticLabel: favorite
          ? (l?.activityRemoveFavoriteLabel(name) ??
              'Remove $name from favorites')
          : (l?.activityAddFavoriteLabel(name) ?? 'Add $name to favorites'),
      child: SizedBox(
        width: S.tap,
        height: S.tap,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            decoration: favorite
                ? BoxDecoration(
                    color: p.wash(C.yellow),
                    shape: BoxShape.circle,
                  )
                : null,
            child: Icon(
              LucideIcons.star,
              size: 18,
              color: favorite ? p.on(C.yellow) : p.ink3,
            ),
          ),
        ),
      ),
    );
  }
}

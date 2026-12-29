typedef Directive = (String from, String kind, String to);
typedef Dependency = (String kind, String target);

final class ExactCallers {
  const ExactCallers({required this.direct, this.visibleRoutes = const []});
  final Set<(String source, String kind)> direct;
  final List<List<Directive>> visibleRoutes;
}

final class ClosedLocal {
  const ClosedLocal(this.rows);
  final Map<String, Set<Dependency>> rows;
}

final class MainEntry {
  const MainEntry({
    required this.path,
    required this.decision,
    required this.callers,
    required this.dependencies,
  });
  final String path, decision;
  final ExactCallers callers;
  final ClosedLocal dependencies;
}

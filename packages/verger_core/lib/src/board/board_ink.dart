import '../domain/ink.dart';
import 'board_geometry.dart';

/// Trait libre sur le tableau (écriture au stylet pas encore transformée en
/// carte). Le trait est enregistré par rapport à son coin [origin] (en
/// unités du tableau) : ses coordonnées restent petites, comme celles
/// d'une note.
final class BoardStroke {
  const BoardStroke({
    required this.id,
    required this.origin,
    required this.stroke,
    required this.createdAt,
    this.lessonId,
  });

  /// Trait donné en coordonnées du tableau, ramené à son coin.
  factory BoardStroke.fromAbsolute(
    String id,
    InkStroke absolute,
    DateTime createdAt, {
    String? lessonId,
  }) {
    final b = absolute.bounds;
    return BoardStroke(
      id: id,
      origin: BoardPoint(b.left, b.top),
      stroke: absolute.translate(-b.left, -b.top),
      createdAt: createdAt,
      lessonId: lessonId,
    );
  }

  /// Tableau de leçon où le trait est écrit ; `null` : tableau principal.
  final String? lessonId;

  final String id;
  final BoardPoint origin;

  /// Trait relatif à [origin].
  final InkStroke stroke;
  final DateTime createdAt;

  /// Trait en coordonnées du tableau.
  InkStroke get absolute => stroke.translate(origin.x, origin.y);

  /// Rectangle englobant, en coordonnées du tableau.
  BoardRect get bounds {
    final b = stroke.bounds;
    return BoardRect(
      origin.x + b.left,
      origin.y + b.top,
      b.right - b.left,
      b.bottom - b.top,
    );
  }
}

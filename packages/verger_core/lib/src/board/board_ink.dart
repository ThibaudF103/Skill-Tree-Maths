import 'dart:math' as math;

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

/// Trait [stroke] écrit sur le tableau par-dessus une carte, ramené dans
/// les coordonnées de sa partie écrite (la note-verso, sur une page de
/// note) : la carte montre l'écriture [ink] à l'échelle de sa zone [area]
/// (« contenir », centrée, avec la marge de la partie écrite) ; sans
/// écriture encore, à l'échelle 1, la marge [margin] en haut à gauche.
/// Les points restent dans les bornes d'une page de note.
InkStroke strokeIntoCard(
  InkStroke stroke,
  BoardRect area,
  InkDrawing? ink, {
  double margin = 12,
}) {
  final b = ink?.bounds;
  var k = 1.0;
  var ox = area.x - margin, oy = area.y - margin;
  if (b != null) {
    final w = b.right + b.left, h = b.bottom + b.top;
    if (w > 0 && h > 0) {
      k = math.min(area.width / w, area.height / h);
      ox = area.x + (area.width - w * k) / 2;
      oy = area.y + (area.height - h * k) / 2;
    }
  }
  double clampX(double v) =>
      v.clamp(-InkDrawing.pageWidth, 2 * InkDrawing.pageWidth);
  double clampY(double v) =>
      v.clamp(-InkDrawing.pageWidth, InkDrawing.maxHeight);
  return InkStroke(
    points: [
      for (final p in stroke.points)
        (
          x: clampX((p.x - ox) / k),
          y: clampY((p.y - oy) / k),
          pressure: p.pressure,
        ),
    ],
    color: stroke.color,
    width: (stroke.width / k).clamp(0.1, InkDrawing.maxStrokeWidth),
    tool: stroke.tool,
  );
}

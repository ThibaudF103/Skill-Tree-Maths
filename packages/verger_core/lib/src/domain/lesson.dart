import '../board/board_geometry.dart';

/// Tableau de leçon (« LP 12 : Ondes acoustiques », « Montage 5 :
/// Interférences »…) : un tableau qui ne contient que des références à des
/// cartes, pour préparer un plan. Une carte n'y est jamais déplacée : sa
/// place officielle reste sa région du tableau principal.
final class Lesson {
  const Lesson({
    required this.id,
    required this.title,
    required this.sortIndex,
    required this.createdAt,
    this.description,
  });

  final String id;
  final String title;

  /// Description facultative (objectifs, niveau…).
  final String? description;

  /// Rang dans la liste des leçons.
  final int sortIndex;
  final DateTime createdAt;
}

/// Référence d'une carte sur un tableau de leçon : la carte [itemId] posée
/// en [position] (coordonnées propres au tableau de la leçon), avec une
/// annotation libre facultative.
final class LessonRef {
  const LessonRef({
    required this.lessonId,
    required this.itemId,
    required this.position,
    this.note,
  });

  final String lessonId;
  final String itemId;
  final BoardPoint position;
  final String? note;
}

/// Places de nouvelles références de tailles [sizes], en rangées de
/// [columns] cases : à partir de [at] s'il est donné, sinon sous les
/// références déjà posées ([taken] : leurs rectangles), ou en (0, 0) sur un
/// tableau vide. Les cases ont la taille de la plus grande des nouvelles
/// cartes (les rangées sont espacées selon la plus haute) ; une case qui
/// recouvrirait une référence existante est sautée. Déterministe.
List<BoardPoint> placeLessonRefs(
  List<BoardRect> taken,
  List<BoardSize> sizes, {
  BoardPoint? at,
  double gap = 24,
  int columns = 4,
}) {
  if (sizes.isEmpty) return const [];
  final cellW = sizes.map((s) => s.width).reduce((a, b) => a > b ? a : b);
  final cellH = sizes.map((s) => s.height).reduce((a, b) => a > b ? a : b);
  var x0 = 0.0, y0 = 0.0;
  if (at != null) {
    x0 = at.x;
    y0 = at.y;
  } else if (taken.isNotEmpty) {
    y0 = taken.map((r) => r.bottom).reduce((a, b) => a > b ? a : b) + gap * 2;
    x0 = taken.map((r) => r.x).reduce((a, b) => a < b ? a : b);
  }
  final placed = <BoardRect>[...taken];
  final result = <BoardPoint>[];
  var slot = 0;
  for (final size in sizes) {
    while (true) {
      final p = BoardPoint(
        x0 + (slot % columns) * (cellW + gap),
        y0 + (slot ~/ columns) * (cellH + gap),
      );
      slot++;
      final rect = BoardRect.at(p, size.width, size.height);
      final halo = rect.inflate(gap / 2 - 1e-6);
      if (placed.any(halo.overlaps)) continue;
      placed.add(rect);
      result.add(p);
      break;
    }
  }
  return result;
}

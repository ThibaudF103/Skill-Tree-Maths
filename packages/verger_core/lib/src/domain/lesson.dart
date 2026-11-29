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

/// Place libre pour [count] nouvelles références de taille [cardWidth] ×
/// [cardHeight], sous celles déjà posées ([taken] : leurs rectangles), en
/// rangées de [columns] cartes à partir de ([left], [top]) si le tableau
/// est vide. Déterministe.
List<BoardPoint> placeLessonRefs(
  List<BoardRect> taken,
  int count, {
  double cardWidth = 220,
  double cardHeight = 96,
  double gap = 24,
  int columns = 4,
  double left = 0,
  double top = 0,
}) {
  var y = top;
  var x0 = left;
  if (taken.isNotEmpty) {
    y = taken.map((r) => r.bottom).reduce((a, b) => a > b ? a : b) + gap * 2;
    x0 = taken.map((r) => r.x).reduce((a, b) => a < b ? a : b);
  }
  return [
    for (var k = 0; k < count; k++)
      BoardPoint(
        x0 + (k % columns) * (cardWidth + gap),
        y + (k ~/ columns) * (cardHeight + gap),
      ),
  ];
}

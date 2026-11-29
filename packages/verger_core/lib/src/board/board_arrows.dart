import 'dart:math' as math;

import '../domain/item_link.dart';
import 'board_geometry.dart';

/// Flèche d'un lien entre deux cartes du tableau : courbe de Bézier
/// quadratique de [start] (bord de la carte source) à [end] (bord de la
/// carte cible), qui s'écarte de la ligne droite selon le type du lien :
/// deux liens de types différents entre les mêmes cartes ne se confondent
/// pas.
final class BoardArrow {
  const BoardArrow({
    required this.link,
    required this.start,
    required this.end,
    required this.control,
  });

  final ItemLink link;
  final BoardPoint start;
  final BoardPoint end;
  final BoardPoint control;

  /// Courbure (fraction de la longueur, côté gauche positif) par type.
  static double bendOf(ItemLinkType type) => switch (type) {
    ItemLinkType.prerequisite => 0.12,
    ItemLinkType.caseOf => -0.15,
    ItemLinkType.seeAlso => 0,
  };

  /// Rectangle englobant (la courbe reste dans le triangle de ses points).
  BoardRect get bounds {
    final left = math.min(start.x, math.min(end.x, control.x));
    final top = math.min(start.y, math.min(end.y, control.y));
    final right = math.max(start.x, math.max(end.x, control.x));
    final bottom = math.max(start.y, math.max(end.y, control.y));
    return BoardRect(left, top, right - left, bottom - top);
  }

  /// À dessiner : la flèche touche la zone [view].
  bool visibleIn(BoardRect view) => bounds.inflate(1).overlaps(view);

  /// Point de la courbe au paramètre [t] (0 : départ, 1 : arrivée).
  BoardPoint pointAt(double t) {
    final u = 1 - t;
    return BoardPoint(
      u * u * start.x + 2 * u * t * control.x + t * t * end.x,
      u * u * start.y + 2 * u * t * control.y + t * t * end.y,
    );
  }

  /// Direction d'arrivée (unitaire), pour la pointe de la flèche.
  ({double dx, double dy}) get endDirection {
    final dx = end.x - control.x, dy = end.y - control.y;
    final length = math.sqrt(dx * dx + dy * dy);
    return length == 0 ? (dx: 1, dy: 0) : (dx: dx / length, dy: dy / length);
  }

  /// Distance de [p] à la courbe (approchée par 24 segments) : pour
  /// toucher une flèche.
  double distanceTo(BoardPoint p) {
    var best = double.infinity;
    var a = start;
    for (var k = 1; k <= 24; k++) {
      final b = pointAt(k / 24);
      best = math.min(best, _segment(p, a, b));
      a = b;
    }
    return best;
  }

  static double _segment(BoardPoint p, BoardPoint a, BoardPoint b) {
    final dx = b.x - a.x, dy = b.y - a.y;
    final len2 = dx * dx + dy * dy;
    final t = len2 == 0
        ? 0.0
        : (((p.x - a.x) * dx + (p.y - a.y) * dy) / len2).clamp(0.0, 1.0);
    final x = a.x + t * dx - p.x, y = a.y + t * dy - p.y;
    return math.sqrt(x * x + y * y);
  }
}

/// Flèche de [link] entre les cartes [from] et [to] ; `null` si elles se
/// chevauchent (rien à relier visiblement).
BoardArrow? boardArrow(ItemLink link, BoardRect from, BoardRect to) {
  final a = _center(from), b = _center(to);
  final start = _exit(from, a, b), end = _exit(to, b, a);
  if (start == null || end == null || from.overlaps(to)) return null;
  final dx = end.x - start.x, dy = end.y - start.y;
  final bend = BoardArrow.bendOf(link.type);
  // Perpendiculaire (à gauche du sens de la flèche).
  final control = BoardPoint(
    (start.x + end.x) / 2 - dy * bend,
    (start.y + end.y) / 2 + dx * bend,
  );
  return BoardArrow(link: link, start: start, end: end, control: control);
}

/// Flèches de [links] dont les deux cartes sont dans [cards], des types
/// [types], qui touchent [view] (toutes si `null`).
List<BoardArrow> boardArrows(
  Iterable<ItemLink> links,
  Map<String, BoardRect> cards, {
  Set<ItemLinkType> types = const {...ItemLinkType.values},
  BoardRect? view,
}) => [
  for (final l in links)
    if (types.contains(l.type))
      if (cards[l.fromId] case final from?)
        if (cards[l.toId] case final to?)
          if (boardArrow(l, from, to) case final arrow?)
            if (view == null || arrow.visibleIn(view)) arrow,
];

BoardPoint _center(BoardRect r) =>
    BoardPoint(r.x + r.width / 2, r.y + r.height / 2);

/// Sortie du rectangle [r] sur la demi-droite de son centre [c] vers [t].
BoardPoint? _exit(BoardRect r, BoardPoint c, BoardPoint t) {
  final dx = t.x - c.x, dy = t.y - c.y;
  if (dx == 0 && dy == 0) return null;
  final sx = dx == 0 ? double.infinity : (r.width / 2) / dx.abs();
  final sy = dy == 0 ? double.infinity : (r.height / 2) / dy.abs();
  final s = math.min(1.0, math.min(sx, sy));
  return BoardPoint(c.x + s * dx, c.y + s * dy);
}

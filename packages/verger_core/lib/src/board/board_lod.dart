import 'dart:math' as math;

import '../domain/ink.dart';
import '../domain/item_link.dart';
import 'board_arrows.dart';
import 'board_geometry.dart';

/// Décisions de niveau de détail du tableau selon le zoom (fonctions pures,
/// testées sans écran).
abstract final class BoardLod {
  /// En dessous : vue de loin (titres des régions, cartes en blocs, flèches
  /// regroupées par paires de régions).
  static const farBelow = 0.35;

  /// À partir de : rendu LaTeX des cartes.
  static const latexFrom = 0.7;

  /// En dessous : l'écriture libre n'est plus dessinée (illisible).
  static const inkHiddenBelow = 0.08;

  /// Écriture simplifiée (moins de points) en dessous de ce zoom.
  static const inkSimplifiedBelow = farBelow;

  /// Flèches regroupées par paires de régions en dessous de ce zoom.
  static bool aggregateArrows(double scale) => scale < farBelow;

  static bool inkVisible(double scale) => scale >= inkHiddenBelow;

  /// Paliers de zoom du dessin (facteur 1,25) : le dessin ne se reconstruit
  /// qu'en changeant de palier ; ses décisions portent sur le palier.
  static double stepped(double scale) =>
      math.pow(1.25, (math.log(scale) / math.log(1.25)).floor()).toDouble();

  /// Tolérance de simplification de l'écriture, en unités du tableau : un
  /// demi-pixel à l'écran au palier [scale] ; 0 (aucune) de près.
  static double inkTolerance(double scale) =>
      scale >= inkSimplifiedBelow ? 0 : 0.5 / scale;
}

/// Le trait [stroke] avec moins de points (Douglas-Peucker, [tolerance] en
/// unités du trait) : même allure à l'écran, dessin plus léger de loin.
InkStroke simplifyStroke(InkStroke stroke, double tolerance) {
  final points = stroke.points;
  if (tolerance <= 0 || points.length <= 2) return stroke;
  final keep = List<bool>.filled(points.length, false)
    ..[0] = true
    ..[points.length - 1] = true;
  final stack = <(int, int)>[(0, points.length - 1)];
  while (stack.isNotEmpty) {
    final (first, last) = stack.removeLast();
    var index = -1;
    var worst = tolerance;
    final a = points[first], b = points[last];
    for (var i = first + 1; i < last; i++) {
      final d = _distance(points[i], a, b);
      if (d > worst) {
        worst = d;
        index = i;
      }
    }
    if (index >= 0) {
      keep[index] = true;
      stack
        ..add((first, index))
        ..add((index, last));
    }
  }
  return InkStroke(
    points: [
      for (final (i, p) in points.indexed)
        if (keep[i]) p,
    ],
    color: stroke.color,
    width: stroke.width,
    tool: stroke.tool,
  );
}

double _distance(InkPoint p, InkPoint a, InkPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final len2 = dx * dx + dy * dy;
  final t = len2 == 0
      ? 0.0
      : (((p.x - a.x) * dx + (p.y - a.y) * dy) / len2).clamp(0.0, 1.0);
  final x = a.x + t * dx - p.x, y = a.y + t * dy - p.y;
  return math.sqrt(x * x + y * y);
}

/// Flèche regroupée de loin : tous les liens d'un type entre les cartes de
/// deux régions, en une flèche entre les régions, avec leur nombre.
final class AggregatedArrow {
  const AggregatedArrow({
    required this.fromRegion,
    required this.toRegion,
    required this.type,
    required this.count,
    required this.arrow,
  });

  final String fromRegion;
  final String toRegion;
  final ItemLinkType type;
  final int count;

  /// Géométrie, entre les rectangles des deux régions.
  final BoardArrow arrow;
}

/// Regroupe [links] par paires de régions et par type : la région d'une
/// carte est l'ancêtre de profondeur [depth] de son nœud (ou le nœud même
/// s'il est moins profond). Les liens internes à une région, ou dont une
/// carte est inconnue, sont ignorés. Seules les flèches qui touchent
/// [view] sont gardées (toutes si `null`). Ordre déterministe.
List<AggregatedArrow> aggregateLinks(
  Iterable<ItemLink> links, {
  required Map<String, String> nodeOfItem,
  required Map<String, String?> parentOf,
  required Map<String, BoardRect> regions,
  int depth = 1,
  Set<ItemLinkType> types = const {...ItemLinkType.values},
  BoardRect? view,
}) {
  final depthOf = <String, int>{};
  int levelOf(String id) =>
      depthOf[id] ??= parentOf[id] == null ? 0 : levelOf(parentOf[id]!) + 1;
  final regionCache = <String, String>{};
  String regionOf(String node) => regionCache[node] ??= () {
    var current = node;
    while (levelOf(current) > depth && parentOf[current] != null) {
      current = parentOf[current]!;
    }
    return current;
  }();

  final counts = <(String, String, ItemLinkType), int>{};
  for (final l in links) {
    if (!types.contains(l.type)) continue;
    final a = nodeOfItem[l.fromId], b = nodeOfItem[l.toId];
    if (a == null || b == null) continue;
    final ra = regionOf(a), rb = regionOf(b);
    if (ra == rb) continue;
    // « Voir aussi » : sans sens, une seule flèche par paire.
    final key = l.type == ItemLinkType.seeAlso && ra.compareTo(rb) > 0
        ? (rb, ra, l.type)
        : (ra, rb, l.type);
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final keys = counts.keys.toList()
    ..sort((x, y) {
      final c = x.$1.compareTo(y.$1);
      if (c != 0) return c;
      final d = x.$2.compareTo(y.$2);
      return d != 0 ? d : x.$3.index.compareTo(y.$3.index);
    });
  return [
    for (final k in keys)
      if (regions[k.$1] case final from?)
        if (regions[k.$2] case final to?)
          if (boardArrow((fromId: k.$1, toId: k.$2, type: k.$3), from, to)
              case final arrow?)
            if (view == null || arrow.visibleIn(view))
              AggregatedArrow(
                fromRegion: k.$1,
                toRegion: k.$2,
                type: k.$3,
                count: counts[k]!,
                arrow: arrow,
              ),
  ];
}

/// Correspondance entre le tableau (rectangle [bounds]) et un plan réduit
/// de taille [width] × [height], proportions gardées, centré.
final class MinimapTransform {
  MinimapTransform(this.bounds, this.width, this.height)
    : scale = bounds.width <= 0 || bounds.height <= 0
          ? 1
          : math.min(width / bounds.width, height / bounds.height),
      _dx = 0,
      _dy = 0 {
    _dx = (width - bounds.width * scale) / 2;
    _dy = (height - bounds.height * scale) / 2;
  }

  final BoardRect bounds;
  final double width;
  final double height;

  /// Plan par unité du tableau.
  final double scale;
  double _dx, _dy;

  /// Point du plan d'un point du tableau.
  BoardPoint toMap(BoardPoint p) => BoardPoint(
    _dx + (p.x - bounds.x) * scale,
    _dy + (p.y - bounds.y) * scale,
  );

  /// Rectangle du plan d'un rectangle du tableau.
  BoardRect rectToMap(BoardRect r) {
    final p = toMap(r.topLeft);
    return BoardRect(p.x, p.y, r.width * scale, r.height * scale);
  }

  /// Point du tableau d'un point du plan (toucher, glisser).
  BoardPoint toBoard(BoardPoint p) => BoardPoint(
    bounds.x + (p.x - _dx) / scale,
    bounds.y + (p.y - _dy) / scale,
  );
}

/// Résultat d'une recherche sur le tableau.
typedef BoardSearchHit = ({String id, String title, bool isRegion, int score});

/// Recherche [query] dans les titres (sans accents ni casse) : d'abord les
/// titres qui commencent par la recherche, puis ceux dont un mot commence
/// par elle, puis ceux qui la contiennent ; à égalité, les plus courts.
/// Au plus [limit] résultats.
List<BoardSearchHit> searchBoard(
  String query, {
  Map<String, String> cards = const {},
  Map<String, String> regions = const {},
  int limit = 30,
}) {
  final q = foldTitle(query).trim();
  if (q.isEmpty) return const [];
  int? scoreOf(String title) {
    final t = foldTitle(title);
    if (t.startsWith(q)) return 0;
    if (t.contains(' $q') || t.contains("'$q") || t.contains('-$q')) {
      return 1;
    }
    if (t.contains(q)) return 2;
    return null;
  }

  final hits = <BoardSearchHit>[
    for (final MapEntry(key: id, value: title) in regions.entries)
      if (scoreOf(title) case final s?)
        (id: id, title: title, isRegion: true, score: s),
    for (final MapEntry(key: id, value: title) in cards.entries)
      if (scoreOf(title) case final s?)
        (id: id, title: title, isRegion: false, score: s),
  ];
  hits.sort((a, b) {
    final s = a.score.compareTo(b.score);
    if (s != 0) return s;
    final l = a.title.length.compareTo(b.title.length);
    return l != 0 ? l : a.title.compareTo(b.title);
  });
  return hits.take(limit).toList();
}

/// Titre sans accents ni casse, ni `$` de formule : pour comparer.
String foldTitle(String title) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyy';
  final buffer = StringBuffer();
  for (final rune in title.toLowerCase().replaceAll(r'$', '').runes) {
    final c = String.fromCharCode(rune);
    final i = from.indexOf(c);
    if (c == 'œ') {
      buffer.write('oe');
    } else if (c == 'æ') {
      buffer.write('ae');
    } else if (i >= 0 && i < to.length) {
      buffer.write(to[i]);
    } else {
      buffer.write(c);
    }
  }
  return buffer.toString();
}

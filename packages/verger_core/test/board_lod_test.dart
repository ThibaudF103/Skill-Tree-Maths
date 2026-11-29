import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';

import 'board_fixtures.dart';

void main() {
  group('niveaux de détail', () {
    test('de loin : flèches regroupées, écriture simplifiée puis cachée', () {
      expect(BoardLod.aggregateArrows(0.2), isTrue);
      expect(BoardLod.aggregateArrows(0.5), isFalse);
      expect(BoardLod.inkVisible(0.05), isFalse);
      expect(BoardLod.inkVisible(0.1), isTrue);
      expect(BoardLod.inkTolerance(1), 0);
      expect(BoardLod.inkTolerance(0.1), closeTo(5, 1e-9));
      expect(BoardLod.stepped(1), closeTo(1, 1e-9));
      expect(BoardLod.stepped(1.3), closeTo(1.25, 1e-9));
      expect(BoardLod.stepped(0.081), lessThan(0.081));
    });

    test('simplifier un trait : moins de points, extrémités gardées', () {
      final stroke = InkStroke(
        points: [
          for (var k = 0; k <= 100; k++)
            (x: k.toDouble(), y: math.sin(k / 10) * 0.2, pressure: 0.5),
        ],
        color: 0xFF000000,
        width: 2,
      );
      final simple = simplifyStroke(stroke, 1);
      expect(simple.points.length, lessThan(10));
      expect(simple.points.first, stroke.points.first);
      expect(simple.points.last, stroke.points.last);
      // Une vraie courbe garde ses sommets.
      final zigzag = InkStroke(
        points: [
          for (var k = 0; k <= 10; k++)
            (x: k * 10.0, y: k.isEven ? 0 : 30, pressure: 0.5),
        ],
        color: 0,
        width: 2,
      );
      expect(simplifyStroke(zigzag, 1).points, hasLength(11));
      expect(identical(simplifyStroke(zigzag, 0), zigzag), isTrue);
    });
  });

  group('flèches regroupées par paires de régions', () {
    final parentOf = <String, String?>{
      'meca': null,
      'osc': 'meca',
      'libre': 'osc',
      'elec': null,
      'lc': 'elec',
    };
    final regions = {
      'meca': const BoardRect(0, 0, 1000, 800),
      'osc': const BoardRect(20, 80, 900, 600),
      'libre': const BoardRect(40, 160, 400, 300),
      'elec': const BoardRect(1200, 0, 800, 800),
      'lc': const BoardRect(1220, 80, 600, 400),
    };
    final nodeOfItem = {
      'a': 'libre',
      'b': 'libre',
      'c': 'osc',
      'x': 'lc',
      'y': 'lc',
    };

    test('un lien par type et par paire, compté ; internes ignorés', () {
      final links = <ItemLink>[
        (fromId: 'x', toId: 'a', type: ItemLinkType.caseOf),
        (fromId: 'y', toId: 'b', type: ItemLinkType.caseOf),
        (fromId: 'y', toId: 'c', type: ItemLinkType.caseOf),
        (fromId: 'a', toId: 'x', type: ItemLinkType.seeAlso),
        (fromId: 'y', toId: 'b', type: ItemLinkType.seeAlso),
        (fromId: 'a', toId: 'b', type: ItemLinkType.prerequisite),
        (fromId: 'a', toId: 'inconnue', type: ItemLinkType.prerequisite),
      ];
      final arrows = aggregateLinks(
        links,
        nodeOfItem: nodeOfItem,
        parentOf: parentOf,
        regions: regions,
        depth: 1,
      );
      expect(
        [for (final a in arrows) (a.fromRegion, a.toRegion, a.type, a.count)],
        [
          ('lc', 'osc', ItemLinkType.caseOf, 3),
          ('lc', 'osc', ItemLinkType.seeAlso, 2),
        ],
      );
      // Au niveau des arbres.
      final roots = aggregateLinks(
        links,
        nodeOfItem: nodeOfItem,
        parentOf: parentOf,
        regions: regions,
        depth: 0,
      );
      expect(roots.first.fromRegion, 'elec');
      expect(roots.first.toRegion, 'meca');
      // Types cachés, hors de la vue.
      expect(
        aggregateLinks(
          links,
          nodeOfItem: nodeOfItem,
          parentOf: parentOf,
          regions: regions,
          types: {ItemLinkType.prerequisite},
        ),
        isEmpty,
      );
      expect(
        aggregateLinks(
          links,
          nodeOfItem: nodeOfItem,
          parentOf: parentOf,
          regions: regions,
          view: const BoardRect(5000, 5000, 100, 100),
        ),
        isEmpty,
      );
    });
  });

  test('plan réduit : aller-retour entre le tableau et le plan', () {
    final map = MinimapTransform(
      const BoardRect(-500, 0, 4000, 2000),
      200,
      140,
    );
    expect(map.scale, 0.05);
    final p = map.toMap(const BoardPoint(-500, 0));
    expect(p, const BoardPoint(0, 20));
    final back = map.toBoard(map.toMap(const BoardPoint(1234, 567)));
    expect(back.x, closeTo(1234, 1e-9));
    expect(back.y, closeTo(567, 1e-9));
    expect(
      map.rectToMap(const BoardRect(-500, 0, 4000, 2000)),
      const BoardRect(0, 20, 200, 100),
    );
  });

  test('recherche : sans accents ni casse, début de titre d\'abord', () {
    final hits = searchBoard(
      'equation',
      cards: {
        'a': 'Équation de d\'Alembert',
        'b': 'Résoudre une équation différentielle',
        'c': 'Inéquations',
        'd': 'Oscillateur',
      },
      regions: {'r': 'Équations de Maxwell'},
    );
    expect(hits.map((h) => h.id), ['r', 'a', 'b', 'c']);
    expect(hits.first.isRegion, isTrue);
    expect(searchBoard('  ', cards: {'a': 'x'}), isEmpty);
    expect(foldTitle(r'Cœur $\omega$ Éé'), r'coeur \omega ee');
  });

  test('grand tableau (2 000 cartes, 300 régions, 5 000 traits) : mise en '
      'page, tri par la vue, regroupement des flèches', () {
    final random = math.Random(7);
    final nodes = <KnowledgeNode>[];
    for (var r = 0; r < 10; r++) {
      nodes.add(node('r$r', index: r));
      for (var s = 0; s < 29; s++) {
        nodes.add(node('r$r.s$s', parent: 'r$r', index: s));
      }
    }
    expect(nodes, hasLength(300));
    final leaves = [
      for (final n in nodes)
        if (n.parentId != null) n.id,
    ];
    final cards = [
      for (var k = 0; k < 2000; k++)
        item('c$k', leaves[k % leaves.length], index: k),
    ];
    final watch = Stopwatch()..start();
    final layout = layoutBoard(nodes, cards);
    final layoutTime = watch.elapsedMilliseconds;
    expect(layout.regions, hasLength(300));
    expect(layout.cards, hasLength(2000));

    final cardRects = {
      for (final c in cards) c.id: BoardRect.at(layout.cards[c.id]!, 220, 96),
    };
    final links = <ItemLink>[
      for (var k = 0; k < 3000; k++)
        (
          fromId: 'c${random.nextInt(2000)}',
          toId: 'c${random.nextInt(2000)}',
          type: ItemLinkType.values[k % 3],
        ),
    ].where((l) => l.fromId != l.toId);
    final bounds = layout.bounds!;
    final strokes = [
      for (var k = 0; k < 5000; k++)
        BoardStroke.fromAbsolute(
          's$k',
          InkStroke(
            points: [
              for (var p = 0; p < 20; p++)
                (
                  x: bounds.x + random.nextDouble() * bounds.width,
                  y: bounds.y + random.nextDouble() * bounds.height,
                  pressure: 0.5,
                ),
            ],
            color: 0,
            width: 3,
          ),
          t,
        ),
    ];
    // Une vue d'iPad au zoom 1 : peu de choses à dessiner.
    final view = BoardRect(bounds.x, bounds.y, 1180, 820);
    watch.reset();
    final visibleCards = [
      for (final r in cardRects.values)
        if (r.overlaps(view)) r,
    ];
    final arrows = boardArrows(links, cardRects, view: view);
    final visibleStrokes = [
      for (final s in strokes)
        if (s.bounds.overlaps(view)) s,
    ];
    final aggregated = aggregateLinks(
      links,
      nodeOfItem: {for (final c in cards) c.id: c.nodeId},
      parentOf: {for (final n in nodes) n.id: n.parentId},
      regions: layout.regions,
      depth: 1,
    );
    final queryTime = watch.elapsedMilliseconds;
    expect(visibleCards.length, lessThan(100));
    expect(arrows.length, lessThan(links.length));
    expect(visibleStrokes.length, lessThan(strokes.length));
    // Bien moins de flèches de loin que de liens.
    expect(aggregated.length, lessThan(links.length));
    expect(
      aggregated.fold(0, (n, a) => n + a.count),
      lessThan(links.length + 1),
    );
    // Bornes larges (machines lentes) : de l'ordre de la seconde au plus.
    expect(layoutTime, lessThan(5000));
    expect(queryTime, lessThan(2000));
  });
}

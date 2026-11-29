import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/features/board/board_canvas.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import 'test_app.dart';

void main() {
  group('niveaux de détail du dessin', () {
    final t = DateTime.utc(2026, 11, 2);
    final nodes = [
      for (var r = 0; r < 2; r++) ...[
        KnowledgeNode(id: 'r$r', title: 'Arbre $r', sortIndex: r, createdAt: t),
        for (var c = 0; c < 3; c++)
          KnowledgeNode(
            id: 'r$r.c$c',
            parentId: 'r$r',
            title: 'Chapitre $r.$c',
            sortIndex: c,
            createdAt: t,
          ),
      ],
    ];
    final items = [
      for (var k = 0; k < 60; k++)
        KnowledgeItem(
          id: 'i$k',
          nodeId: 'r${k % 2}.c${k % 3}',
          kind: ItemKind.definition,
          title: 'Carte $k',
          sortIndex: k,
          createdAt: t,
          updatedAt: t,
        ),
    ];
    final links = <ItemLink>[
      for (var k = 0; k < 20; k++)
        (
          fromId: 'i$k',
          toId: 'i${(k + 7) % 60}',
          type: ItemLinkType.values[k % 3],
        ),
    ];
    final layout = layoutBoard(nodes, items);
    final bounds = layout.bounds!;
    final strokes = [
      for (var k = 0; k < 30; k++)
        BoardStroke.fromAbsolute(
          's$k',
          InkStroke(
            points: [
              for (var p = 0; p < 30; p++)
                (
                  x: bounds.x + 40.0 * k + p * 3,
                  y: bounds.y + 100.0 + (p.isEven ? 0 : 6),
                  pressure: 0.5,
                ),
            ],
            color: 0xFF000000,
            width: 3,
          ),
          t,
        ),
    ];
    final scene = BoardScene.build(
      nodes: nodes,
      items: items,
      layout: layout,
      strokes: strokes,
    );

    Future<void> pumpAt(WidgetTester tester, double scale) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = TransformationController(
        Matrix4.identity()
          ..translateByDouble(
            -BoardScene.margin * scale,
            -BoardScene.margin * scale,
            0,
            1,
          )
          ..scaleByDouble(scale, scale, scale, 1),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InteractiveViewer(
              transformationController: controller,
              constrained: false,
              minScale: 0.01,
              boundaryMargin: const EdgeInsets.all(double.infinity),
              child: BoardCanvas(
                scene: scene,
                controller: controller,
                viewport: const Size(1000, 700),
                links: links,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('de près : cartes, écriture, flèches une à une', (
      tester,
    ) async {
      await pumpAt(tester, 1);
      expect(find.byType(BoardCard), findsWidgets);
      expect(find.byKey(const ValueKey('strokes')), findsOneWidget);
      expect(find.byKey(const ValueKey('aggregated arrows')), findsNothing);
    });

    testWidgets('de loin : blocs, écriture simplifiée, flèches regroupées', (
      tester,
    ) async {
      await pumpAt(tester, 0.2);
      expect(find.byType(BoardCard), findsNothing);
      expect(find.byKey(const ValueKey('blocks')), findsOneWidget);
      expect(find.byKey(const ValueKey('strokes')), findsOneWidget);
      expect(find.byKey(const ValueKey('arrows')), findsNothing);
      expect(find.byKey(const ValueKey('aggregated arrows')), findsOneWidget);
      // Titres des régions en grand.
      expect(find.text('Arbre 0'), findsOneWidget);
    });

    testWidgets('de très loin : plus d\'écriture du tout', (tester) async {
      await pumpAt(tester, 0.05);
      expect(find.byType(BoardCard), findsNothing);
      expect(find.byKey(const ValueKey('strokes')), findsNothing);
      expect(find.byKey(const ValueKey('aggregated arrows')), findsOneWidget);
    });
  });

  group('plan réduit et recherche', () {
    /// Deux arbres : « Mécanique » (trois cartes) et « Optique ».
    Future<void> seed(VergerStore store) async {
      final meca = await store.createNode(title: 'Mécanique');
      final optique = await store.createNode(title: 'Optique');
      for (final title in ['Pendule simple', 'Masse-ressort', 'Frottements']) {
        await store.createItem(
          nodeId: meca.id,
          kind: ItemKind.definition,
          title: title,
        );
      }
      await store.createItem(
        nodeId: optique.id,
        kind: ItemKind.definition,
        title: 'Loi de Snell-Descartes',
      );
    }

    Future<VergerStore> openBoard(WidgetTester tester) async {
      final store = await pumpTestApp(tester, seed: seed);
      await tester.tap(find.text('Tableau'));
      await settle(tester);
      return store;
    }

    testWidgets('le plan se masque et se réaffiche ; le toucher déplace la '
        'vue', (tester) async {
      await openBoard(tester);
      final minimap = find.byKey(const ValueKey('minimap'));
      expect(minimap, findsOneWidget);
      Matrix4 view() => tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .clone();
      final before = view();
      final map = tester.getRect(minimap);
      await tester.tapAt(map.topLeft + const Offset(10, 10));
      await settle(tester);
      expect(view(), isNot(before));

      await tester.tap(find.byTooltip('Masquer le plan'));
      await settle(tester);
      expect(minimap, findsNothing);
      await tester.tap(find.byTooltip('Afficher le plan'));
      await settle(tester);
      expect(minimap, findsOneWidget);
      await unmountTestApp(tester);
    });

    testWidgets('rechercher (sans accents) : la vue va à la carte, mise en '
        'évidence un instant', (tester) async {
      await openBoard(tester);
      await tester.tap(find.byTooltip('Rechercher une carte ou une région'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'snell descartes');
      await tester.pump();
      expect(find.text('Aucun résultat.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'loi de snell');
      await tester.pump();
      await tester.tap(find.text('Loi de Snell-Descartes').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      BoardCard card() => tester
          .widgetList<BoardCard>(find.byType(BoardCard))
          .firstWhere((c) => c.card.item.title == 'Loi de Snell-Descartes');
      expect(card().emphasized, isTrue);
      // Au centre de la vue.
      final rail = tester.getRect(find.byType(NavigationRail));
      final center = Offset(
        (rail.right + tester.view.physicalSize.width) / 2,
        tester.view.physicalSize.height / 2,
      );
      final at = tester.getCenter(find.text('Loi de Snell-Descartes'));
      expect((at - center).distance, lessThan(120));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(card().emphasized, isFalse);

      // Une région aussi.
      await tester.tap(find.byTooltip('Rechercher une carte ou une région'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'mecanique');
      await tester.pump();
      expect(find.text('Région'), findsOneWidget);
      await tester.tap(find.text('Région'));
      await settle(tester);
      expect(find.text('Mécanique'), findsOneWidget);
      await unmountTestApp(tester);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/features/board/board_canvas.dart';
import 'package:verger/features/items/item_detail_page.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import 'test_app.dart';

void main() {
  /// « Mécanique » : le modèle (oscillateur harmonique) et le ressort ;
  /// « Électricité » : le circuit LC, cas du modèle.
  Future<void> seed(VergerStore store) async {
    final meca = await store.createNode(title: 'Mécanique');
    final elec = await store.createNode(title: 'Électricité');
    final model = await store.createItem(
      nodeId: meca.id,
      kind: ItemKind.definition,
      title: 'Oscillateur harmonique',
    );
    await store.setModel(model.id, true);
    await store.createItem(
      nodeId: meca.id,
      kind: ItemKind.definition,
      title: 'Masse-ressort',
    );
    final lc = await store.createItem(
      nodeId: elec.id,
      kind: ItemKind.definition,
      title: 'Circuit LC',
    );
    await store.addLink((
      fromId: lc.id,
      toId: model.id,
      type: ItemLinkType.caseOf,
    ));
  }

  Future<KnowledgeItem> itemNamed(
    WidgetTester tester,
    VergerStore store,
    String title,
  ) async => (await tester.runAsync(
    store.allItems,
  ))!.firstWhere((i) => i.title == title);

  Future<VergerStore> openBoard(WidgetTester tester) async {
    final store = await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    return store;
  }

  Rect cardOnScreen(WidgetTester tester, String itemId) =>
      tester.getRect(find.byKey(ValueKey('card $itemId')));

  BoardRect boardRect(Rect r) => BoardRect(r.left, r.top, r.width, r.height);

  testWidgets('flèches des liens ; chaque type se cache', (tester) async {
    await openBoard(tester);
    expect(find.byKey(const ValueKey('arrows')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Cas de'));
    await settle(tester);
    // Plus aucune flèche à dessiner.
    expect(find.byKey(const ValueKey('arrows')), findsNothing);
    await tester.tap(find.widgetWithText(FilterChip, 'Cas de'));
    await settle(tester);
    expect(find.byKey(const ValueKey('arrows')), findsOneWidget);
    await unmountTestApp(tester);
  });

  testWidgets('créer un lien en glissant depuis la poignée d\'une carte', (
    tester,
  ) async {
    final store = await openBoard(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    final spring = await itemNamed(tester, store, 'Masse-ressort');
    final model = await itemNamed(tester, store, 'Oscillateur harmonique');
    final from = tester.getCenter(
      find.byKey(BoardCanvas.connectorKey(spring.id)),
    );
    final to = cardOnScreen(tester, model.id).center;
    final gesture = await tester.startGesture(from);
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 6)!);
      await tester.pump();
    }
    await gesture.up();
    await settle(tester);
    expect(
      find.text('« Masse-ressort » → « Oscillateur harmonique »'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cas de').last);
    await settle(tester);
    final links = (await tester.runAsync(store.links))!;
    expect(
      links,
      contains((fromId: spring.id, toId: model.id, type: ItemLinkType.caseOf)),
    );
    expect(find.text('Lien « Cas de » ajouté'), findsOneWidget);
    await unmountTestApp(tester);
  });

  testWidgets('« cas de » refusé vers une carte qui n\'est pas un modèle', (
    tester,
  ) async {
    final store = await openBoard(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    final model = await itemNamed(tester, store, 'Oscillateur harmonique');
    final spring = await itemNamed(tester, store, 'Masse-ressort');
    final from = tester.getCenter(
      find.byKey(BoardCanvas.connectorKey(model.id)),
    );
    final to = cardOnScreen(tester, spring.id).center;
    final gesture = await tester.startGesture(from);
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 6)!);
      await tester.pump();
    }
    await gesture.up();
    await settle(tester);
    expect(find.text('la cible n\'est pas une carte modèle'), findsOneWidget);
    await tester.tap(find.text('Voir aussi').last);
    await settle(tester);
    final links = (await tester.runAsync(store.links))!;
    expect(links.where((l) => l.type == ItemLinkType.seeAlso), hasLength(1));
    await unmountTestApp(tester);
  });

  testWidgets('un modèle sélectionné : ses cas en évidence, listés ; un '
      'toucher centre le tableau', (tester) async {
    final store = await openBoard(tester);
    final lc = await itemNamed(tester, store, 'Circuit LC');
    final spring = await itemNamed(tester, store, 'Masse-ressort');
    await tester.tap(find.text('Oscillateur harmonique'));
    await settle(tester);
    final panel = find.byKey(const ValueKey('model panel'));
    expect(panel, findsOneWidget);
    expect(find.text('Modèle : Oscillateur harmonique'), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.text('Circuit LC')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('Électricité')),
      findsOneWidget,
    );
    double opacityOf(String id) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(ValueKey('card $id')).evaluate().isEmpty
                    ? find.byType(BoardCard)
                    : find.descendant(
                        of: find.byKey(ValueKey('card $id')),
                        matching: find.byType(BoardCard),
                      ),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(opacityOf(spring.id), lessThan(1));
    expect(opacityOf(lc.id), 1);

    await tester.tap(
      find.descendant(of: panel, matching: find.text('Circuit LC')),
    );
    await settle(tester);
    final rail = tester.getRect(find.byType(NavigationRail));
    final view = Rect.fromLTRB(
      rail.right,
      0,
      tester.view.physicalSize.width,
      tester.view.physicalSize.height,
    );
    expect(view.contains(cardOnScreen(tester, lc.id).center), isTrue);

    // Le panneau ouvre la fiche du modèle.
    await tester.tap(find.text('Ouvrir la fiche'));
    await settle(tester);
    expect(find.byType(ItemDetailPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await unmountTestApp(tester);
  });

  testWidgets('toucher une flèche, la supprimer, annuler', (tester) async {
    final store = await openBoard(tester);
    final lc = await itemNamed(tester, store, 'Circuit LC');
    final model = await itemNamed(tester, store, 'Oscillateur harmonique');
    final link = (fromId: lc.id, toId: model.id, type: ItemLinkType.caseOf);
    final arrow = boardArrow(
      link,
      boardRect(cardOnScreen(tester, lc.id)),
      boardRect(cardOnScreen(tester, model.id)),
    )!;
    final mid = arrow.pointAt(0.5);
    await tester.tapAt(Offset(mid.x, mid.y));
    await settle(tester);
    expect(find.byKey(const ValueKey('link bar')), findsOneWidget);
    expect(
      find.text('« Circuit LC » est un cas de « Oscillateur harmonique »'),
      findsOneWidget,
    );
    await tester.tap(find.text('Supprimer'));
    await settle(tester);
    expect(find.text('Lien supprimé'), findsOneWidget);
    expect(await tester.runAsync(store.links), isEmpty);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(await tester.runAsync(store.links), [link]);
    await unmountTestApp(tester);
  });

  testWidgets('fiche : un modèle liste ses cas ; une carte, ses modèles', (
    tester,
  ) async {
    await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Arbres'));
    await settle(tester);
    await tester.tap(find.text('Mécanique').first);
    await settle(tester);
    await tester.tap(find.text('Oscillateur harmonique'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('Cas de ce modèle'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await settle(tester);
    expect(find.text('Définition · Circuit LC'), findsOneWidget);
    final toggle = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Carte modèle'),
    );
    expect(toggle.value, isTrue);
    await unmountTestApp(tester);
  });

  testWidgets('révision d\'un modèle : « Cite des systèmes… », ses cas au '
      'verso', (tester) async {
    await pumpTestApp(
      tester,
      seed: (store) async {
        await seed(store);
        for (final i in await store.allItems()) {
          if (!i.isModel) await store.updateItem(i.id, suspended: true);
        }
      },
    );
    await tester.tap(find.text('Révisions'));
    await settle(tester);
    await tester.tap(find.text('Commencer (1)'));
    await settle(tester);
    expect(
      find.text('Cite des systèmes décrits par ce modèle.'),
      findsOneWidget,
    );
    expect(find.text('• Circuit LC'), findsNothing);
    await tester.tap(find.text('Révéler'));
    await settle(tester);
    expect(find.text('Systèmes décrits par ce modèle'), findsOneWidget);
    expect(find.text('• Circuit LC'), findsOneWidget);
    await tester.tap(find.byTooltip('Terminer'));
    await settle(tester);
    await unmountTestApp(tester);
  });

  testWidgets('retirer le statut de modèle : confirmation, puis « Annuler »', (
    tester,
  ) async {
    final store = await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Arbres'));
    await settle(tester);
    await tester.tap(find.text('Mécanique').first);
    await settle(tester);
    await tester.tap(find.text('Oscillateur harmonique'));
    await settle(tester);
    final toggle = find.widgetWithText(SwitchListTile, 'Carte modèle');
    await tester.scrollUntilVisible(
      toggle,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await settle(tester);
    await tester.tap(toggle);
    await settle(tester);
    expect(
      find.text('Retirer le statut de modèle supprimera 1 lien « cas de ».'),
      findsOneWidget,
    );
    await tester.tap(find.text('Retirer'));
    await settle(tester);
    expect(await tester.runAsync(store.links), isEmpty);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(await tester.runAsync(store.links), hasLength(1));
    final model = await itemNamed(tester, store, 'Oscillateur harmonique');
    expect(model.isModel, isTrue);
    await unmountTestApp(tester);
  });

  testWidgets('un pincement pendant le tracé d\'un lien l\'annule', (
    tester,
  ) async {
    final store = await openBoard(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    final spring = await itemNamed(tester, store, 'Masse-ressort');
    final model = await itemNamed(tester, store, 'Oscillateur harmonique');
    final from = tester.getCenter(
      find.byKey(BoardCanvas.connectorKey(spring.id)),
    );
    final to = cardOnScreen(tester, model.id).center;
    final first = await tester.startGesture(from);
    await tester.pump();
    await first.moveTo(Offset.lerp(from, to, 0.5)!);
    await tester.pump();
    final second = await tester.startGesture(from + const Offset(0, 200));
    await tester.pump();
    await first.moveTo(to);
    await second.moveTo(from + const Offset(0, 260));
    await tester.pump();
    await first.up();
    await second.up();
    await settle(tester);
    expect(find.byType(SimpleDialog), findsNothing);
    expect(await tester.runAsync(store.links), hasLength(1));
    await unmountTestApp(tester);
  });

  testWidgets('une flèche qui traverse un bandeau de titre laisse le toucher '
      'au titre', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final t = DateTime.utc(2026, 11, 2);
    final nodes = [
      KnowledgeNode(id: 'r', title: 'Optique', sortIndex: 0, createdAt: t),
      KnowledgeNode(id: 's', title: 'Ondes', sortIndex: 1, createdAt: t),
    ];
    KnowledgeItem card(String id, String node) => KnowledgeItem(
      id: id,
      nodeId: node,
      kind: ItemKind.definition,
      title: id,
      createdAt: t,
      updatedAt: t,
    );
    final items = [card('a', 'r'), card('b', 's')];
    // « Ondes » au-dessus d'« Optique » : la flèche de a (en bas) vers b
    // (en haut) traverse le bandeau de titre d'« Optique ».
    const layout = BoardLayout(
      regions: {
        'r': BoardRect(0, 0, 1000, 600),
        's': BoardRect(0, -700, 1000, 600),
      },
      cards: {'a': BoardPoint(40, 300), 'b': BoardPoint(40, -400)},
      changedRegions: {},
      changedCards: {},
    );
    final scene = BoardScene.build(nodes: nodes, items: items, layout: layout);
    // « Optique » et le bas d'« Ondes » à l'écran.
    final controller = TransformationController(
      Matrix4.identity()
        ..translateByDouble(scene.origin.dx + 100, scene.origin.dy + 400, 0, 1),
    );
    addTearDown(controller.dispose);
    final opened = <String>[];
    final tapped = <ItemLink>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveViewer(
            transformationController: controller,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            child: BoardCanvas(
              scene: scene,
              controller: controller,
              viewport: const Size(1000, 700),
              links: const [
                (fromId: 'a', toId: 'b', type: ItemLinkType.seeAlso),
              ],
              onOpenNode: (n) => opened.add(n.id),
              onArrowTap: tapped.add,
            ),
          ),
        ),
      ),
    );
    final r = tester.getRect(find.byKey(const ValueKey('region r')));
    // Dans le bandeau d'« Optique », sur la flèche : le titre l'emporte.
    await tester.tapAt(Offset(r.left + 150, r.top + 44));
    await tester.pump();
    expect(opened, ['r']);
    expect(tapped, isEmpty);
    // Hors des bandeaux, sur la flèche : la flèche est prise.
    await tester.tapAt(Offset(r.left + 150, r.top - 80));
    await tester.pump();
    expect(tapped, hasLength(1));
  });
}

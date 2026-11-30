import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/features/board/board_page.dart';
import 'package:verger/features/items/item_detail_page.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import 'test_app.dart';

void main() {
  /// « Mécanique » > « Oscillateurs » (deux cartes).
  Future<void> seed(VergerStore store) async {
    final meca = await store.createNode(title: 'Mécanique');
    final osc = await store.createNode(
      title: 'Oscillateurs',
      parentId: meca.id,
    );
    for (final title in ['Oscillateur harmonique', 'Résonance']) {
      await store.createItem(
        nodeId: osc.id,
        kind: ItemKind.definition,
        title: title,
      );
    }
  }

  Future<VergerStore> openBoard(WidgetTester tester, {String? tool}) async {
    final store = await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    if (tool != null) {
      await tester.tap(find.text('Édition'));
      await settle(tester);
      await tester.tap(find.text(tool));
      await settle(tester);
    }
    return store;
  }

  Future<void> pen(WidgetTester tester, List<Offset> points) async {
    final gesture = await tester.startGesture(
      points.first,
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump();
    for (final p in points.skip(1)) {
      await gesture.moveTo(p);
      await tester.pump();
    }
    await gesture.up();
    await settle(tester);
  }

  Future<KnowledgeItem> itemNamed(
    WidgetTester tester,
    VergerStore store,
    String title,
  ) async => (await tester.runAsync(
    store.allItems,
  ))!.firstWhere((i) => i.title == title);

  testWidgets('zoom maximal du tableau : celui de la page de note', (
    tester,
  ) async {
    expect(BoardPage.maxScale, InkDrawing.maxScale);
    await openBoard(tester);
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(viewer.maxScale, InkDrawing.maxScale);
    await unmountTestApp(tester);
  });

  testWidgets('les annonces avec « Annuler » disparaissent d\'elles-mêmes', (
    tester,
  ) async {
    await openBoard(tester, tool: 'Déplacer');
    final title = tester.getCenter(find.text('Oscillateurs'));
    final gesture = await tester.startGesture(title);
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveTo(title + Offset(0, 20.0 * i));
      await tester.pump();
    }
    await gesture.up();
    await settle(tester);
    expect(find.text('Région déplacée'), findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);
    // Quelques secondes plus tard, sans geste : partie.
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Région déplacée'), findsNothing);
    await unmountTestApp(tester);
  });

  testWidgets('au stylet sur une carte : le trait rejoint sa partie écrite, '
      'la carte ne s\'ouvre pas ; hors carte, il reste libre', (tester) async {
    final store = await openBoard(tester, tool: 'Écrire');
    final card = tester.getRect(
      find.byKey(
        ValueKey('card ${(await itemNamed(tester, store, 'Résonance')).id}'),
      ),
    );
    final start = card.center;
    await pen(tester, [start, start + const Offset(30, 8)]);
    expect(find.byType(ItemDetailPage), findsNothing);
    final res = await itemNamed(tester, store, 'Résonance');
    final notes = (await tester.runAsync(() => store.notes(itemId: res.id)))!;
    expect(notes.single.ink!.strokes, hasLength(1));
    expect(await tester.runAsync(store.boardStrokes), isEmpty);

    // Un point au stylet : rien ne s'ouvre non plus.
    await pen(tester, [start + const Offset(-20, 0)]);
    expect(find.byType(ItemDetailPage), findsNothing);

    // Hors des cartes : écriture libre.
    final rail = tester.getRect(find.byType(NavigationRail));
    final free = Offset(rail.right + 60, rail.bottom - 60);
    await pen(tester, [free, free + const Offset(40, 10)]);
    expect(await tester.runAsync(store.boardStrokes), hasLength(1));

    // Le doigt, lui, ouvre la carte.
    await tester.tap(find.text('Résonance'));
    await settle(tester);
    expect(find.byType(ItemDetailPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await unmountTestApp(tester);
  });
}

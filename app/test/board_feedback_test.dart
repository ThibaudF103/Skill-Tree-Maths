import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/features/board/board_canvas.dart';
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

  /// « Résonance » a déjà une partie écrite à la main.
  Future<void> seedWithInk(VergerStore store) async {
    await seed(store);
    final res = (await store.allItems()).firstWhere(
      (i) => i.title == 'Résonance',
    );
    await store.createNote(
      itemId: res.id,
      ink: const InkDrawing([
        InkStroke(
          points: [
            (x: 12, y: 12, pressure: 0.5),
            (x: 40, y: 20, pressure: 0.5),
          ],
          color: 0xFF1F1F1F,
          width: 3.5,
        ),
      ]),
    );
  }

  Future<VergerStore> openWriting(WidgetTester tester) async {
    final store = await pumpTestApp(tester, seed: seedWithInk);
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    await tester.tap(find.text('Écrire'));
    await settle(tester);
    return store;
  }

  Rect cardRect(WidgetTester tester, String id) =>
      tester.getRect(find.byKey(ValueKey('card $id')));

  testWidgets('au stylet sur une carte qui montre son écriture : le trait '
      'reste où il a été tracé, s\'annule, la carte ne s\'ouvre pas', (
    tester,
  ) async {
    final store = await openWriting(tester);
    final res = await itemNamed(tester, store, 'Résonance');
    final scale = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    final area = cardInkInsets.deflateRect(cardRect(tester, res.id));
    final start = area.topLeft + const Offset(30, 25);
    await pen(tester, [start, start + const Offset(30, 8)]);
    expect(find.byType(ItemDetailPage), findsNothing);
    final note = (await tester.runAsync(
      () => store.notes(itemId: res.id),
    ))!.single;
    expect(note.ink!.strokes, hasLength(2));
    // Coordonnées de page : depuis le coin de la zone d'écriture, à
    // l'échelle du tableau.
    final first = note.ink!.strokes.last.points.first;
    expect(first.x, closeTo(30 / scale, 1));
    expect(first.y, closeTo(25 / scale, 1));
    expect(await tester.runAsync(store.boardStrokes), isEmpty);
    expect(find.textContaining('Écrit sur « Résonance »'), findsOneWidget);
    // « Annuler » de la palette (la même que dans les notes).
    await tester.tap(find.byTooltip('Annuler'));
    await settle(tester);
    expect(
      (await tester.runAsync(() => store.note(note.id)))!.ink!.strokes,
      hasLength(1),
    );

    // Un point au stylet : rien ne s'ouvre non plus.
    await pen(tester, [start + const Offset(-10, 0)]);
    expect(find.byType(ItemDetailPage), findsNothing);
    // Le doigt, lui, ouvre la carte.
    await tester.tap(find.text('Résonance'));
    await settle(tester);
    expect(find.byType(ItemDetailPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await unmountTestApp(tester);
  });

  testWidgets('« Annuler » de la palette après une écriture sur une carte : '
      'seul ce trait part, ce qui a été écrit depuis dans la note reste', (
    tester,
  ) async {
    final store = await openWriting(tester);
    final res = await itemNamed(tester, store, 'Résonance');
    final area = cardInkInsets.deflateRect(cardRect(tester, res.id));
    final start = area.topLeft + const Offset(30, 25);
    await pen(tester, [start, start + const Offset(30, 8)]);
    final note = (await tester.runAsync(
      () => store.notes(itemId: res.id),
    ))!.single;
    expect(note.ink!.strokes, hasLength(2));
    // Écrit ensuite dans la note.
    final later = note.ink!.strokes.first.translate(0, 40);
    await tester.runAsync(
      () => store.updateNote(note.id, ink: note.ink!.add(later)),
    );
    await tester.tap(find.byTooltip('Annuler'));
    await settle(tester);
    final strokes = (await tester.runAsync(
      () => store.note(note.id),
    ))!.ink!.strokes;
    expect(strokes, [note.ink!.strokes.first, later]);
    await unmountTestApp(tester);
  });

  testWidgets('sur une carte sans écriture, ou de plus loin : le trait reste '
      'libre sur le tableau', (tester) async {
    final store = await openWriting(tester);
    final osc = await itemNamed(tester, store, 'Oscillateur harmonique');
    final res = await itemNamed(tester, store, 'Résonance');
    final plain = cardRect(tester, osc.id).center;
    await pen(tester, [plain, plain + const Offset(30, 8)]);
    expect(await tester.runAsync(store.boardStrokes), hasLength(1));

    // À mi-distance, la carte ne montre pas son écriture.
    final viewer = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    final c = cardRect(tester, res.id).center;
    final rail = tester.getRect(find.byType(NavigationRail));
    final local = c - Offset(rail.right + 1, 0);
    viewer.value = Matrix4.identity()
      ..translateByDouble(local.dx, local.dy, 0, 1)
      ..scaleByDouble(0.5, 0.5, 0.5, 1)
      ..translateByDouble(-local.dx, -local.dy, 0, 1)
      ..multiply(viewer.value);
    await settle(tester);
    await pen(tester, [c, c + const Offset(10, 4)]);
    expect(await tester.runAsync(store.boardStrokes), hasLength(2));
    final note = (await tester.runAsync(
      () => store.notes(itemId: res.id),
    ))!.single;
    expect(note.ink!.strokes, hasLength(1));
    await unmountTestApp(tester);
  });

  testWidgets('écriture trop grande pour la carte (verso des notes) : '
      'montrée réduite en entier, le trait reste libre', (tester) async {
    final store = await pumpTestApp(
      tester,
      seed: (store) async {
        await seed(store);
        final res = (await store.allItems()).firstWhere(
          (i) => i.title == 'Résonance',
        );
        // Un verso écrit dans l'éditeur de notes : toute une page.
        await store.createNote(
          itemId: res.id,
          ink: const InkDrawing([
            InkStroke(
              points: [
                (x: 40, y: 40, pressure: 0.5),
                (x: 900, y: 700, pressure: 0.5),
              ],
              color: 0xFF1F1F1F,
              width: 3.5,
            ),
          ]),
        );
      },
    );
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    await tester.tap(find.text('Écrire'));
    await settle(tester);
    final res = await itemNamed(tester, store, 'Résonance');
    final card = find.byKey(ValueKey('card ${res.id}'));
    // Réduite pour être vue en entier, pas découpée au coin.
    expect(
      find.descendant(of: card, matching: find.byType(FittedBox)),
      findsOneWidget,
    );
    final area = cardInkInsets.deflateRect(cardRect(tester, res.id));
    final start = area.center;
    await pen(tester, [start, start + const Offset(30, 8)]);
    expect(await tester.runAsync(store.boardStrokes), hasLength(1));
    final note = (await tester.runAsync(
      () => store.notes(itemId: res.id),
    ))!.single;
    expect(note.ink!.strokes, hasLength(1));
    await unmountTestApp(tester);
  });

  testWidgets('écriture qui tient dans la carte : telle quelle', (
    tester,
  ) async {
    final store = await openWriting(tester);
    final res = await itemNamed(tester, store, 'Résonance');
    final card = find.byKey(ValueKey('card ${res.id}'));
    expect(
      find.descendant(of: card, matching: find.byType(FittedBox)),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.byType(ClipRect)),
      findsWidgets,
    );
    await unmountTestApp(tester);
  });

  testWidgets('vue retenue hors bornes : ramenée au zoom maximal', (
    tester,
  ) async {
    await pumpTestApp(
      tester,
      seed: (store) async {
        await seed(store);
        await store.setBoardViewport((scale: 5, dx: 0, dy: 0));
      },
    );
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    final scale = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    expect(scale, lessThanOrEqualTo(BoardPage.maxScale));
    await unmountTestApp(tester);
  });
}

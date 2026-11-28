import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/app/home_shell.dart';
import 'package:verger/features/board/board_canvas.dart';
import 'package:verger/features/notes/ink_editor.dart';
import 'package:verger/features/notes/notes_panel.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import 'test_app.dart';

void main() {
  /// « Mécanique » > « Oscillateurs » (une carte) et « Optique » (vide).
  Future<void> seed(VergerStore store) async {
    final meca = await store.createNode(title: 'Mécanique');
    final osc = await store.createNode(
      title: 'Oscillateurs',
      parentId: meca.id,
    );
    await store.createNode(title: 'Optique');
    await store.createItem(
      nodeId: osc.id,
      kind: ItemKind.definition,
      title: 'Oscillateur harmonique',
    );
  }

  Future<KnowledgeNode> nodeNamed(
    WidgetTester tester,
    VergerStore store,
    String title,
  ) async => (await tester.runAsync(
    store.allNodes,
  ))!.firstWhere((n) => n.title == title);

  Rect regionOnScreen(WidgetTester tester, String nodeId) =>
      tester.getRect(find.byKey(ValueKey('region $nodeId')));

  /// Trait au stylet passant par [points] (écran).
  Future<void> penStroke(WidgetTester tester, List<Offset> points) async {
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

  /// Lasso rectangulaire au stylet autour de [area] (écran).
  Future<void> lassoAround(WidgetTester tester, Rect area) =>
      penStroke(tester, [
        area.topLeft,
        area.topRight,
        area.bottomRight,
        area.bottomLeft,
        area.topLeft + const Offset(0, 1),
      ]);

  Future<VergerStore> openBoardTool(WidgetTester tester, String tool) async {
    final store = await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    await tester.tap(find.text(tool));
    await settle(tester);
    return store;
  }

  testWidgets('écrire sur le tableau, prendre au lasso, créer une '
      'connaissance dans la région sous la sélection', (tester) async {
    final store = await openBoardTool(tester, 'Écrire');
    final optique = await nodeNamed(tester, store, 'Optique');
    final region = regionOnScreen(tester, optique.id);
    final start = region.topLeft + const Offset(40, 100);
    await penStroke(tester, [
      start,
      start + const Offset(40, 10),
      start + const Offset(80, 30),
    ]);
    await penStroke(tester, [
      start + const Offset(0, 40),
      start + const Offset(60, 50),
    ]);
    expect(await tester.runAsync(store.boardStrokes), hasLength(2));

    // Le doigt, lui, déplace la vue sans écrire.
    final before = regionOnScreen(tester, optique.id);
    await tester.dragFrom(region.center, const Offset(30, 0));
    await settle(tester);
    expect(await tester.runAsync(store.boardStrokes), hasLength(2));
    final shift = regionOnScreen(tester, optique.id).left - before.left;

    await tester.tap(find.text('Lasso'));
    await settle(tester);
    final moved = start + Offset(shift, 0);
    await lassoAround(
      tester,
      Rect.fromLTRB(
        moved.dx - 20,
        moved.dy - 20,
        moved.dx + 110,
        moved.dy + 80,
      ),
    );
    expect(find.text('Créer une connaissance'), findsOneWidget);
    await tester.tap(find.text('Créer une connaissance'));
    await settle(tester);
    expect(find.text('Dans « Optique »'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Loi de Snell');
    await tester.tap(find.text('Créer'));
    await settle(tester);

    final item = (await tester.runAsync(
      store.allItems,
    ))!.firstWhere((i) => i.title == 'Loi de Snell');
    expect(item.nodeId, optique.id);
    expect(item.boardSize, isNotNull);
    final card = BoardRect.at(
      item.boardPosition!,
      item.boardSize!.width,
      item.boardSize!.height,
    );
    final regionNow = (await nodeNamed(tester, store, 'Optique')).board!;
    expect(regionNow.contains(card), isTrue);
    // Partie écrite : les deux traits, ramenés dans la carte.
    final note = (await tester.runAsync(
      () => store.notes(itemId: item.id),
    ))!.single;
    expect(note.ink!.strokes, hasLength(2));
    expect(note.ink!.bounds!.left, closeTo(12, 1e-6));
    expect(note.ink!.bounds!.top, closeTo(12, 1e-6));
    // Traits retirés de l'écriture libre ; la carte montre l'écriture.
    expect(await tester.runAsync(store.boardStrokes), isEmpty);
    final shown = tester
        .widgetList<BoardCard>(find.byType(BoardCard))
        .firstWhere((c) => c.card.item.id == item.id);
    expect(shown.card.ink, isNotNull);
    expect(find.text('Connaissance créée'), findsOneWidget);
    await unmountTestApp(tester);
  });

  testWidgets('écriture hors de toute région : « Non classées »', (
    tester,
  ) async {
    final store = await openBoardTool(tester, 'Écrire');
    final rail = tester.getRect(find.byType(NavigationRail));
    final spot = Offset(rail.right + 40, rail.bottom - 80);
    await penStroke(tester, [spot, spot + const Offset(40, 20)]);
    await tester.tap(find.text('Lasso'));
    await settle(tester);
    await lassoAround(
      tester,
      Rect.fromLTRB(spot.dx - 15, spot.dy - 15, spot.dx + 60, spot.dy + 40),
    );
    await tester.tap(find.text('Créer une connaissance'));
    await settle(tester);
    expect(find.text('Dans « Non classées »'), findsOneWidget);
    await tester.tap(find.text('Créer'));
    await settle(tester);
    final item = (await tester.runAsync(
      store.allItems,
    ))!.firstWhere((i) => i.title == 'Connaissance manuscrite');
    expect(item.nodeId, KnowledgeNode.unsortedId);
    expect(find.text('Non classées'), findsOneWidget);
    await unmountTestApp(tester);
  });

  /// Ouvre l'éditeur d'une note, au-dessus de l'accueil.
  Future<void> openNote(
    WidgetTester tester,
    Note note,
    SourceDocument? document,
  ) async {
    final navigator = Navigator.of(tester.element(find.byType(HomeShell)));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: NoteEditor(
            note: note,
            document: document,
            onGoTo: null,
            onDeleted: () {},
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('note : texte sélectionné → connaissance dans la branche du '
      'contenu, avec annexe ; « Voir sur le tableau »', (tester) async {
    late Note note;
    late SourceDocument doc;
    late String optiqueId;
    final store = await pumpTestApp(
      tester,
      seed: (s) async {
        await seed(s);
        optiqueId = (await s.allNodes())
            .firstWhere((n) => n.title == 'Optique')
            .id;
        doc = await s.importDocument(
          title: 'Poly d\'optique',
          bytes: Uint8List(1),
          contentHash: 'h',
          fingerprints: [Uint8List(4), Uint8List(4)],
          nodeIds: [optiqueId],
        );
        note = await s.createNote(
          body: 'Loi de Snell : n1 sin i1 = n2 sin i2. Suite du cours.',
          documentId: doc.id,
          page: 2,
          region: const NormalizedRect(0.1, 0.2, 0.8, 0.4),
        );
      },
    );
    NoteEditor.forgetMode();
    await openNote(tester, note, doc);
    // Sélection faite dans le champ, qui a le focus.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    field.controller!.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 37,
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Créer une connaissance'));
    await tester.tap(find.text('Créer une connaissance'));
    await settle(tester);
    expect(find.text('Dans « Optique »'), findsOneWidget);
    await tester.tap(find.text('Créer'));
    await settle(tester);

    final item = (await tester.runAsync(
      store.allItems,
    ))!.firstWhere((i) => i.title.startsWith('Loi de Snell'));
    expect(item.nodeId, optiqueId);
    final written = (await tester.runAsync(
      () => store.notes(itemId: item.id),
    ))!.single;
    expect(written.body, 'Loi de Snell : n1 sin i1 = n2 sin i2.');
    final anchor = (await tester.runAsync(
      () => store.anchorsOf(item.id),
    ))!.single;
    expect((anchor.documentId, anchor.page), (doc.id, 2));
    expect(anchor.region, const NormalizedRect(0.1, 0.2, 0.8, 0.4));
    // La note d'origine n'est pas touchée.
    expect((await tester.runAsync(() => store.note(note.id)))!.itemId, isNull);

    await tester.tap(find.text('Voir sur le tableau'));
    await settle(tester);
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.selectedIndex, 1); // « Tableau »
    final card = find.text(item.title);
    expect(card, findsOneWidget);
    // Centrée dans la vue du tableau.
    final board = tester.getRect(find.byType(BoardCanvas).first);
    final visible = Rect.fromLTRB(
      tester.getRect(find.byType(NavigationRail)).right,
      0,
      tester.view.physicalSize.width,
      tester.view.physicalSize.height,
    );
    expect(visible.contains(tester.getCenter(card)), isTrue);
    expect(board.isEmpty, isFalse);
    await unmountTestApp(tester);
  });

  testWidgets('note au stylet : traits pris au lasso → connaissance', (
    tester,
  ) async {
    late Note note;
    final store = await pumpTestApp(
      tester,
      seed: (s) async {
        await seed(s);
        note = await s.createNote(
          ink: const InkDrawing([
            InkStroke(
              points: [
                (x: 100, y: 100, pressure: 0.5),
                (x: 160, y: 130, pressure: 0.5),
                (x: 200, y: 150, pressure: 0.5),
              ],
              color: 0xFF1F1F1F,
              width: 3.5,
            ),
            InkStroke(
              points: [
                (x: 600, y: 600, pressure: 0.5),
                (x: 650, y: 640, pressure: 0.5),
              ],
              color: 0xFF1F1F1F,
              width: 3.5,
            ),
          ]),
        );
      },
    );
    NoteEditor.forgetMode();
    await openNote(tester, note, null);
    expect(find.byType(InkEditor), findsOneWidget);
    await tester.tap(find.byKey(InkEditor.paletteButtonKey));
    await settle(tester);
    await tester.tap(find.byTooltip('Lasso'));
    await settle(tester);
    await tester.tap(find.byKey(InkEditor.paletteButtonKey));
    await settle(tester);

    final editor = tester.getRect(find.byType(InkEditor));
    final scale = (editor.width < 1000 ? editor.width : 1000) / 1000;
    final page = Offset(
      editor.left + (editor.width - 1000 * scale) / 2,
      editor.top,
    );
    Offset at(double x, double y) => page + Offset(x * scale, y * scale);
    await penStroke(tester, [
      at(60, 60),
      at(260, 60),
      at(260, 200),
      at(60, 200),
      at(60, 61),
    ]);
    expect(find.text('Créer une connaissance'), findsOneWidget);
    await tester.tap(find.text('Créer une connaissance'));
    await settle(tester);
    expect(find.text('Dans « Non classées »'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Mon schéma');
    await tester.tap(find.text('Créer'));
    await settle(tester);

    final item = (await tester.runAsync(
      store.allItems,
    ))!.firstWhere((i) => i.title == 'Mon schéma');
    expect(item.nodeId, KnowledgeNode.unsortedId);
    expect(item.boardSize, isNotNull);
    final written = (await tester.runAsync(
      () => store.notes(itemId: item.id),
    ))!.single;
    expect(written.ink!.strokes, hasLength(1));
    expect(written.ink!.bounds!.left, closeTo(20, 1e-6));
    await unmountTestApp(tester);
  });

  testWidgets('une paume posée ne coupe ni n\'empêche l\'écriture', (
    tester,
  ) async {
    final store = await openBoardTool(tester, 'Écrire');
    final optique = await nodeNamed(tester, store, 'Optique');
    final region = regionOnScreen(tester, optique.id);
    final start = region.topLeft + const Offset(40, 100);

    // Paume posée au milieu d'un trait.
    final pen = await tester.startGesture(
      start,
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump();
    await pen.moveTo(start + const Offset(30, 5));
    await tester.pump();
    final palm = await tester.startGesture(
      start + const Offset(200, 150),
      pointer: 40,
    );
    await tester.pump();
    await pen.moveTo(start + const Offset(60, 10));
    await palm.moveTo(start + const Offset(220, 160));
    await tester.pump();
    await pen.up();
    await settle(tester);
    expect(await tester.runAsync(store.boardStrokes), hasLength(1));

    // Paume déjà posée : le stylet écrit quand même.
    await penStroke(tester, [
      start + const Offset(0, 50),
      start + const Offset(50, 60),
    ]);
    await palm.up();
    await settle(tester);
    expect(await tester.runAsync(store.boardStrokes), hasLength(2));
    await unmountTestApp(tester);
  });

  testWidgets('l\'écriture en cours a son propre calque, à part des traits '
      'enregistrés', (tester) async {
    await openBoardTool(tester, 'Écrire');
    for (final key in ['strokes', 'live ink']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
        reason: key,
      );
    }
    await unmountTestApp(tester);
  });

  testWidgets('deux appuis sur « Créer une connaissance » : une seule '
      'création', (tester) async {
    final store = await openBoardTool(tester, 'Écrire');
    final optique = await nodeNamed(tester, store, 'Optique');
    final start =
        regionOnScreen(tester, optique.id).topLeft + const Offset(40, 100);
    await penStroke(tester, [start, start + const Offset(50, 20)]);
    await tester.tap(find.text('Lasso'));
    await settle(tester);
    await lassoAround(
      tester,
      Rect.fromLTRB(start.dx - 20, start.dy - 20, start.dx + 80, start.dy + 50),
    );
    await tester.tap(find.text('Créer une connaissance'));
    await tester.tap(find.text('Créer une connaissance'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('Partie écrite'), findsOneWidget);
    await tester.tap(find.text('Créer'));
    await settle(tester);
    final items = (await tester.runAsync(store.allItems))!;
    expect(
      items.where((i) => i.title == 'Connaissance manuscrite'),
      hasLength(1),
    );
    await unmountTestApp(tester);
  });

  testWidgets('note : une sélection sans le focus ne compte pas', (
    tester,
  ) async {
    late Note note;
    await pumpTestApp(
      tester,
      seed: (s) async {
        await seed(s);
        note = await s.createNote(body: 'Ancienne sélection ici');
      },
    );
    NoteEditor.forgetMode();
    await openNote(tester, note, null);
    final field = tester.widget<TextField>(find.byType(TextField));
    field.controller!.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 8,
    );
    field.focusNode!.unfocus();
    await tester.pump();
    await tester.ensureVisible(find.text('Créer une connaissance'));
    await tester.tap(find.text('Créer une connaissance'));
    await settle(tester);
    // Toute la note devient le verso d'une nouvelle connaissance.
    expect(find.text('Nouvelle connaissance'), findsOneWidget);
    expect(find.text('Partie écrite'), findsNothing);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    await unmountTestApp(tester);
  });
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/features/notes/ink_tools.dart';
import 'package:verger/features/notes/pencil_gestures.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import 'test_app.dart';

/// Le tableau écrit avec les outils et la palette des notes.
void main() {
  /// « Optique » (vide) : de la place pour écrire.
  Future<void> seed(VergerStore store) async {
    await store.createNode(title: 'Optique');
  }

  Future<VergerStore> openWriting(WidgetTester tester) async {
    final store = await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    await tester.tap(find.text('Écrire'));
    await settle(tester);
    return store;
  }

  Future<Offset> spot(WidgetTester tester, VergerStore store) async {
    final optique = (await tester.runAsync(
      store.allNodes,
    ))!.firstWhere((n) => n.title == 'Optique');
    return tester
            .getRect(find.byKey(ValueKey('region ${optique.id}')))
            .topLeft +
        const Offset(60, 120);
  }

  Future<void> stroke(
    WidgetTester tester,
    List<Offset> points, {
    PointerDeviceKind kind = PointerDeviceKind.stylus,
  }) async {
    final gesture = await tester.startGesture(points.first, kind: kind);
    await tester.pump();
    for (final p in points.skip(1)) {
      await gesture.moveTo(p);
      await tester.pump();
    }
    await gesture.up();
    await settle(tester);
  }

  Future<List<BoardStroke>> strokes(WidgetTester tester, VergerStore store) =>
      tester.runAsync(store.boardStrokes).then((s) => s!);

  final palette = find.byKey(InkPalette.paletteKey);
  final button = find.byKey(InkPalette.buttonKey);

  testWidgets('la palette des notes en mode « Écrire », et seulement là', (
    tester,
  ) async {
    await pumpTestApp(tester, seed: seed);
    await tester.tap(find.text('Tableau'));
    await settle(tester);
    expect(button, findsNothing);
    await tester.tap(find.text('Édition'));
    await settle(tester);
    expect(button, findsNothing);
    // Plus de « Lasso » à part : il est dans la palette.
    expect(find.text('Lasso'), findsNothing);
    await tester.tap(find.text('Écrire'));
    await settle(tester);
    expect(button, findsOneWidget);
    expect(find.byTooltip('Annuler'), findsOneWidget);
    expect(find.byTooltip('Rétablir'), findsOneWidget);
    await tester.tap(button);
    await settle(tester);
    expect(palette, findsOneWidget);
    for (final tool in [
      'Stylo',
      'Surligneur',
      'Gomme',
      'Lasso',
      'Écrire au doigt',
      for (final c in inkColors) c.name,
    ]) {
      expect(
        find.descendant(of: palette, matching: find.byTooltip(tool)),
        findsOneWidget,
        reason: tool,
      );
    }
    for (final w in inkWidths) {
      expect(
        find.descendant(of: palette, matching: find.text(w.name)),
        findsOneWidget,
      );
    }
    // Retour à « Déplacer » : la palette part.
    await tester.tap(find.text('Déplacer'));
    await settle(tester);
    expect(button, findsNothing);
    await unmountTestApp(tester);
  });

  testWidgets('couleur, épaisseur et surligneur de la palette', (tester) async {
    final store = await openWriting(tester);
    final at = await spot(tester, store);
    await tester.tap(button);
    await settle(tester);
    await tester.tap(find.byTooltip('Rouge'));
    await tester.tap(find.text('Épais'));
    await tester.tap(button);
    await settle(tester);
    await stroke(tester, [at, at + const Offset(40, 10)]);
    var saved = await strokes(tester, store);
    expect(saved.single.stroke.color, inkColors[2].color);
    expect(saved.single.stroke.width, inkWidths[2].width);
    expect(saved.single.stroke.tool, InkTool.pen);

    await pickInkTool(tester, 'Surligneur');
    await stroke(tester, [at + const Offset(0, 60), at + const Offset(60, 60)]);
    saved = await strokes(tester, store);
    final highlight = saved.firstWhere((s) => s.stroke.tool != InkTool.pen);
    expect(highlight.stroke.tool, InkTool.highlighter);
    expect(highlight.stroke.color, inkHighlighterColor);
    expect(highlight.stroke.width, inkHighlighterWidth);
    await unmountTestApp(tester);
  });

  testWidgets('annuler / rétablir de la palette : trait écrit, gommé', (
    tester,
  ) async {
    final store = await openWriting(tester);
    final at = await spot(tester, store);
    IconButton undo() =>
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo));
    IconButton redo() =>
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.redo));
    expect(undo().onPressed, isNull);
    await stroke(tester, [at, at + const Offset(50, 10)]);
    expect(await strokes(tester, store), hasLength(1));
    expect(undo().onPressed, isNotNull);

    await tester.tap(find.byTooltip('Annuler'));
    await settle(tester);
    expect(await strokes(tester, store), isEmpty);
    expect(redo().onPressed, isNotNull);
    await tester.tap(find.byTooltip('Rétablir'));
    await settle(tester);
    expect(await strokes(tester, store), hasLength(1));

    // La gomme de la palette, au stylet (sans retourner le stylet).
    await pickInkTool(tester, 'Gomme');
    await stroke(tester, [
      at + const Offset(25, -15),
      at + const Offset(25, 5),
      at + const Offset(25, 25),
    ]);
    expect(await strokes(tester, store), isEmpty);
    await tester.tap(find.byTooltip('Annuler'));
    await settle(tester);
    expect(await strokes(tester, store), hasLength(1));
    await tester.tap(find.byTooltip('Rétablir'));
    await settle(tester);
    expect(await strokes(tester, store), isEmpty);
    await unmountTestApp(tester);
  });

  testWidgets('« Écrire au doigt » : le doigt écrit, sinon il déplace la vue', (
    tester,
  ) async {
    final store = await openWriting(tester);
    final at = await spot(tester, store);
    await stroke(tester, [
      at,
      at + const Offset(40, 10),
    ], kind: PointerDeviceKind.touch);
    expect(await strokes(tester, store), isEmpty);

    await pickInkTool(tester, 'Écrire au doigt');
    final now = await spot(tester, store);
    await stroke(tester, [
      now,
      now + const Offset(40, 10),
    ], kind: PointerDeviceKind.touch);
    expect(await strokes(tester, store), hasLength(1));
    await unmountTestApp(tester);
  });

  testWidgets('gestes de l\'Apple Pencil sur le tableau : gomme et palette', (
    tester,
  ) async {
    final store = await openWriting(tester);
    final at = await spot(tester, store);
    await stroke(tester, [at, at + const Offset(50, 10)]);
    expect(await strokes(tester, store), hasLength(1));
    // Toucher deux fois : la gomme ; le stylet efface.
    PencilGestures.dispatch((action: PencilAction.eraser, at: null));
    await tester.pump();
    await stroke(tester, [
      at + const Offset(25, -15),
      at + const Offset(25, 25),
    ]);
    expect(await strokes(tester, store), isEmpty);
    // Encore : retour au stylo.
    PencilGestures.dispatch((action: PencilAction.eraser, at: null));
    await tester.pump();
    await stroke(tester, [at, at + const Offset(50, 10)]);
    expect(await strokes(tester, store), hasLength(1));
    // Presser : la palette.
    PencilGestures.dispatch((action: PencilAction.palette, at: null));
    await tester.pump();
    expect(palette, findsOneWidget);
    await unmountTestApp(tester);
  });
}

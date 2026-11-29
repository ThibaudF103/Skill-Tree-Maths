import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verger/features/items/item_detail_page.dart';
import 'package:verger/features/review/review_session_page.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import 'test_app.dart';

void main() {
  /// « Ondes » : trois cartes ; la leçon « LP 12 » référence la première
  /// si [withRef].
  Future<void> Function(VergerStore) seed({bool withRef = false}) =>
      (store) async {
        final tree = await store.createNode(title: 'Ondes');
        final items = [
          for (final title in [
            'Équation de d\'Alembert',
            'Impédance acoustique',
            'Effet Doppler',
          ])
            await store.createItem(
              nodeId: tree.id,
              kind: ItemKind.definition,
              title: title,
            ),
        ];
        final lesson = await store.createLesson('LP 12 : Ondes acoustiques');
        if (withRef) await store.addLessonRefs(lesson.id, [items.first.id]);
      };

  Future<KnowledgeItem> itemNamed(
    WidgetTester tester,
    VergerStore store,
    String title,
  ) async => (await tester.runAsync(
    store.allItems,
  ))!.firstWhere((i) => i.title == title);

  Future<String> lessonId(WidgetTester tester, VergerStore store) async =>
      (await tester.runAsync(store.lessons))!.single.id;

  Future<void> openBoard(WidgetTester tester) async {
    await tester.tap(find.text('Tableau'));
    await settle(tester);
  }

  Future<void> switchTo(WidgetTester tester, String title) async {
    await tester.tap(find.byKey(const ValueKey('board switcher')));
    await settle(tester);
    await tester.tap(find.text(title).last);
    await settle(tester);
  }

  testWidgets('changer de tableau, créer une leçon', (tester) async {
    final store = await pumpTestApp(tester, seed: seed());
    await openBoard(tester);
    expect(find.text('Tableau principal'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board switcher')));
    await settle(tester);
    await tester.tap(find.text('Nouvelle leçon…'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Montage 5 : Interférences');
    await tester.tap(find.text('Créer'));
    await settle(tester);
    expect(find.text('Montage 5 : Interférences'), findsOneWidget);
    expect(
      find.textContaining('Aucune carte dans cette leçon'),
      findsOneWidget,
    );
    expect(await tester.runAsync(store.lessons), hasLength(2));
    await switchTo(tester, 'Tableau principal');
    expect(find.text('Effet Doppler'), findsOneWidget);
    await unmountTestApp(tester);
  });

  testWidgets('tableau principal : choisir des cartes (appui long), les '
      'ajouter à une leçon, ouvrir la leçon', (tester) async {
    final store = await pumpTestApp(tester, seed: seed());
    await openBoard(tester);
    await tester.longPress(find.text('Effet Doppler'));
    await settle(tester);
    await tester.longPress(find.text('Impédance acoustique'));
    await settle(tester);
    await tester.tap(find.text('Ajouter à une leçon… (2)'));
    await settle(tester);
    await tester.tap(find.text('LP 12 : Ondes acoustiques'));
    await settle(tester);
    final id = await lessonId(tester, store);
    expect(await tester.runAsync(() => store.lessonRefs(id)), hasLength(2));
    expect(
      find.text('2 cartes ajoutées à « LP 12 : Ondes acoustiques »'),
      findsOneWidget,
    );
    await tester.tap(find.text('Ouvrir'));
    await settle(tester);
    // Le tableau de la leçon : deux références, repérées comme telles.
    expect(find.byKey(const ValueKey('reference marker')), findsNWidgets(2));
    expect(find.text('Effet Doppler'), findsOneWidget);
    expect(find.text('Équation de d\'Alembert'), findsNothing);
    await unmountTestApp(tester);
  });

  testWidgets('fiche : section « Leçons », ajouter et retirer', (tester) async {
    final store = await pumpTestApp(tester, seed: seed());
    await tester.tap(find.text('Arbres'));
    await settle(tester);
    await tester.tap(find.text('Effet Doppler'));
    await settle(tester);
    final add = find.widgetWithText(TextButton, 'Leçon');
    await tester.scrollUntilVisible(
      add,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await settle(tester);
    await tester.tap(add);
    await settle(tester);
    await tester.tap(find.text('LP 12 : Ondes acoustiques'));
    await settle(tester);
    final doppler = await itemNamed(tester, store, 'Effet Doppler');
    expect(
      await tester.runAsync(() => store.lessonsOf(doppler.id)),
      hasLength(1),
    );
    expect(find.text('Dans 1 leçon(s)'), findsOneWidget);
    await tester.tap(find.byTooltip('Retirer de la leçon'));
    await settle(tester);
    expect(await tester.runAsync(() => store.lessonsOf(doppler.id)), isEmpty);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(
      await tester.runAsync(() => store.lessonsOf(doppler.id)),
      hasLength(1),
    );
    await unmountTestApp(tester);
  });

  testWidgets('référence : toucher ouvre la vraie carte ; « Voir sur le '
      'tableau principal » ; retirer (la carte reste), annuler', (
    tester,
  ) async {
    final store = await pumpTestApp(tester, seed: seed(withRef: true));
    await openBoard(tester);
    await switchTo(tester, 'LP 12 : Ondes acoustiques');
    const title = 'Équation de d\'Alembert';
    expect(find.text(title), findsOneWidget);

    await tester.tap(find.text(title));
    await settle(tester);
    expect(find.byType(ItemDetailPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    await tester.longPress(find.text(title));
    await settle(tester);
    expect(find.byKey(const ValueKey('reference bar')), findsOneWidget);
    await tester.tap(find.text('Voir sur le tableau principal'));
    await settle(tester);
    expect(find.text('Tableau principal'), findsOneWidget);
    expect(find.text('Effet Doppler'), findsOneWidget);
    final rail = tester.getRect(find.byType(NavigationRail));
    final view = Rect.fromLTRB(
      rail.right,
      0,
      tester.view.physicalSize.width,
      tester.view.physicalSize.height,
    );
    expect(view.contains(tester.getCenter(find.text(title))), isTrue);

    await switchTo(tester, 'LP 12 : Ondes acoustiques');
    await tester.longPress(find.text(title));
    await settle(tester);
    await tester.tap(find.text('Retirer de la leçon'));
    await settle(tester);
    final id = await lessonId(tester, store);
    expect(await tester.runAsync(() => store.lessonRefs(id)), isEmpty);
    expect(await tester.runAsync(store.allItems), hasLength(3));
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(await tester.runAsync(() => store.lessonRefs(id)), hasLength(1));
    await unmountTestApp(tester);
  });

  testWidgets('« Réviser cette leçon » : seulement ses cartes', (tester) async {
    await pumpTestApp(tester, seed: seed(withRef: true));
    await openBoard(tester);
    await switchTo(tester, 'LP 12 : Ondes acoustiques');
    await tester.tap(find.byKey(const ValueKey('lesson menu')));
    await settle(tester);
    await tester.tap(find.text('Réviser cette leçon'));
    await settle(tester);
    expect(find.byType(ReviewSessionPage), findsOneWidget);
    expect(find.text('Équation de d\'Alembert'), findsOneWidget);
    expect(find.text('Effet Doppler'), findsNothing);
    expect(find.text('1 / 1'), findsWidgets);
    await tester.tap(find.byTooltip('Terminer'));
    await settle(tester);
    await unmountTestApp(tester);
  });

  testWidgets('leçon supprimée, puis rétablie', (tester) async {
    final store = await pumpTestApp(tester, seed: seed(withRef: true));
    await openBoard(tester);
    await switchTo(tester, 'LP 12 : Ondes acoustiques');
    await tester.tap(find.byKey(const ValueKey('lesson menu')));
    await settle(tester);
    await tester.tap(find.text('Supprimer la leçon'));
    await settle(tester);
    expect(await tester.runAsync(store.lessons), isEmpty);
    expect(find.text('Tableau principal'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    final lessons = (await tester.runAsync(store.lessons))!;
    expect(lessons, hasLength(1));
    expect(
      await tester.runAsync(() => store.lessonRefs(lessons.single.id)),
      hasLength(1),
    );
    await unmountTestApp(tester);
  });
}

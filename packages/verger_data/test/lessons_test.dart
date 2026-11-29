import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

VergerStore memoryStore() =>
    VergerStore(VergerDatabase(NativeDatabase.memory()));

const _stroke = InkStroke(
  points: [(x: 10, y: 10, pressure: 0.5), (x: 60, y: 30, pressure: 0.5)],
  color: 0xFF1F1F1F,
  width: 3.5,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<(VergerStore, KnowledgeItem, KnowledgeItem)> seeded() async {
    final store = memoryStore();
    final tree = await store.createNode(title: 'Ondes');
    final a = await store.createItem(
      nodeId: tree.id,
      kind: ItemKind.definition,
      title: 'Équation de d\'Alembert',
    );
    final b = await store.createItem(
      nodeId: tree.id,
      kind: ItemKind.theorem,
      title: 'Impédance acoustique',
    );
    return (store, a, b);
  }

  test('leçons : créer, renommer, décrire, ordre', () async {
    final (store, _, _) = await seeded();
    final lp = await store.createLesson('LP 12 : Ondes acoustiques');
    final montage = await store.createLesson(
      'Montage 5',
      description: 'Interférences',
    );
    await store.renameLesson(montage.id, 'Montage 5 : Interférences');
    await store.setLessonDescription(lp.id, 'Niveau L2');
    final all = await store.lessons();
    expect(all.map((l) => l.title), [
      'LP 12 : Ondes acoustiques',
      'Montage 5 : Interférences',
    ]);
    expect(all.first.description, 'Niveau L2');
    await store.close();
  });

  test('références : posées en rangées, déplacées, retirées sans toucher à '
      'la carte, annulation', () async {
    final (store, a, b) = await seeded();
    final lp = await store.createLesson('LP 12');
    final added = await store.addLessonRefs(lp.id, [a.id, b.id, a.id]);
    expect(added, hasLength(2));
    expect(added.first.position, const BoardPoint(0, 0));
    // Déjà là : rien de plus.
    expect(await store.addLessonRefs(lp.id, [a.id]), isEmpty);
    expect(await store.lessonsOf(a.id), [isA<Lesson>()]);

    final before = await store.moveLessonRef(
      lp.id,
      b.id,
      const BoardPoint(500, 300),
    );
    expect(before, added.last.position);
    await store.setLessonRefNote(lp.id, b.id, 'Exemple du tuyau');
    final moved = (await store.lessonRefs(
      lp.id,
    )).firstWhere((r) => r.itemId == b.id);
    expect(moved.position, const BoardPoint(500, 300));
    expect(moved.note, 'Exemple du tuyau');

    final removal = await store.removeLessonRef(lp.id, a.id);
    expect(await store.lessonRefs(lp.id), hasLength(1));
    expect(await store.item(a.id), isNotNull);
    await store.undoDeletion(removal);
    expect(await store.lessonRefs(lp.id), hasLength(2));
    // Nouvelle référence sous les autres.
    final c = await store.createItem(
      nodeId: a.nodeId,
      kind: ItemKind.definition,
      title: 'Célérité',
    );
    final below = await store.addLessonRefs(lp.id, [c.id]);
    expect(below.single.position.y, greaterThan(300));
    await store.close();
  });

  test(
    'carte supprimée : ses références partent, l\'annulation les remet',
    () async {
      final (store, a, _) = await seeded();
      final lp = await store.createLesson('LP 12');
      await store.addLessonRefs(lp.id, [a.id]);
      final deletion = await store.deleteItem(a.id);
      expect(await store.lessonRefs(lp.id), isEmpty);
      await store.undoDeletion(deletion);
      expect((await store.lessonRefs(lp.id)).single.itemId, a.id);
      await store.close();
    },
  );

  test(
    'leçon supprimée avec ses références et son écriture ; annulation',
    () async {
      final (store, a, b) = await seeded();
      final lp = await store.createLesson('LP 12');
      await store.addLessonRefs(lp.id, [a.id, b.id]);
      await store.addBoardStroke(_stroke, lessonId: lp.id);
      await store.addBoardStroke(_stroke);
      // Chaque tableau a son écriture.
      expect(await store.boardStrokes(), hasLength(1));
      expect(await store.boardStrokes(lessonId: lp.id), hasLength(1));

      final deletion = await store.deleteLesson(lp.id);
      expect(await store.lessons(), isEmpty);
      expect(await store.boardStrokes(all: true), hasLength(1));
      expect(await store.allItems(), hasLength(2));
      await store.undoDeletion(deletion);
      expect(await store.lessons(), hasLength(1));
      expect(await store.lessonRefs(lp.id), hasLength(2));
      expect(await store.boardStrokes(lessonId: lp.id), hasLength(1));
      await store.close();
    },
  );

  test('sauvegarde : leçons, références et écriture ; un paquet n\'en '
      'emporte pas', () async {
    final (store, a, b) = await seeded();
    final lp = await store.createLesson('LP 12', description: 'L2');
    await store.addLessonRefs(lp.id, [a.id, b.id]);
    await store.addBoardStroke(_stroke, lessonId: lp.id);
    final json = jsonEncode((await store.exportArchive()).toJson());
    expect((jsonDecode(json) as Map)['version'], 8);
    final copy = memoryStore();
    await copy.restoreArchive(
      VergerArchive.fromJson((jsonDecode(json) as Map).cast()),
    );
    expect((await copy.lessons()).single.description, 'L2');
    expect(await copy.lessonRefs(lp.id), hasLength(2));
    expect(await copy.boardStrokes(lessonId: lp.id), hasLength(1));

    final pack = await store.exportTree((await store.allNodes()).single.id);
    expect(pack.lessons, isEmpty);
    expect(pack.toJson()['version'], 5);
    await store.close();
    await copy.close();
  });

  test('les leçons d\'une carte suivent ses références', () async {
    final (store, a, _) = await seeded();
    final lp = await store.createLesson('LP 12');
    final emissions = <List<Lesson>>[];
    // D'autres flux du même genre ouverts en même temps (fiche) : chacun
    // suit ses propres tables.
    final links = store.watchLinks().listen((_) {});
    final board = store.watchBoard().listen((_) {});
    final sub = store.watchLessonsOf(a.id).listen(emissions.add);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await store.addLessonRefs(lp.id, [a.id]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();
    await links.cancel();
    await board.cancel();
    expect(emissions.first, isEmpty);
    expect(emissions.last.single.id, lp.id);
    await store.close();
  });

  test('références posées à un endroit : jamais sur les autres, avec la '
      'vraie taille des cartes', () async {
    final (store, a, b) = await seeded();
    final lp = await store.createLesson('LP 12');
    await store.addLessonRefs(lp.id, [a.id], at: const BoardPoint(0, 0));
    final big = await store.createWrittenItem(
      nodeId: a.nodeId,
      kind: ItemKind.definition,
      title: 'Grande',
      boardSize: (width: 400.0, height: 300.0),
    );
    final added = await store.addLessonRefs(lp.id, [
      big.id,
      b.id,
    ], at: const BoardPoint(0, 0));
    final sizes = {
      a.id: (220.0, 96.0),
      b.id: (220.0, 96.0),
      big.id: (400.0, 300.0),
    };
    final rects = [
      for (final r in await store.lessonRefs(lp.id))
        BoardRect.at(r.position, sizes[r.itemId]!.$1, sizes[r.itemId]!.$2),
    ];
    expect(added, hasLength(2));
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse, reason: '$i / $j');
      }
    }
    await store.close();
  });

  test('connaissance écrite sur une leçon : référencée sur la leçon, dans '
      '« Non classées », en une transaction', () async {
    final (store, _, _) = await seeded();
    final lp = await store.createLesson('LP 12');
    final s = await store.addBoardStroke(_stroke, lessonId: lp.id);
    final item = await store.createWrittenItem(
      nodeId: KnowledgeNode.unsortedId,
      kind: ItemKind.definition,
      ink: InkDrawing([s.absolute]).normalized(),
      consumedStrokes: [s.id],
      lessonRef: (lessonId: lp.id, at: const BoardPoint(40, 60)),
    );
    expect(item.nodeId, KnowledgeNode.unsortedId);
    expect(item.boardPosition, equals(null));
    final ref = (await store.lessonRefs(lp.id)).single;
    expect((ref.itemId, ref.position), (item.id, const BoardPoint(40, 60)));
    expect(await store.boardStrokes(lessonId: lp.id), isEmpty);
    await store.close();
  });

  test('annuler un effacement après la suppression de sa leçon : message '
      'clair, rien de cassé', () async {
    final (store, _, _) = await seeded();
    final lp = await store.createLesson('LP 12');
    final s = await store.addBoardStroke(_stroke, lessonId: lp.id);
    final erased = await store.deleteBoardStrokes([s.id]);
    await store.deleteLesson(lp.id);
    await expectLater(
      store.undoDeletion(erased),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('sa leçon a été supprimée'),
        ),
      ),
    );
    expect(await store.boardStrokes(all: true), isEmpty);
    await store.close();
  });
}

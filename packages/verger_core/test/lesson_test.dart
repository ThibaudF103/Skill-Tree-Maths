import 'dart:convert';

import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';

import 'board_fixtures.dart';

void main() {
  test('nouvelles références : en rangées, sous celles déjà posées', () {
    final empty = placeLessonRefs(const [], 5, columns: 2);
    expect(empty, const [
      BoardPoint(0, 0),
      BoardPoint(244, 0),
      BoardPoint(0, 120),
      BoardPoint(244, 120),
      BoardPoint(0, 240),
    ]);
    final below = placeLessonRefs(const [
      BoardRect(100, 50, 220, 96),
      BoardRect(400, 300, 220, 96),
    ], 1);
    expect(below.single, const BoardPoint(100, 396 + 48));
  });

  group('archive', () {
    final node = KnowledgeNode(id: 'n', title: 'N', sortIndex: 0, createdAt: t);
    final lesson = Lesson(
      id: 'l',
      title: 'LP 12 : Ondes acoustiques',
      description: 'Niveau L2',
      sortIndex: 0,
      createdAt: t,
    );

    test('leçons, références et écriture d\'une leçon : aller-retour, '
        'version 8', () {
      final archive = VergerArchive(
        nodes: [node],
        items: [item('a', 'n'), item('b', 'n')],
        lessons: [lesson],
        lessonRefs: const [
          LessonRef(
            lessonId: 'l',
            itemId: 'a',
            position: BoardPoint(10, 20),
            note: 'Intro',
          ),
          LessonRef(lessonId: 'l', itemId: 'b', position: BoardPoint(300, 20)),
        ],
        boardStrokes: [
          BoardStroke(
            id: 's',
            origin: const BoardPoint(5, 5),
            stroke: const InkStroke(
              points: [
                (x: 0, y: 0, pressure: 0.5),
                (x: 9, y: 9, pressure: 0.5),
              ],
              color: 0xFF000000,
              width: 2,
            ),
            createdAt: t,
            lessonId: 'l',
          ),
        ],
      );
      final json = jsonDecode(jsonEncode(archive.toJson())) as Map;
      expect(json['version'], 8);
      final back = VergerArchive.fromJson(json.cast());
      expect(back.lessons.single.title, 'LP 12 : Ondes acoustiques');
      expect(back.lessons.single.description, 'Niveau L2');
      expect(back.lessonRefs, hasLength(2));
      expect(back.lessonRefs.first.note, 'Intro');
      expect(back.lessonRefs.last.position, const BoardPoint(300, 20));
      expect(back.boardStrokes.single.lessonId, 'l');
      // Sans leçon : version d'avant.
      expect(
        VergerArchive(nodes: [node], items: const []).toJson()['version'],
        5,
      );
    });

    test('refuse une référence vers une carte ou une leçon inconnue', () {
      for (final ref in const [
        LessonRef(lessonId: 'l', itemId: 'x', position: BoardPoint(0, 0)),
        LessonRef(lessonId: 'y', itemId: 'a', position: BoardPoint(0, 0)),
      ]) {
        expect(
          () => VergerArchive(
            nodes: [node],
            items: [item('a', 'n')],
            lessons: [lesson],
            lessonRefs: [ref],
          ).validate(),
          throwsA(isA<ArchiveFormatException>()),
        );
      }
    });
  });
}

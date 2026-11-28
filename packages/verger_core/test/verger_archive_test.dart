import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';

void main() {
  final t = DateTime.utc(2026, 3, 2, 9);
  final scheduler = const SchedulerSettings().build();

  VergerArchive sample() {
    final tree = KnowledgeNode(
      id: 'n1',
      title: 'Algèbre',
      sortIndex: 0,
      createdAt: t,
    );
    final branch = KnowledgeNode(
      id: 'n2',
      parentId: 'n1',
      title: 'Réduction',
      sortIndex: 0,
      createdAt: t,
      curriculumKey: 'alg.reduction',
      origin: NodeOrigin.official,
    );
    final record = scheduler.record(SchedulingState.initial, Rating.good, t);
    final item = KnowledgeItem(
      id: 'i1',
      nodeId: 'n2',
      kind: ItemKind.exercise,
      title: 'Cayley-Hamilton',
      body: 'χ_u(u) = 0',
      level: ExerciseLevel.medium,
      sortIndex: 2,
      createdAt: t,
      updatedAt: t,
      scheduling: record.after,
    );
    final doc = SourceDocument(
      id: 'd1',
      title: 'Carnet',
      pageCount: 2,
      contentHash: 'abc',
      importedAt: t,
      version: 3,
      fingerprints: [
        Uint8List.fromList([1, 2]),
        Uint8List.fromList([3, 4]),
      ],
      newPages: const [2],
    );
    final anchor = Anchor(
      id: 'a1',
      itemId: 'i1',
      documentId: 'd1',
      role: AnchorRole.work,
      page: 2,
      region: const NormalizedRect(0.1, 0.2, 0.5, 0.6),
      snapshot: Uint8List.fromList([137, 80, 78, 71]),
      createdAt: t,
    );
    return VergerArchive(
      nodes: [tree, branch],
      items: [item],
      documents: [doc],
      anchors: [anchor],
      notes: [
        Note(
          id: 'note1',
          body: r'Preuve : on pose $P = \chi_u$.',
          documentId: 'd1',
          page: 2,
          region: const NormalizedRect(0, 0.1, 1, 0.4),
          snapshot: Uint8List.fromList([1, 2, 3]),
          itemId: 'i1',
          createdAt: t,
          updatedAt: t.add(const Duration(hours: 1)),
        ),
      ],
      reviews: [(itemId: 'i1', record: record)],
      settings: const SchedulerSettings(desiredRetention: 0.88),
      title: 'Test',
    );
  }

  test('aller-retour JSON sans perte', () {
    final original = sample();
    final text = jsonEncode(original.toJson());
    final copy = VergerArchive.fromJson(
      (jsonDecode(text) as Map).cast<String, Object?>(),
    );
    expect(copy.title, 'Test');
    expect(copy.nodes.map((n) => n.id), ['n1', 'n2']);
    expect(copy.nodes[1].curriculumKey, 'alg.reduction');
    expect(copy.nodes[1].origin, NodeOrigin.official);
    expect(copy.items.single.body, 'χ_u(u) = 0');
    expect(copy.items.single.level, ExerciseLevel.medium);
    expect(copy.items.single.sortIndex, 2);
    expect(copy.items.single.scheduling, original.items.single.scheduling);
    expect(
      copy.reviews.single.record.after,
      original.reviews.single.record.after,
    );
    expect(copy.reviews.single.record.rating, Rating.good);
    expect(copy.settings!.desiredRetention, 0.88);
    final doc = copy.documents.single;
    expect(
      (doc.title, doc.kind, doc.pageCount, doc.version),
      ('Carnet', ResourceKind.pdf, 2, 3),
    );
    expect(doc.newPages, [2]);
    expect(doc.fingerprints.last, [3, 4]);
    final anchor = copy.anchors.single;
    expect(anchor.region, const NormalizedRect(0.1, 0.2, 0.5, 0.6));
    expect(anchor.snapshot, [137, 80, 78, 71]);
    expect(anchor.role, AnchorRole.work);
    final note = copy.notes.single;
    expect(note.body, r'Preuve : on pose $P = \chi_u$.');
    expect(note.headline, r'Preuve : on pose P = \chi_u.');
    expect((note.documentId, note.page, note.itemId), ('d1', 2, 'i1'));
    expect(note.region, const NormalizedRect(0, 0.1, 1, 0.4));
    expect(note.snapshot, [1, 2, 3]);
    expect(note.updatedAt, t.add(const Duration(hours: 1)));
  });

  test('un modèle minimal (sans état ni dates) est accepté', () {
    final archive = VergerArchive.fromJson({
      'format': 'verger',
      'version': 1,
      'nodes': [
        {'id': 'a', 'title': 'Analyse'},
        {'id': 'b', 'parentId': 'a', 'title': 'Séries'},
      ],
      'items': [
        {
          'id': 'x',
          'nodeId': 'b',
          'kind': 'definition',
          'title': 'Série convergente',
        },
      ],
    });
    expect(archive.items.single.scheduling, SchedulingState.initial);
    expect(archive.reviews, isEmpty);
  });

  test('archive v1 : les PDF sont rattachés à la racine de leurs arbres', () {
    final archive = VergerArchive.fromJson({
      'format': 'verger',
      'version': 1,
      'nodes': [
        {'id': 'a', 'title': 'Analyse'},
        {'id': 'b', 'parentId': 'a', 'title': 'Séries'},
        {'id': 'c', 'title': 'Algèbre'},
      ],
      'items': [
        {'id': 'x', 'nodeId': 'b', 'kind': 'theorem', 'title': 'Cesàro'},
        {'id': 'y', 'nodeId': 'b', 'kind': 'theorem', 'title': 'Abel'},
      ],
      'documents': [
        {
          'id': 'd',
          'title': 'Poly',
          'role': 'course',
          'pageCount': 3,
          'importedAt': '2026-01-01T00:00:00Z',
        },
        {
          'id': 'e',
          'title': 'Inutilisé',
          'role': 'notes',
          'importedAt': '2026-01-01T00:00:00Z',
        },
      ],
      'anchors': [
        for (final item in ['x', 'y'])
          {
            'id': 'k$item',
            'itemId': item,
            'documentId': 'd',
            'role': 'source',
            'page': 2,
            'createdAt': '2026-01-01T00:00:00Z',
          },
      ],
    });
    expect(archive.documents.first.kind, ResourceKind.pdf);
    expect(archive.resourceLinks, [(documentId: 'd', nodeId: 'a')]);
  });

  test('refuse un fichier étranger, trop récent ou incohérent', () {
    expect(
      () => VergerArchive.fromJson({'format': 'autre'}),
      throwsA(isA<ArchiveFormatException>()),
    );
    expect(
      () => VergerArchive.fromJson({'format': 'verger', 'version': 99}),
      throwsA(isA<ArchiveFormatException>()),
    );
    expect(
      () => VergerArchive.fromJson({
        'format': 'verger',
        'version': 1,
        'nodes': [
          {'id': 'a', 'parentId': 'b', 'title': 'A'},
          {'id': 'b', 'parentId': 'a', 'title': 'B'},
        ],
      }),
      throwsA(isA<ArchiveFormatException>()),
    );
    expect(
      () => VergerArchive.fromJson({
        'format': 'verger',
        'version': 1,
        'nodes': [],
        'items': [
          {'id': 'x', 'nodeId': 'absent', 'kind': 'definition', 'title': 'X'},
        ],
      }),
      throwsA(isA<ArchiveFormatException>()),
    );
    expect(
      () => VergerArchive.fromJson({
        'format': 'verger',
        'version': 1,
        'nodes': [
          {'id': 'a', 'title': 'A'},
        ],
        'items': [
          {'id': 'x', 'nodeId': 'a', 'kind': 'inconnu', 'title': 'X'},
        ],
      }),
      throwsA(isA<ArchiveFormatException>()),
    );
  });

  test('titre lisible d\'une note', () {
    Note note(String body) =>
        Note(id: 'n', body: body, createdAt: t, updatedAt: t);
    expect(
      note('\n\n# Théorème spectral\nPreuve…').headline,
      'Théorème spectral',
    );
    expect(note(r'- Soit $x_n \to 0$').headline, r'Soit x_n \to 0');
    expect(note('   ').headline, '');
  });

  test('refuse des réglages hors bornes et des identifiants en double', () {
    final base = sample().toJson();
    final badSettings = {
      ...base,
      'settings': {
        ...(base['settings']! as Map<String, Object?>),
        'desiredRetention': 1,
      },
    };
    expect(
      () => VergerArchive.fromJson(badSettings),
      throwsA(isA<ArchiveFormatException>()),
    );
    final notes = base['notes']! as List;
    final duplicated = {
      ...base,
      'notes': [notes.first, notes.first],
    };
    expect(
      () => VergerArchive.fromJson(duplicated),
      throwsA(isA<ArchiveFormatException>()),
    );
    expect(const SchedulerSettings(desiredRetention: 0.9).isValid, isTrue);
    expect(const SchedulerSettings(desiredRetention: 90).isValid, isFalse);
    expect(
      const SchedulerSettings(learningSteps: [Duration.zero]).isValid,
      isFalse,
    );
  });

  test('contenus : vidéo, extrait, rattachement aux nœuds, ancien format', () {
    final t = DateTime.utc(2026, 3, 2);
    final archive = VergerArchive(
      nodes: [
        KnowledgeNode(id: 'n1', title: 'Analyse', sortIndex: 0, createdAt: t),
      ],
      items: [
        KnowledgeItem(
          id: 'i1',
          nodeId: 'n1',
          kind: ItemKind.theorem,
          title: 'Rolle',
          createdAt: t,
          updatedAt: t,
        ),
      ],
      documents: [
        SourceDocument(
          id: 'v1',
          title: 'Cours filmé',
          kind: ResourceKind.video,
          url: 'https://www.youtube.com/watch?v=abc',
          pageCount: 0,
          contentHash: 'abc',
          importedAt: t,
        ),
      ],
      anchors: [
        Anchor(
          id: 'a1',
          itemId: 'i1',
          documentId: 'v1',
          role: AnchorRole.work,
          startMs: 750000,
          endMs: 845000,
          createdAt: t,
        ),
      ],
      resourceLinks: const [(documentId: 'v1', nodeId: 'n1')],
    );
    final copy = VergerArchive.fromJson(
      (jsonDecode(jsonEncode(archive.toJson())) as Map).cast(),
    );
    final video = copy.documents.single;
    expect(
      (video.isVideo, video.url),
      (true, 'https://www.youtube.com/watch?v=abc'),
    );
    final a = copy.anchors.single;
    expect((a.page, a.startMs, a.endMs), (null, 750000, 845000));
    expect(copy.resourceLinks.single, (documentId: 'v1', nodeId: 'n1'));

    // Archive d'avant les contenus : « role » au lieu de « kind ».
    final json = archive.toJson();
    (json['documents'] as List).first
      ..remove('kind')
      ..['role'] = 'notes';
    json.remove('resourceLinks');
    final legacy = VergerArchive.fromJson(
      (jsonDecode(jsonEncode(json)) as Map).cast(),
    );
    expect(legacy.documents.single.kind, ResourceKind.pdf);
    expect(legacy.resourceLinks, isEmpty);

    // Rattachement vers un nœud inconnu refusé.
    expect(
      () => VergerArchive(
        nodes: archive.nodes,
        items: archive.items,
        documents: archive.documents,
        resourceLinks: const [(documentId: 'v1', nodeId: 'x')],
      ).validate(),
      throwsA(isA<ArchiveFormatException>()),
    );
  });
  test('prérequis : aller-retour, inconnus et cycles refusés', () {
    Map<String, Object?> json(List<Map<String, String>> prerequisites) => {
      'format': 'verger',
      'version': 3,
      'nodes': [
        {'id': 'n', 'title': 'Analyse'},
      ],
      'items': [
        for (final (id, kind) in [
          ('d', 'definition'),
          ('t', 'theorem'),
          ('x', 'exercise'),
        ])
          {'id': id, 'nodeId': 'n', 'kind': kind, 'title': id},
      ],
      'prerequisites': prerequisites,
    };
    final archive = VergerArchive.fromJson(
      json([
        {'itemId': 't', 'requiresId': 'd'},
        {'itemId': 'x', 'requiresId': 't'},
      ]),
    );
    expect(archive.prerequisites, [
      (itemId: 't', requiresId: 'd'),
      (itemId: 'x', requiresId: 't'),
    ]);
    final copy = VergerArchive.fromJson(
      jsonDecode(jsonEncode(archive.toJson())) as Map<String, Object?>,
    );
    expect(copy.prerequisites, archive.prerequisites);
    for (final bad in [
      [
        {'itemId': 't', 'requiresId': 'inconnu'},
      ],
      [
        {'itemId': 't', 'requiresId': 't'},
      ],
      [
        {'itemId': 't', 'requiresId': 'x'},
        {'itemId': 'x', 'requiresId': 't'},
      ],
    ]) {
      expect(
        () => VergerArchive.fromJson(json(bad)),
        throwsA(isA<ArchiveFormatException>()),
        reason: '$bad',
      );
    }
  });

  test('version 6 seulement avec des tentatives de révision', () {
    Note note({Rating? rating}) => Note(
      id: rating == null ? 'n' : 'a',
      body: 'Essai',
      itemId: null,
      reviewRating: rating,
      createdAt: t,
      updatedAt: t,
    );
    // Paquet ou sauvegarde sans tentative : lisible par l'appli précédente.
    final plain = VergerArchive(
      nodes: const [],
      items: const [],
      notes: [note()],
    );
    expect(plain.toJson()['version'], 5);
    final withAttempt = VergerArchive(
      nodes: const [],
      items: const [],
      notes: [
        note(),
        note(rating: Rating.hard),
      ],
    );
    final json = jsonDecode(jsonEncode(withAttempt.toJson())) as Map;
    expect(json['version'], 6);
    final back = VergerArchive.fromJson(json.cast());
    expect(back.notes.last.reviewRating, Rating.hard);
    expect(back.notes.first.isReviewAttempt, isFalse);
  });

  test('géométrie du tableau : aller-retour, facultative, sans changer '
      'la version', () {
    final archive = VergerArchive(
      nodes: [
        KnowledgeNode(
          id: 'n',
          title: 'Mécanique',
          sortIndex: 0,
          createdAt: t,
          board: const BoardRect(10, 20, 600.5, 400),
        ),
        KnowledgeNode(id: 'm', title: 'Optique', sortIndex: 1, createdAt: t),
      ],
      items: [
        KnowledgeItem(
          id: 'i',
          nodeId: 'n',
          kind: ItemKind.definition,
          title: 'Oscillateur harmonique',
          createdAt: t,
          updatedAt: t,
          boardPosition: const BoardPoint(34, 108.25),
        ),
        KnowledgeItem(
          id: 'j',
          nodeId: 'm',
          kind: ItemKind.definition,
          title: 'Dioptre',
          createdAt: t,
          updatedAt: t,
        ),
      ],
    );
    final json = jsonDecode(jsonEncode(archive.toJson())) as Map;
    // Lisible par l'appli précédente, qui ignore la géométrie.
    expect(json['version'], 5);
    expect((json['nodes'] as List).last, isNot(contains('board')));
    final back = VergerArchive.fromJson(json.cast());
    expect(back.nodes.first.board, const BoardRect(10, 20, 600.5, 400));
    expect(back.nodes.last.board, equals(null));
    expect(back.items.first.boardPosition, const BoardPoint(34, 108.25));
    expect(back.items.last.boardPosition, equals(null));
  });

  test('géométrie mal formée : ignorée, l\'archive reste lisible', () {
    for (final bad in [
      [1, 2],
      'x',
      [1, 2, 'a', 4],
      [1, 2, -3, 4],
      [1, 2, 3, double.nan],
    ]) {
      final archive = VergerArchive.fromJson({
        'format': 'verger',
        'version': 5,
        'nodes': [
          {'id': 'n', 'title': 'Optique', 'board': bad},
        ],
        'items': [
          {
            'id': 'i',
            'nodeId': 'n',
            'kind': 'definition',
            'title': 'Dioptre',
            'board': bad is List ? [1, 'y'] : bad,
          },
        ],
      });
      expect(archive.nodes.single.board, equals(null), reason: '$bad');
      expect(archive.items.single.boardPosition, equals(null), reason: '$bad');
    }
  });

  test('taille des cartes et écriture du tableau : aller-retour, version 7 '
      'seulement avec de l\'écriture', () {
    final item = KnowledgeItem(
      id: 'i',
      nodeId: 'n',
      kind: ItemKind.definition,
      title: 'Écrite',
      createdAt: t,
      updatedAt: t,
      boardPosition: const BoardPoint(10, 20),
      boardSize: (width: 300.0, height: 180.0),
    );
    final node = KnowledgeNode(id: 'n', title: 'N', sortIndex: 0, createdAt: t);
    final sized = VergerArchive(nodes: [node], items: [item]);
    final sizedJson = jsonDecode(jsonEncode(sized.toJson())) as Map;
    expect(sizedJson['version'], 5);
    final back = VergerArchive.fromJson(sizedJson.cast());
    expect(back.items.single.boardPosition, const BoardPoint(10, 20));
    expect(back.items.single.boardSize, (width: 300.0, height: 180.0));

    final stroke = BoardStroke(
      id: 's',
      origin: const BoardPoint(4000, 2500),
      stroke: const InkStroke(
        points: [(x: 1, y: 2, pressure: 0.5), (x: 30, y: 40, pressure: 0.7)],
        color: 0xFF1F1F1F,
        width: 3.5,
      ),
      createdAt: t,
    );
    final withInk = VergerArchive(
      nodes: [node],
      items: [item],
      boardStrokes: [stroke],
    );
    final json = jsonDecode(jsonEncode(withInk.toJson())) as Map;
    expect(json['version'], 7);
    final again = VergerArchive.fromJson(json.cast());
    expect(again.boardStrokes.single.origin, const BoardPoint(4000, 2500));
    expect(again.boardStrokes.single.stroke, stroke.stroke);
  });

  test('écriture du tableau mal formée ou hors bornes : ignorée', () {
    Map<String, Object?> entry(String id, Object? x, {Object? ink}) => {
      'id': id,
      'x': x,
      'y': 10,
      'createdAt': t.toIso8601String(),
      'ink':
          ink ??
          const InkDrawing([
            InkStroke(
              points: [
                (x: 0, y: 0, pressure: 0.5),
                (x: 5000, y: 20, pressure: 0.5),
              ],
              color: 0xFF000000,
              width: 3,
            ),
          ]).toJson(),
    };
    final archive = VergerArchive.fromJson({
      'format': 'verger',
      'version': 7,
      'nodes': const [],
      'items': const [],
      'boardInk': [
        entry('bon', 12.5),
        entry('texte', 'x'),
        entry('loin', 1e12),
        entry('encre', 3, ink: {'v': 9}),
      ],
    });
    expect(archive.boardStrokes.map((b) => b.id), ['bon']);
    // Un trait plus large qu'une page de note reste lisible.
    expect(archive.boardStrokes.single.bounds.width, greaterThan(5000));
  });
}

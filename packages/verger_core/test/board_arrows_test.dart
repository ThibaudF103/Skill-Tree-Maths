import 'dart:convert';

import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';

import 'board_fixtures.dart';

void main() {
  const a = BoardRect(0, 0, 200, 100);
  const b = BoardRect(600, 0, 200, 100);
  ItemLink link(ItemLinkType type) => (fromId: 'a', toId: 'b', type: type);

  test('la flèche part du bord de la source et arrive au bord de la cible', () {
    final arrow = boardArrow(link(ItemLinkType.seeAlso), a, b)!;
    expect(arrow.start, const BoardPoint(200, 50));
    expect(arrow.end, const BoardPoint(600, 50));
    // « Voir aussi » : droite.
    expect(arrow.control, const BoardPoint(400, 50));
    expect(arrow.endDirection, (dx: 1.0, dy: 0.0));
  });

  test('courbure selon le type : deux liens entre les mêmes cartes ne se '
      'confondent pas', () {
    final pre = boardArrow(link(ItemLinkType.prerequisite), a, b)!;
    final cas = boardArrow(link(ItemLinkType.caseOf), a, b)!;
    expect(pre.control.y, isNot(50));
    expect(cas.control.y, isNot(50));
    expect(pre.control.y.sign, isNot(cas.control.y.sign));
    // La courbe passe par le milieu décalé, pas par le point de contrôle.
    expect(pre.pointAt(0.5).y, closeTo((50 + pre.control.y) / 2, 1e-9));
  });

  test('cartes qui se chevauchent : pas de flèche', () {
    expect(
      boardArrow(
        link(ItemLinkType.seeAlso),
        a,
        const BoardRect(150, 50, 200, 100),
      ),
      equals(null),
    );
  });

  test('distance d\'un point à la flèche (pour la toucher)', () {
    final arrow = boardArrow(link(ItemLinkType.seeAlso), a, b)!;
    expect(arrow.distanceTo(const BoardPoint(400, 60)), closeTo(10, 1e-9));
    expect(arrow.distanceTo(const BoardPoint(400, 300)), greaterThan(200));
  });

  test('seules les flèches qui touchent la vue, des types montrés', () {
    final cards = {
      'a': a,
      'b': b,
      'c': const BoardRect(5000, 5000, 200, 100),
      'd': const BoardRect(5600, 5000, 200, 100),
    };
    final links = <ItemLink>[
      (fromId: 'a', toId: 'b', type: ItemLinkType.prerequisite),
      (fromId: 'c', toId: 'd', type: ItemLinkType.caseOf),
      (fromId: 'a', toId: 'b', type: ItemLinkType.seeAlso),
      (fromId: 'a', toId: 'absente', type: ItemLinkType.seeAlso),
    ];
    const view = BoardRect(-100, -100, 1200, 800);
    expect(boardArrows(links, cards, view: view), hasLength(2));
    expect(
      boardArrows(
        links,
        cards,
        view: view,
        types: {ItemLinkType.seeAlso},
      ).single.link.type,
      ItemLinkType.seeAlso,
    );
    // Une flèche qui traverse la vue sans que ses cartes y soient.
    final across = boardArrows(
      [(fromId: 'a', toId: 'd', type: ItemLinkType.seeAlso)],
      cards,
      view: const BoardRect(2500, 2400, 300, 300),
    );
    expect(across, hasLength(1));
    expect(boardArrows(links, cards), hasLength(3));
  });

  test('« voir aussi » symétrique : forme canonique', () {
    const l = (fromId: 'z', toId: 'a', type: ItemLinkType.seeAlso);
    expect(l.normalized, (fromId: 'a', toId: 'z', type: ItemLinkType.seeAlso));
    const c = (fromId: 'z', toId: 'a', type: ItemLinkType.caseOf);
    expect(c.normalized, c);
  });

  group('archive', () {
    final model = KnowledgeItem(
      id: 'm',
      nodeId: 'n',
      kind: ItemKind.definition,
      title: 'Oscillateur harmonique',
      createdAt: t,
      updatedAt: t,
      isModel: true,
    );
    final pendulum = item('p', 'n');
    final spring = item('r', 'n');
    final node = KnowledgeNode(id: 'n', title: 'N', sortIndex: 0, createdAt: t);

    test('modèle et liens : aller-retour, sans changer la version', () {
      final archive = VergerArchive(
        nodes: [node],
        items: [model, pendulum, spring],
        links: [
          (fromId: 'p', toId: 'm', type: ItemLinkType.caseOf),
          (fromId: 'p', toId: 'r', type: ItemLinkType.seeAlso),
        ],
      );
      final json = jsonDecode(jsonEncode(archive.toJson())) as Map;
      expect(json['version'], 5);
      final back = VergerArchive.fromJson(json.cast());
      expect(back.items.first.isModel, isTrue);
      expect(back.items.last.isModel, isFalse);
      expect(back.links, archive.links);
    });

    test('à la lecture, un lien inutilisable est écarté et compté, jamais '
        'bloquant', () {
      final json =
          jsonDecode(
                jsonEncode(
                  VergerArchive(
                    nodes: [node],
                    items: [model, pendulum, spring],
                  ).toJson(),
                ),
              )
              as Map;
      json['links'] = [
        {'from': 'p', 'to': 'm', 'type': 'caseOf'},
        {'from': 'p', 'to': 'r', 'type': 'caseOf'},
        {'from': 'p', 'to': 'absente', 'type': 'seeAlso'},
        {'from': 'p', 'to': 'r', 'type': 'nouveauType'},
        {'from': 'p', 'to': 'm', 'type': 'caseOf'},
        {'from': 3, 'to': 'm', 'type': 'seeAlso'},
      ];
      final archive = VergerArchive.fromJson(json.cast());
      expect(archive.links, [
        (fromId: 'p', toId: 'm', type: ItemLinkType.caseOf),
      ]);
      expect(archive.droppedLinks, 5);
    });

    test('refuse un « cas de » vers une carte qui n\'est pas un modèle, un '
        'lien inconnu ou en double', () {
      for (final bad in <List<ItemLink>>[
        [(fromId: 'p', toId: 'r', type: ItemLinkType.caseOf)],
        [(fromId: 'p', toId: 'x', type: ItemLinkType.seeAlso)],
        [(fromId: 'p', toId: 'p', type: ItemLinkType.seeAlso)],
        [
          (fromId: 'p', toId: 'r', type: ItemLinkType.seeAlso),
          (fromId: 'p', toId: 'r', type: ItemLinkType.seeAlso),
        ],
      ]) {
        expect(
          () => VergerArchive(
            nodes: [node],
            items: [model, pendulum, spring],
            links: bad,
          ).validate(),
          throwsA(isA<ArchiveFormatException>()),
          reason: '$bad',
        );
      }
    });
  });
}

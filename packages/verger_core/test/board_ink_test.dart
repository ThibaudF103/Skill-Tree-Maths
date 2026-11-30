import 'dart:convert';

import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';

import 'board_fixtures.dart';

void main() {
  InkStroke stroke(List<(double, double)> points, {double width = 3}) =>
      InkStroke(
        points: [for (final (x, y) in points) (x: x, y: y, pressure: 0.5)],
        color: 0xFF000000,
        width: width,
      );

  group('lasso', () {
    const square = <InkVertex>[
      (x: 0, y: 0),
      (x: 100, y: 0),
      (x: 100, y: 100),
      (x: 0, y: 100),
    ];

    test('point dans le polygone', () {
      expect(lassoContains(square, 50, 50), isTrue);
      expect(lassoContains(square, 150, 50), isFalse);
    });

    test('un trait est pris si au moins la moitié de ses points y sont', () {
      final ink = InkDrawing([
        stroke([(10, 10), (20, 20), (30, 30)]),
        stroke([(90, 50), (110, 50), (130, 50), (150, 50)]),
        stroke([(200, 200), (210, 210)]),
      ]);
      expect(ink.selectByLasso(square), [0]);
    });
  });

  test('partie écrite : traits ramenés en haut à gauche avec une marge', () {
    final ink = InkDrawing([
      stroke([(500, 300), (560, 340)], width: 4),
      stroke([(520, 360), (600, 380)], width: 4),
      stroke([(900, 900), (950, 950)]),
    ]);
    final part = ink.extract([0, 1], margin: 10);
    expect(part.strokes, hasLength(2));
    final b = part.bounds!;
    expect(b.left, closeTo(10, 1e-9));
    expect(b.top, closeTo(10, 1e-9));
    // Pas de déformation : mêmes écarts entre points.
    final p = part.strokes.first.points;
    expect(p[1].x - p[0].x, 60);
    expect(p[1].y - p[0].y, 40);
    // Relue sans erreur (bornes de la page respectées).
    final back = InkDrawing.fromJson(
      (jsonDecode(jsonEncode(part.toJson())) as Map).cast(),
    );
    expect(back.strokes, hasLength(2));
  });

  test('partie écrite trop large : réduite à la largeur de la page', () {
    final wide = InkDrawing([
      stroke([(0, 0), (3000, 100)], width: 6),
    ]).normalized(margin: 20);
    final b = wide.bounds!;
    expect(
      b.right - b.left,
      lessThanOrEqualTo(InkDrawing.pageWidth - 40 + 1e-6),
    );
    expect(wide.strokes.single.width, lessThan(6));
  });

  test('trait du tableau : enregistré par rapport à son coin', () {
    final absolute = stroke([(5000, 3000), (5100, 3050)], width: 4);
    final b = BoardStroke.fromAbsolute('s', absolute, t);
    expect(b.origin, const BoardPoint(5000 - 4, 3000 - 4));
    expect(b.stroke.points.first.x, 4);
    expect(b.absolute, absolute);
    expect(b.bounds, const BoardRect(4996, 2996, 108, 58));
  });

  test('taille d\'une carte d\'après son contenu, bornée', () {
    expect(config.cardSizeFor(100, 50), (width: 220.0, height: 96.0));
    expect(config.cardSizeFor(300, 200), (width: 300.0, height: 200.0));
    final big = config.cardSizeFor(960, 400);
    expect(big.width, BoardLayoutConfig.maxCardWidth);
    expect(big.height, 200);
  });

  group('écrire sur une carte', () {
    const area = BoardRect(1000, 500, 200, 100);
    final stroke = InkStroke(
      points: const [
        (x: 1010, y: 510, pressure: 0.5),
        (x: 1050, y: 530, pressure: 0.5),
      ],
      color: 0xFF000000,
      width: 3.5,
    );

    test('sans écriture : à l\'échelle 1, sous la marge', () {
      final s = strokeIntoCard(stroke, area, null);
      expect(s.points.first.x, 22);
      expect(s.points.first.y, 22);
      expect(s.width, 3.5);
    });

    test('avec écriture : à l\'échelle où la carte la montre', () {
      // Écriture de 400 × 200 unités (marges comprises) dans une zone de
      // 200 × 100 : moitié.
      const ink = InkDrawing([
        InkStroke(
          points: [
            (x: 12 + 1.75, y: 12 + 1.75, pressure: 0.5),
            (x: 388 - 1.75, y: 188 - 1.75, pressure: 0.5),
          ],
          color: 0,
          width: 3.5,
        ),
      ]);
      final s = strokeIntoCard(stroke, area, ink);
      expect(s.points.first.x, closeTo(20, 1e-9));
      expect(s.points.first.y, closeTo(20, 1e-9));
      expect(s.width, closeTo(7, 1e-9));
    });

    test('reste dans les bornes d\'une page de note', () {
      final far = InkStroke(
        points: const [(x: 9e6, y: -9e6, pressure: 0.5)],
        color: 0,
        width: 3,
      );
      final s = strokeIntoCard(far, area, null);
      expect(s.points.single.x, 2 * InkDrawing.pageWidth);
      expect(s.points.single.y, -InkDrawing.pageWidth);
    });
  });
}

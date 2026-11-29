import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import 'board_canvas.dart';

/// Plan réduit du tableau : les régions, et la vue courante en cadre.
/// Toucher ou glisser y déplace la vue ([onJump] : point du dessin à
/// mettre au centre).
class BoardMinimap extends StatelessWidget {
  const BoardMinimap({
    super.key,
    required this.scene,
    required this.controller,
    required this.viewport,
    required this.onJump,
    this.size = const Size(220, 150),
  });

  final BoardScene scene;
  final TransformationController controller;
  final Size viewport;
  final ValueChanged<Offset> onJump;
  final Size size;

  MinimapTransform get _map => MinimapTransform(
    BoardRect(0, 0, scene.size.width, scene.size.height),
    size.width,
    size.height,
  );

  void _jump(Offset local) {
    final p = _map.toBoard(BoardPoint(local.dx, local.dy));
    onJump(Offset(p.x, p.y));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('minimap'),
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      color: scheme.surface.withValues(alpha: 0.92),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _jump(d.localPosition),
        onPanStart: (d) => _jump(d.localPosition),
        onPanUpdate: (d) => _jump(d.localPosition),
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Les régions : dessinées une fois par tableau.
              RepaintBoundary(
                child: CustomPaint(painter: _RegionsPainter(scene, _map)),
              ),
              // La vue : seul ce calque suit les déplacements.
              CustomPaint(
                painter: _ViewPainter(
                  controller,
                  viewport,
                  _map,
                  scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RegionsPainter extends CustomPainter {
  _RegionsPainter(this.scene, this.map);

  final BoardScene scene;
  final MinimapTransform map;

  @override
  void paint(Canvas canvas, Size size) {
    for (final r in scene.regions) {
      final m = map.rectToMap(
        BoardRect(r.rect.left, r.rect.top, r.rect.width, r.rect.height),
      );
      final rect = Rect.fromLTWH(m.x, m.y, m.width, m.height);
      canvas.drawRect(
        rect,
        Paint()..color = r.color.withValues(alpha: r.depth == 0 ? 0.18 : 0.12),
      );
      if (r.depth == 0) {
        canvas.drawRect(
          rect,
          Paint()
            ..color = r.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }
    final dot = Paint()..color = const Color(0x55000000);
    for (final c in scene.cards) {
      final p = map.toMap(BoardPoint(c.rect.center.dx, c.rect.center.dy));
      canvas.drawRect(
        Rect.fromCenter(center: Offset(p.x, p.y), width: 1.5, height: 1.5),
        dot,
      );
    }
  }

  @override
  bool shouldRepaint(_RegionsPainter old) =>
      old.scene != scene || old.map.scale != map.scale;
}

class _ViewPainter extends CustomPainter {
  _ViewPainter(this.controller, this.viewport, this.map, this.color)
    : super(repaint: controller);

  final TransformationController controller;
  final Size viewport;
  final MinimapTransform map;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (viewport.isEmpty) return;
    final inverse = Matrix4.inverted(controller.value);
    final a = MatrixUtils.transformPoint(inverse, Offset.zero);
    final b = MatrixUtils.transformPoint(
      inverse,
      viewport.bottomRight(Offset.zero),
    );
    final m = map.rectToMap(BoardRect(a.dx, a.dy, b.dx - a.dx, b.dy - a.dy));
    final rect = Rect.fromLTWH(m.x, m.y, m.width, m.height);
    canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.12));
    canvas.drawRect(
      rect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_ViewPainter old) =>
      old.controller != controller ||
      old.viewport != viewport ||
      old.map.scale != map.scale;
}

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import 'pencil_gestures.dart';

/// Outils d'écriture communs aux notes et au tableau : un seul jeu
/// d'outils, une seule palette, une seule règle pour la paume et la
/// gomme. Chaque surface (page de note, tableau) n'ajoute que ce qui lui
/// est propre.

/// Couleurs du stylo.
const inkColors = [
  (name: 'Noir', color: 0xFF1F1F1F),
  (name: 'Bleu', color: 0xFF1E4FA3),
  (name: 'Rouge', color: 0xFFC62828),
  (name: 'Vert', color: 0xFF2E7D32),
];

/// Épaisseurs du stylo, en unités de page (ou du tableau).
const inkWidths = [
  (name: 'Fin', width: 2.0),
  (name: 'Moyen', width: 3.5),
  (name: 'Épais', width: 6.0),
];

const inkHighlighterColor = 0x66FFD54F;
const inkHighlighterWidth = 24.0;

/// Rayon de la gomme : en unités de page dans une note, en pixels à
/// l'écran sur le tableau.
const inkEraserRadius = 10.0;

/// Positions de la gomme passée de [from] à [to] (rayon [radius]), par
/// pas d'un demi-rayon, [to] compris : une gomme rapide efface aussi entre
/// deux positions du stylet.
Iterable<InkVertex> inkEraserPath(
  InkVertex from,
  InkVertex to,
  double radius,
) sync* {
  final dx = to.x - from.x, dy = to.y - from.y;
  final distance = math.sqrt(dx * dx + dy * dy);
  final steps = math.max(1, (distance / (radius / 2)).ceil());
  for (var k = 1; k <= steps; k++) {
    final t = k / steps;
    yield (x: from.x + t * dx, y: from.y + t * dy);
  }
}

/// Outils : stylo, surligneur, gomme, lasso (prendre des traits).
enum InkMode { pen, highlighter, eraser, lasso }

/// Paume posée : le stylet et la souris écrivent ; le doigt seulement si
/// « Écrire au doigt » est choisi (sinon il fait défiler).
bool inkPointerDraws(PointerDeviceKind kind, {required bool fingerDraws}) =>
    switch (kind) {
      PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => true,
      PointerDeviceKind.mouse => true,
      PointerDeviceKind.touch => fingerDraws,
      _ => false,
    };

/// Pression du stylet entre 0 et 1 (0,5 sans capteur).
double inkPressure(PointerEvent e) => e.pressureMax > e.pressureMin
    ? ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)).clamp(
        0.0,
        1.0,
      )
    : 0.5;

/// Points trop proches du précédent : inutiles et coûteux.
bool inkTooClose(InkPoint last, InkPoint p) =>
    (p.x - last.x).abs() + (p.y - last.y).abs() < 0.8;

/// État des outils : outil, couleur, épaisseur, écriture au doigt. Partagé
/// par l'éditeur de notes et le tableau.
class InkTools extends ChangeNotifier {
  InkMode mode = InkMode.pen;

  /// Outil d'avant le dernier changement (geste « outil précédent » ou
  /// sortie de la gomme).
  InkMode _previous = InkMode.pen;
  int color = inkColors.first.color;
  double width = inkWidths[1].width;

  /// Le doigt écrit (sinon il fait défiler).
  bool fingerDraws = false;

  void select(InkMode m) {
    _setMode(m);
    notifyListeners();
  }

  void _setMode(InkMode m) {
    if (m == mode) return;
    _previous = mode;
    mode = m;
  }

  /// Geste « gomme » du stylet : la gomme, ou l'outil d'avant si elle est
  /// déjà choisie.
  void toggleEraser() =>
      select(mode == InkMode.eraser ? _previous : InkMode.eraser);

  /// Geste « outil précédent » du stylet.
  void switchPrevious() => select(_previous);

  void setColor(int c) {
    color = c;
    _setMode(InkMode.pen);
    notifyListeners();
  }

  void setWidth(double w) {
    width = w;
    _setMode(InkMode.pen);
    notifyListeners();
  }

  void toggleFingerDraws() {
    fingerDraws = !fingerDraws;
    notifyListeners();
  }

  /// Nouveau trait de l'outil courant (stylo ou surligneur) sur [points].
  InkStroke stroke(List<InkPoint> points) {
    final highlighter = mode == InkMode.highlighter;
    return InkStroke(
      points: points,
      color: highlighter ? inkHighlighterColor : color,
      width: highlighter ? inkHighlighterWidth : width,
      tool: highlighter ? InkTool.highlighter : InkTool.pen,
    );
  }
}

/// Halo des traits pris au lasso ([scale] : pixels par unité).
void paintSelectionHalo(
  Canvas canvas,
  Iterable<InkStroke> strokes,
  double scale,
  Color accent,
) {
  final halo = Paint()
    ..color = accent.withValues(alpha: 0.25)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  for (final s in strokes) {
    if (s.points.length < 2) continue;
    final path = Path()
      ..moveTo(s.points.first.x * scale, s.points.first.y * scale);
    for (final p in s.points.skip(1)) {
      path.lineTo(p.x * scale, p.y * scale);
    }
    canvas.drawPath(path, halo..strokeWidth = (s.width * 4 + 8) * scale);
  }
}

/// Lasso en cours ([scale] : pixels par unité ; [lineWidth] en pixels).
void paintLasso(
  Canvas canvas,
  List<InkVertex> lasso,
  double scale,
  Color accent, {
  double lineWidth = 1.5,
}) {
  if (lasso.length < 2) return;
  final path = Path()..moveTo(lasso.first.x * scale, lasso.first.y * scale);
  for (final p in lasso.skip(1)) {
    path.lineTo(p.x * scale, p.y * scale);
  }
  path.close();
  canvas.drawPath(path, Paint()..color = accent.withValues(alpha: 0.08));
  canvas.drawPath(
    path,
    Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = lineWidth,
  );
}

/// Palette d'écriture flottante, comme l'app Notes de l'iPad : deux boutons
/// ronds « Annuler » / « Rétablir » en haut à droite, un bouton rond en bas
/// à droite qui déplie les outils (stylo, surligneur, gomme, lasso,
/// couleurs, épaisseurs, puis [actions]). Les gestes de l'Apple Pencil
/// (toucher deux fois, presser) prennent la gomme, l'outil d'avant ou
/// ouvrent la palette.
///
/// Calque à poser par-dessus la surface d'écriture : seuls ses boutons
/// prennent les touchers (un trait commencé ailleurs passe dessous).
class InkPalette extends StatefulWidget {
  const InkPalette({
    super.key,
    required this.tools,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    this.actions = const [],
    this.margin = const EdgeInsets.all(12),
  });

  final InkTools tools;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;

  /// Boutons propres à la surface, en fin de palette.
  final List<Widget> actions;

  /// Marges des boutons au bord du calque.
  final EdgeInsets margin;

  /// Bouton rond qui déplie et replie la palette (tests).
  static const buttonKey = Key('ink-palette-button');

  /// Palette dépliée (tests).
  static const paletteKey = Key('ink-palette');

  @override
  State<InkPalette> createState() => _InkPaletteState();
}

class _InkPaletteState extends State<InkPalette> {
  /// Palette dépliée. Elle reste ouverte pendant les choix et se replie
  /// d'un toucher sur son bouton ou ailleurs.
  var _open = false;

  /// Bouton et palette : un toucher dans l'un ou l'autre n'est pas
  /// « ailleurs ».
  final _group = Object();

  @override
  void initState() {
    super.initState();
    PencilGestures.addListener(_pencil);
  }

  @override
  void dispose() {
    PencilGestures.removeListener(_pencil);
    super.dispose();
  }

  void _pencil(PencilGesture gesture) {
    // Palette d'une page recouverte (le tableau sous la note ouverte
    // depuis une carte) : les gestes vont à la page visible.
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    switch (gesture.action) {
      case PencilAction.eraser:
        _close();
        widget.tools.toggleEraser();
      case PencilAction.previous:
        _close();
        widget.tools.switchPrevious();
      case PencilAction.palette:
        setState(() => _open = !_open);
    }
  }

  void _close() {
    if (_open) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.margin;
    return ListenableBuilder(
      listenable: widget.tools,
      builder: (context, _) => Stack(
        children: [
          Positioned(
            top: m.top,
            right: m.right,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RoundButton(
                  tooltip: 'Annuler',
                  icon: Icons.undo,
                  onPressed: widget.canUndo ? widget.onUndo : null,
                ),
                const SizedBox(width: 8),
                _RoundButton(
                  tooltip: 'Rétablir',
                  icon: Icons.redo,
                  onPressed: widget.canRedo ? widget.onRedo : null,
                ),
              ],
            ),
          ),
          if (_open)
            Positioned(
              top: m.top,
              left: m.left,
              right: m.right,
              bottom: m.bottom + _PaletteButton.size + 8,
              child: Align(
                alignment: Alignment.bottomRight,
                child: TapRegion(
                  groupId: _group,
                  onTapOutside: (_) => _close(),
                  child: _Palette(
                    key: InkPalette.paletteKey,
                    tools: widget.tools,
                    actions: [
                      IconButton(
                        tooltip: 'Écrire au doigt',
                        isSelected: widget.tools.fingerDraws,
                        onPressed: widget.tools.toggleFingerDraws,
                        icon: const Icon(Icons.touch_app_outlined),
                        selectedIcon: const Icon(Icons.touch_app),
                      ),
                      ...widget.actions,
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            right: m.right,
            bottom: m.bottom,
            child: TapRegion(
              groupId: _group,
              child: _PaletteButton(
                key: InkPalette.buttonKey,
                tools: widget.tools,
                open: _open,
                onPressed: () => setState(() => _open = !_open),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Petit bouton rond flottant au-dessus de la surface.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      shape: const CircleBorder(),
      elevation: 2,
      color: scheme.surfaceContainerHigh.withValues(alpha: 0.95),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        iconSize: 20,
        icon: Icon(icon),
        // Zone de toucher limitée au disque : on écrit tout autour.
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size.square(40),
          fixedSize: const Size.square(40),
          padding: EdgeInsets.zero,
        ),
      ),
    );
  }
}

/// Bouton rond de la palette : montre l'outil en cours (et la couleur du
/// stylo), déplie ou replie la palette.
class _PaletteButton extends StatelessWidget {
  const _PaletteButton({
    super.key,
    required this.tools,
    required this.open,
    required this.onPressed,
  });

  final InkTools tools;
  final bool open;
  final VoidCallback onPressed;

  static const size = 48.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color) = switch (tools.mode) {
      InkMode.pen => (Icons.edit, Color(tools.color)),
      InkMode.highlighter => (
        Icons.border_color,
        const Color(inkHighlighterColor).withValues(alpha: 1),
      ),
      InkMode.eraser => (Icons.auto_fix_normal, scheme.onSurface),
      InkMode.lasso => (Icons.gesture, scheme.primary),
    };
    return Material(
      shape: CircleBorder(
        side: BorderSide(
          color: open ? scheme.primary : scheme.outlineVariant,
          width: open ? 2 : 1,
        ),
      ),
      elevation: 3,
      color: open ? scheme.primaryContainer : scheme.surfaceContainerHigh,
      child: IconButton(
        tooltip: open ? 'Masquer les outils' : 'Outils',
        onPressed: onPressed,
        icon: Icon(icon, color: color),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size.square(size),
          fixedSize: const Size.square(size),
          padding: EdgeInsets.zero,
        ),
      ),
    );
  }
}

/// Palette dépliée au-dessus du bouton rond.
class _Palette extends StatelessWidget {
  const _Palette({super.key, required this.tools, required this.actions});

  final InkTools tools;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    // Fenêtre étroite (écran partagé) : les outils passent à la ligne.
    constraints: const BoxConstraints(maxWidth: 380),
    child: Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      // Surface peu haute : la palette défile.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(4),
        child: _Toolbar(tools: tools, actions: actions),
      ),
    ),
  );
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.tools, this.actions = const []});

  final InkTools tools;

  /// Boutons ajoutés en fin de barre.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = tools;
    final scheme = Theme.of(context).colorScheme;
    Widget tool(InkMode mode, IconData icon, String label) => IconButton(
      tooltip: label,
      isSelected: t.mode == mode,
      onPressed: () => t.select(mode),
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: t.mode == mode ? scheme.secondaryContainer : null,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          tool(InkMode.pen, Icons.edit, 'Stylo'),
          tool(InkMode.highlighter, Icons.border_color, 'Surligneur'),
          tool(InkMode.eraser, Icons.auto_fix_normal, 'Gomme'),
          tool(InkMode.lasso, Icons.gesture, 'Lasso'),
          const SizedBox(width: 12),
          for (final (:name, :color) in inkColors)
            Tooltip(
              message: name,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => t.setColor(color),
                child: Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Color(color),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: t.mode == InkMode.pen && t.color == color
                          ? scheme.primary
                          : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(width: 12),
          for (final (:name, :width) in inkWidths)
            ChoiceChip(
              label: Text(name),
              selected: t.mode == InkMode.pen && t.width == width,
              onSelected: (_) => t.setWidth(width),
            ),
          if (actions.isNotEmpty) const SizedBox(width: 12),
          ...actions,
        ],
      ),
    );
  }
}

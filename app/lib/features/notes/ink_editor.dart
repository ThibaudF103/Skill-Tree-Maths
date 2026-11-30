import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import 'ink_tools.dart';
import 'ink_view.dart';

export 'ink_tools.dart';

/// État de l'éditeur : écriture, outil, annuler / rétablir. Séparé de
/// l'affichage pour être testé sans écran.
///
/// Les auditeurs sont prévenus quand l'écriture ou l'outil changent ; le
/// trait en cours, lui, ne prévient que [live] : suivre le stylet ne
/// reconstruit pas la page.
class InkEditorController extends ChangeNotifier {
  InkEditorController(InkDrawing initial) : _ink = initial {
    tools.addListener(notifyListeners);
  }

  /// Outil, couleur, épaisseur, écriture au doigt : les mêmes outils que
  /// le tableau.
  final tools = InkTools();

  final _live = ValueNotifier(0);

  /// Prévient à chaque changement du trait en cours ([current]).
  Listenable get live => _live;
  void _liveChanged() => _live.value++;

  InkDrawing _ink;
  InkDrawing get ink => _ink;

  final _undo = <InkDrawing>[];
  final _redo = <InkDrawing>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  InkMode get mode => tools.mode;

  /// Le doigt écrit (sinon il fait défiler la page).
  bool get fingerDraws => tools.fingerDraws;
  int get color => tools.color;
  double get width => tools.width;

  /// Position dans la page : gardée, comme [fingerDraws], quand l'éditeur
  /// est retiré puis remis (passage au clavier et retour).
  final scroll = ScrollController();

  void toggleFingerDraws() => tools.toggleFingerDraws();

  InkStroke? _current;
  InkStroke? get current => _current;

  /// Points du trait en cours, complétés sur place (pas de copie à chaque
  /// déplacement du stylet).
  final _points = <InkPoint>[];

  /// Effacement en cours : l'état d'avant, pour un seul « annuler ».
  InkDrawing? _beforeErase;

  /// Dernière position de la gomme : on efface tout le long du geste.
  InkPoint? _lastErase;

  void select(InkMode m) => tools.select(m);

  /// Geste « gomme » du stylet : la gomme, ou l'outil d'avant si elle
  /// est déjà choisie.
  void toggleEraser() => tools.toggleEraser();

  /// Geste « outil précédent » du stylet.
  void switchPrevious() => tools.switchPrevious();

  void setColor(int c) => tools.setColor(c);

  void setWidth(double w) => tools.setWidth(w);

  /// Lasso en cours (coordonnées de la page).
  final _lassoPath = <InkVertex>[];
  List<InkVertex> get lassoPath => _lassoPath;
  var _lassoing = false;

  /// Indices des traits pris au lasso.
  Set<int> selection = const {};

  /// Les traits pris au lasso, ramenés en haut à gauche d'une page.
  InkDrawing get selectedInk => _ink.extract(selection.toList()..sort());

  void clearSelection() {
    if (selection.isEmpty) return;
    selection = const {};
    notifyListeners();
  }

  /// Début d'un trait ; [erasing] : bout gomme du stylet.
  void down(InkPoint p, {bool erasing = false}) {
    if (!erasing && mode == InkMode.lasso) {
      _lassoing = true;
      selection = const {};
      _lassoPath
        ..clear()
        ..add((x: p.x, y: p.y));
      _liveChanged();
      notifyListeners();
      return;
    }
    if (erasing || mode == InkMode.eraser) {
      _beforeErase = _ink;
      _lastErase = null;
      _eraseAt(p);
      return;
    }
    _points
      ..clear()
      ..add(p);
    _current = tools.stroke(_points);
    _liveChanged();
  }

  void move(InkPoint p) {
    if (_lassoing) {
      _lassoPath.add((x: p.x, y: p.y));
      _liveChanged();
      return;
    }
    if (_beforeErase != null) {
      _eraseAt(p);
      return;
    }
    final s = _current;
    if (s == null) return;
    if (inkTooClose(_points.last, p)) return;
    _points.add(p);
    // Nouvel objet (le dessin se rafraîchit), même liste de points.
    _current = InkStroke(
      points: _points,
      color: s.color,
      width: s.width,
      tool: s.tool,
    );
    _liveChanged();
  }

  /// Fin du trait ; vrai si l'écriture a changé.
  bool up() {
    if (_lassoing) {
      _lassoing = false;
      selection = _ink.selectByLasso(List.of(_lassoPath)).toSet();
      _lassoPath.clear();
      _liveChanged();
      notifyListeners();
      return false;
    }
    final before = _beforeErase;
    if (before != null) {
      _beforeErase = null;
      if (identical(before, _ink) ||
          before.strokes.length == _ink.strokes.length) {
        return false;
      }
      _push(before);
      return true;
    }
    final s = _current;
    _current = null;
    if (s == null) return false;
    _liveChanged();
    _push(_ink);
    _ink = _ink.add(
      InkStroke(
        points: List.unmodifiable(_points),
        color: s.color,
        width: s.width,
        tool: s.tool,
      ),
    );
    notifyListeners();
    return true;
  }

  /// Trait abandonné (geste annulé par le système).
  void cancel() {
    _lassoing = false;
    _lassoPath.clear();
    _current = null;
    _liveChanged();
    final before = _beforeErase;
    if (before != null) _ink = before;
    _beforeErase = null;
    notifyListeners();
  }

  void _eraseAt(InkPoint p) {
    final from = _lastErase ?? p;
    _lastErase = p;
    var after = _ink;
    for (final at in inkEraserPath(
      (x: from.x, y: from.y),
      (x: p.x, y: p.y),
      inkEraserRadius,
    )) {
      after = after.erase(at.x, at.y, inkEraserRadius);
    }
    if (after.strokes.length != _ink.strokes.length) {
      _ink = after;
      notifyListeners();
    }
  }

  void _push(InkDrawing before) {
    _undo.add(before);
    _redo.clear();
    // Les indices de la sélection ne valent plus.
    selection = const {};
  }

  void undo() {
    if (_undo.isEmpty) return;
    selection = const {};
    _redo.add(_ink);
    _ink = _undo.removeLast();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    selection = const {};
    _undo.add(_ink);
    _ink = _redo.removeLast();
    notifyListeners();
  }

  void clear() {
    if (_ink.isEmpty) return;
    _push(_ink);
    _ink = InkDrawing.empty;
    notifyListeners();
  }

  @override
  void dispose() {
    tools.dispose();
    _live.dispose();
    scroll.dispose();
    super.dispose();
  }
}

/// Écriture manuscrite, comme l'app Notes de l'iPad : la page occupe toute
/// la place, sous la palette d'écriture partagée avec le tableau
/// ([InkPalette] : outils, annuler / rétablir, gestes de l'Apple Pencil).
/// Stylet (Apple Pencil), souris ou, sur demande, doigt ; avec un stylet, le
/// doigt fait défiler la page et la paume posée n'écrit pas.
///
/// L'écriture vit dans [controller] ; chaque modification est signalée par
/// [onChanged], l'enregistrement revient à l'appelant.
class InkEditor extends StatefulWidget {
  const InkEditor({
    super.key,
    required this.controller,
    required this.onChanged,
    this.onCreateFromSelection,
  });

  final InkEditorController controller;
  final VoidCallback onChanged;

  /// « Créer une connaissance » avec les traits pris au lasso (ramenés en
  /// haut à gauche d'une page) ; sans lui, pas de bouton.
  final ValueChanged<InkDrawing>? onCreateFromSelection;

  /// Bouton rond qui déplie et replie la palette (tests).
  static const paletteButtonKey = InkPalette.buttonKey;

  /// Palette dépliée (tests).
  static const paletteKey = InkPalette.paletteKey;

  @override
  State<InkEditor> createState() => _InkEditorState();
}

class _InkEditorState extends State<InkEditor> {
  /// Appareil du trait en cours.
  int? _pointer;

  InkEditorController get _controller => widget.controller;

  void _changed() => widget.onChanged();

  bool _draws(PointerDeviceKind kind) =>
      inkPointerDraws(kind, fingerDraws: _controller.fingerDraws);

  InkPoint _point(PointerEvent e, double scale) => (
    x: e.localPosition.dx / scale,
    y: e.localPosition.dy / scale,
    pressure: inkPressure(e),
  );

  /// Marge des boutons flottants au bord de la page.
  static const _margin = 12.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = _controller;
    // Les boutons flottants ne captent que les touchers qui commencent
    // sur eux : un trait commencé dans la page passe dessous sans être
    // interrompu (le stylet garde la cible de son premier contact).
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Stack(
        children: [
          Positioned.fill(child: _page(c, scheme)),
          Positioned.fill(
            child: InkPalette(
              tools: c.tools,
              canUndo: c.canUndo,
              canRedo: c.canRedo,
              onUndo: () {
                c.undo();
                _changed();
              },
              onRedo: () {
                c.redo();
                _changed();
              },
              actions: [
                IconButton(
                  tooltip: 'Tout effacer',
                  onPressed: c.ink.isEmpty
                      ? null
                      : () {
                          c.clear();
                          _changed();
                        },
                  icon: const Icon(Icons.delete_sweep_outlined),
                ),
              ],
            ),
          ),
          if (c.selection.isNotEmpty && widget.onCreateFromSelection != null)
            Positioned(
              left: _margin,
              bottom: _margin,
              child: FilledButton.icon(
                onPressed: () => widget.onCreateFromSelection!(c.selectedInk),
                icon: const Icon(Icons.add_card),
                label: const Text('Créer une connaissance'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _page(InkEditorController c, ColorScheme scheme) => LayoutBuilder(
    builder: (context, constraints) {
      final width = math.min(
        constraints.maxWidth,
        InkDrawing.pageWidth * InkDrawing.maxScale,
      );
      final scale = width / InkDrawing.pageWidth;
      // Toujours une page de marge sous l'écriture.
      final height = math.max(
        constraints.maxHeight,
        (c.ink.bottom + 800) * scale,
      );
      return ScrollConfiguration(
        // Le stylet et la souris écrivent, le doigt défile.
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: c.fingerDraws
              ? const {}
              : const {PointerDeviceKind.touch, PointerDeviceKind.trackpad},
        ),
        child: Scrollbar(
          controller: c.scroll,
          thumbVisibility: c.fingerDraws,
          child: SingleChildScrollView(
            controller: c.scroll,
            child: Center(
              child: Listener(
                onPointerDown: (e) {
                  if (_pointer != null || !_draws(e.kind)) return;
                  if (e.kind == PointerDeviceKind.mouse &&
                      e.buttons != kPrimaryMouseButton) {
                    return;
                  }
                  _pointer = e.pointer;
                  c.down(
                    _point(e, scale),
                    erasing: e.kind == PointerDeviceKind.invertedStylus,
                  );
                },
                onPointerMove: (e) {
                  if (e.pointer == _pointer) c.move(_point(e, scale));
                },
                onPointerUp: (e) {
                  if (e.pointer != _pointer) return;
                  _pointer = null;
                  if (c.up()) _changed();
                },
                onPointerCancel: (e) {
                  if (e.pointer != _pointer) return;
                  _pointer = null;
                  c.cancel();
                },
                child: Container(
                  width: width,
                  height: height,
                  color: scheme.surface,
                  // Deux calques : l'écriture enregistrée ne se redessine
                  // pas à chaque point du trait en cours.
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Même ordre que l'écriture enregistrée : surligneur
                      // sous le stylo.
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: InkPainter(
                            ink: InkDrawing.empty,
                            scale: scale,
                            lines: scheme.outlineVariant.withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _LivePainter(c, scale, InkTool.highlighter),
                        ),
                      ),
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: InkPainter(ink: c.ink, scale: scale),
                        ),
                      ),
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _LivePainter(c, scale, InkTool.pen),
                        ),
                      ),
                      // Lasso et traits pris.
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _LassoPainter(c, scale, scheme.primary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Trait en cours de l'outil [tool], redessiné à chaque point sans
/// toucher au reste de la page.
class _LivePainter extends CustomPainter {
  _LivePainter(this.controller, this.scale, this.tool)
    : super(repaint: controller.live);

  final InkEditorController controller;
  final double scale;
  final InkTool tool;

  @override
  void paint(Canvas canvas, Size size) {
    final s = controller.current;
    if (s == null || s.tool != tool) return;
    InkPainter(
      ink: InkDrawing.empty,
      scale: scale,
      current: s,
    ).paint(canvas, size);
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.controller != controller || old.scale != scale || old.tool != tool;
}

/// Lasso en cours et traits pris au lasso, mis en évidence.
class _LassoPainter extends CustomPainter {
  _LassoPainter(this.controller, this.scale, this.accent)
    : super(repaint: Listenable.merge([controller.live, controller]));

  final InkEditorController controller;
  final double scale;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final c = controller;
    paintSelectionHalo(
      canvas,
      [
        for (final i in c.selection)
          if (i < c.ink.strokes.length) c.ink.strokes[i],
      ],
      scale,
      accent,
    );
    paintLasso(canvas, c.lassoPath, scale, accent);
  }

  @override
  bool shouldRepaint(_LassoPainter old) =>
      old.controller != controller ||
      old.scale != scale ||
      old.accent != accent;
}

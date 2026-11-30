import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:verger_core/verger_core.dart';

import '../../ui/item_glyph.dart';
import '../../ui/labels.dart';
import '../../ui/math_text.dart';
import '../notes/ink_view.dart';

/// Niveau de détail du tableau selon le zoom (zoom sémantique).
enum BoardDetail {
  /// De loin : titres des régions en grand, cartes en blocs colorés.
  far,

  /// À mi-distance : titres des cartes en texte simple.
  mid,

  /// De près : titres des cartes avec leurs formules.
  near;

  /// En dessous : vue de loin.
  static const farBelow = BoardLod.farBelow;

  /// À partir de : rendu LaTeX des cartes.
  static const latexFrom = BoardLod.latexFrom;

  static BoardDetail of(double scale) => scale < farBelow
      ? far
      : scale < latexFrom
      ? mid
      : near;
}

/// Région prête à dessiner.
class SceneRegion {
  const SceneRegion({
    required this.node,
    required this.rect,
    required this.depth,
    required this.color,
  });

  final KnowledgeNode node;

  /// Rectangle dans le repère du dessin (voir [BoardScene.origin]).
  final Rect rect;
  final int depth;

  /// Couleur de l'arbre auquel appartient la région.
  final Color color;
}

/// Carte prête à dessiner.
class SceneCard {
  const SceneCard({
    required this.item,
    required this.rect,
    required this.mastery,
    required this.color,
    this.ink,
    this.isReference = false,
  });

  final KnowledgeItem item;
  final Rect rect;

  /// Référence sur un tableau de leçon (la carte vit dans sa région du
  /// tableau principal).
  final bool isReference;

  /// Partie écrite à la main (montrée de près), s'il y en a une.
  final InkDrawing? ink;

  /// Maîtrise entre 0 et 1 (0 pour une connaissance nouvelle).
  final double mastery;
  final Color color;
}

/// Contenu du tableau, dans le repère du dessin : le coin supérieur gauche
/// du dessin est le point [origin] du tableau.
class BoardScene {
  BoardScene._({
    required this.regions,
    required this.cards,
    required this.strokes,
    required this.origin,
    required this.size,
    required this.config,
  });

  /// Couleurs des arbres, dans l'ordre des arbres.
  static const palette = [
    Color(0xFF3F7CAC), // bleu
    Color(0xFF5B7F5E), // vert
    Color(0xFFC8553D), // brique
    Color(0xFF8E6BB0), // violet
    Color(0xFFD08C2E), // ocre
    Color(0xFF2E8C8C), // sarcelle
    Color(0xFFB0507A), // framboise
    Color(0xFF7A6248), // écorce
  ];

  /// Couleur de « Non classées ».
  static const unsortedColor = Color(0xFF8A8A8A);

  /// Marge autour du contenu.
  static const margin = 400.0;

  /// [mastery] : maîtrise d'une connaissance (0 si nouvelle).
  factory BoardScene.build({
    required List<KnowledgeNode> nodes,
    required List<KnowledgeItem> items,
    required BoardLayout layout,
    BoardLayoutConfig config = const BoardLayoutConfig(),
    double Function(KnowledgeItem item)? mastery,
    Map<String, InkDrawing> writtenInk = const {},
    List<BoardStroke> strokes = const [],
    bool references = false,
  }) {
    final byId = {for (final n in nodes) n.id: n};
    final roots =
        nodes
            .where((n) => n.parentId == null || !byId.containsKey(n.parentId))
            .toList()
          ..sort((a, b) {
            final s = a.sortIndex.compareTo(b.sortIndex);
            if (s != 0) return s;
            final d = a.createdAt.compareTo(b.createdAt);
            return d != 0 ? d : a.id.compareTo(b.id);
          });
    final rootIndex = {for (final (i, r) in roots.indexed) r.id: i};
    final depth = <String, int>{};
    final colorOf = <String, Color>{};
    int depthOf(KnowledgeNode n) {
      final known = depth[n.id];
      if (known != null) return known;
      final parent = byId[n.parentId];
      final d = parent == null ? 0 : depthOf(parent) + 1;
      colorOf[n.id] = parent == null
          ? (n.isUnsorted
                ? unsortedColor
                : palette[rootIndex[n.id]! % palette.length])
          : colorOf[parent.id]!;
      return depth[n.id] = d;
    }

    // L'écriture libre fait partie du tableau.
    var bounds = layout.bounds;
    for (final s in strokes) {
      bounds = bounds == null ? s.bounds : bounds.union(s.bounds);
    }
    bounds ??= const BoardRect(0, 0, 0, 0);
    final origin = Offset(
      math.min(0, bounds.x) - margin,
      math.min(0, bounds.y) - margin,
    );
    Rect local(BoardRect r) =>
        Rect.fromLTWH(r.x - origin.dx, r.y - origin.dy, r.width, r.height);

    // Couleur de l'arbre de chaque nœud (une référence sur un tableau de
    // leçon prend celle de l'arbre de sa carte).
    for (final n in nodes) {
      depthOf(n);
    }
    final regions = [
      for (final n in nodes)
        if (layout.regions[n.id] case final r?)
          SceneRegion(
            node: n,
            rect: local(r),
            depth: depthOf(n),
            color: colorOf[n.id]!,
          ),
    ]..sort((a, b) => a.depth.compareTo(b.depth));
    final cards = [
      for (final i in items)
        if (layout.cards[i.id] case final p? when colorOf.containsKey(i.nodeId))
          SceneCard(
            item: i,
            rect: local(
              BoardRect.at(
                p,
                i.boardSize?.width ?? config.cardWidth,
                i.boardSize?.height ?? config.cardHeight,
              ),
            ),
            mastery: mastery?.call(i) ?? 0,
            color: colorOf[i.nodeId]!,
            ink: writtenInk[i.id],
            isReference: references,
          ),
    ];
    return BoardScene._(
      regions: regions,
      cards: cards,
      strokes: strokes,
      origin: origin,
      size: Size(
        bounds.right - origin.dx + margin,
        bounds.bottom - origin.dy + margin,
      ),
      config: config,
    );
  }

  /// Des plus grandes (arbres) aux plus petites : les sous-régions sont
  /// dessinées par-dessus.
  final List<SceneRegion> regions;
  final List<SceneCard> cards;

  /// Écriture libre (coordonnées du tableau).
  final List<BoardStroke> strokes;
  final Offset origin;
  final Size size;
  final BoardLayoutConfig config;

  /// Rectangle englobant le contenu (sans la marge), repère du dessin.
  Rect get contentRect => Rect.fromLTWH(
    margin,
    margin,
    math.max(0, size.width - 2 * margin),
    math.max(0, size.height - 2 * margin),
  );
}

/// Ce qui est construit : zone visible élargie et arrondie, niveau de
/// détail, palier de zoom. Ne change qu'en sortant d'une case de la grille
/// ou en changeant de palier : le reste du temps, rien n'est reconstruit.
@immutable
class _View {
  const _View(this.area, this.detail, this.step);

  final Rect area;
  final BoardDetail detail;
  final int step;

  /// Paliers de zoom : facteur 1,25.
  static const _ratio = 1.25;

  double get scale => math.pow(_ratio, step).toDouble();

  static _View of(Matrix4 matrix, Size viewport) {
    final scale = matrix.getMaxScaleOnAxis();
    final step = (math.log(scale) / math.log(_ratio)).floor();
    final inverse = Matrix4.inverted(matrix);
    final visible = Rect.fromPoints(
      MatrixUtils.transformPoint(inverse, Offset.zero),
      MatrixUtils.transformPoint(inverse, viewport.bottomRight(Offset.zero)),
    );
    // Case de la grille : un huitième de la plus grande dimension visible
    // au palier courant, et une case de marge de chaque côté : environ
    // deux fois la zone visible est construite, et un défilement ne
    // reconstruit qu'en franchissant une case.
    final cell =
        math.max(viewport.width, viewport.height) / math.pow(_ratio, step) / 8;
    double down(double v) => (v / cell).floorToDouble() * cell;
    double up(double v) => (v / cell).ceilToDouble() * cell;
    return _View(
      Rect.fromLTRB(
        down(visible.left - cell),
        down(visible.top - cell),
        up(visible.right + cell),
        up(visible.bottom + cell),
      ),
      BoardDetail.of(scale),
      step,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _View &&
      other.area == area &&
      other.detail == detail &&
      other.step == step;

  @override
  int get hashCode => Object.hash(area, detail, step);
}

/// Élément saisi en mode édition.
sealed class BoardTarget {
  const BoardTarget();
}

/// Carte d'une connaissance.
final class CardTarget extends BoardTarget {
  const CardTarget(this.itemId);
  final String itemId;
}

/// Région d'un nœud, par son bandeau de titre.
final class RegionTarget extends BoardTarget {
  const RegionTarget(this.nodeId);
  final String nodeId;
}

/// Poignée de redimensionnement : côtés tirés ([hx], [hy] : -1 gauche /
/// haut, 1 droite / bas, 0 aucun).
final class ResizeTarget extends BoardTarget {
  const ResizeTarget(this.nodeId, this.hx, this.hy);
  final String nodeId;
  final int hx;
  final int hy;
}

/// Aperçu d'un geste d'édition, dans le repère du dessin.
@immutable
class BoardDrag {
  const BoardDrag({
    required this.target,
    this.delta = Offset.zero,
    this.resized,
    this.highlight,
  });

  final BoardTarget target;

  /// Déplacement d'une carte ou d'une région.
  final Offset delta;

  /// Nouveau rectangle d'une région redimensionnée.
  final Rect? resized;

  /// Région d'arrivée, mise en évidence.
  final String? highlight;
}

/// Dessin du tableau, à placer dans un `InteractiveViewer` (non contraint)
/// piloté par [controller]. Seuls les régions et cartes qui touchent la
/// zone visible sont construites.
class BoardCanvas extends StatefulWidget {
  const BoardCanvas({
    super.key,
    required this.scene,
    required this.controller,
    required this.viewport,
    this.onOpenItem,
    this.onOpenNode,
    this.editing = false,
    this.drag,
    this.onEditDown,
    this.liveStroke,
    this.lasso,
    this.selectedStrokes = const {},
    this.hiddenStrokes = const {},
    this.links = const [],
    this.visibleLinkTypes = const {...ItemLinkType.values},
    this.selectedLink,
    this.highlighted,
    this.linkDraft,
    this.onConnectorDown,
    this.onArrowTap,
    this.onLongPressItem,
    this.picked = const {},
    this.flashRegion,
  });

  /// Région mise en évidence un instant (résultat d'une recherche).
  final String? flashRegion;

  /// Appui long sur une carte (sélection pour une leçon, actions d'une
  /// référence).
  final ValueChanged<KnowledgeItem>? onLongPressItem;

  /// Cartes choisies (mises en évidence).
  final Set<String> picked;

  /// Liens entre cartes (prérequis compris), dessinés en flèches.
  final List<ItemLink> links;

  /// Types de liens montrés.
  final Set<ItemLinkType> visibleLinkTypes;

  /// Flèche sélectionnée (mise en évidence).
  final ItemLink? selectedLink;

  /// Cartes mises en évidence (un modèle et ses cas) ; les autres
  /// s'estompent. `null` : aucune mise en évidence.
  final Set<String>? highlighted;

  /// Lien en cours de tracé (de la carte source au doigt), repère du dessin.
  final ValueListenable<({String fromId, Offset to})?>? linkDraft;

  /// Appui sur la poignée de liaison d'une carte (mode édition).
  final void Function(PointerDownEvent event, String itemId)? onConnectorDown;

  /// Toucher d'une flèche.
  final ValueChanged<ItemLink>? onArrowTap;

  /// Trait en cours d'écriture, en coordonnées du tableau.
  final ValueListenable<InkStroke?>? liveStroke;

  /// Lasso en cours (coordonnées du tableau).
  final ValueListenable<List<InkVertex>>? lasso;

  /// Traits pris au lasso (mis en évidence).
  final Set<String> selectedStrokes;

  /// Traits gommés, pas encore retirés de la base.
  final Set<String> hiddenStrokes;

  /// Poignée de liaison d'une carte (tests).
  static Key connectorKey(String itemId) => ValueKey('connector $itemId');

  /// Mode édition : cartes, bandeaux de titre et poignées saisissables.
  final bool editing;

  /// Geste d'édition en cours (aperçu).
  final BoardDrag? drag;

  /// Appui sur un élément saisissable (mode édition) ; la page suit
  /// ensuite le geste.
  final void Function(PointerDownEvent event, BoardTarget target)? onEditDown;

  final BoardScene scene;
  final TransformationController controller;

  /// Taille de la vue (écran) ; vide : tout est construit.
  final Size viewport;
  final ValueChanged<KnowledgeItem>? onOpenItem;
  final ValueChanged<KnowledgeNode>? onOpenNode;

  @override
  State<BoardCanvas> createState() => _BoardCanvasState();
}

class _BoardCanvasState extends State<BoardCanvas> {
  late _View _view;

  @override
  void initState() {
    super.initState();
    _view = _compute();
    widget.controller.addListener(_onTransform);
  }

  @override
  void didUpdateWidget(BoardCanvas old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onTransform);
      widget.controller.addListener(_onTransform);
    }
    _view = _compute();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTransform);
    super.dispose();
  }

  _View _compute() {
    final matrix = widget.controller.value;
    if (widget.viewport.isEmpty) {
      return _View(
        Offset.zero & widget.scene.size,
        BoardDetail.of(matrix.getMaxScaleOnAxis()),
        0,
      );
    }
    return _View.of(matrix, widget.viewport);
  }

  void _onTransform() {
    final next = _compute();
    if (next != _view) setState(() => _view = next);
  }

  @override
  Widget build(BuildContext context) {
    final scene = widget.scene;
    final view = _view;
    final far = view.detail == BoardDetail.far;
    final drag = widget.drag;
    final editing = widget.editing;

    // Aperçu du geste en cours : éléments déplacés ou redimensionnés.
    final moving = <String>{};
    var offset = Offset.zero;
    String? movingCard;
    String? resized;
    switch (drag?.target) {
      case CardTarget(:final itemId):
        movingCard = itemId;
        offset = drag!.delta;
      case RegionTarget(:final nodeId):
        moving.add(nodeId);
        for (final r in scene.regions) {
          if (moving.contains(r.node.parentId)) moving.add(r.node.id);
        }
        offset = drag!.delta;
      case ResizeTarget(:final nodeId):
        resized = nodeId;
      case null:
    }
    Rect regionRect(SceneRegion r) => r.node.id == resized
        ? drag!.resized ?? r.rect
        : moving.contains(r.node.id)
        ? r.rect.shift(offset)
        : r.rect;
    Rect cardRect(SceneCard c) =>
        c.item.id == movingCard || moving.contains(c.item.nodeId)
        ? c.rect.shift(offset)
        : c.rect;
    bool isMoving(SceneRegion r) => moving.contains(r.node.id);

    final regions = [
      for (final r in scene.regions)
        if (regionRect(r).overlaps(view.area)) r,
    ]..sort((a, b) => (isMoving(a) ? 1 : 0).compareTo(isMoving(b) ? 1 : 0));
    final cards = [
      for (final c in scene.cards)
        if (c.item.id != movingCard && cardRect(c).overlaps(view.area)) c,
      ...scene.cards.where((c) => c.item.id == movingCard),
    ];
    // Zone de prise des poignées : 36 px à l'écran.
    final grip = 36 / view.scale;

    // Flèches des liens : seules celles qui touchent la zone construite ;
    // de loin, aucune (illisibles et coûteuses).
    final rects = <String, BoardRect>{
      for (final c in scene.cards)
        c.item.id: () {
          final r = cardRect(c);
          return BoardRect(r.left, r.top, r.width, r.height);
        }(),
    };
    // Un tableau sans régions (leçon) n'a rien à regrouper : ses flèches
    // restent une à une, même de loin.
    final aggregate = far && scene.regions.isNotEmpty;
    final arrows = aggregate
        ? const <BoardArrow>[]
        : boardArrows(
            widget.links,
            rects,
            types: widget.visibleLinkTypes,
            view: BoardRect(
              view.area.left,
              view.area.top,
              view.area.width,
              view.area.height,
            ),
          );
    final highlighted = widget.highlighted;

    void onTapNode(SceneRegion r) => widget.onOpenNode?.call(r.node);

    return SizedBox.fromSize(
      size: scene.size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final r in regions)
            Positioned.fromRect(
              key: ValueKey('region ${r.node.id}'),
              rect: regionRect(r),
              child: _RegionBox(
                region: r,
                band: scene.config.titleBand(r.depth),
                showTitle: !far,
                highlight:
                    drag?.highlight == r.node.id ||
                    widget.flashRegion == r.node.id,
                onTap: widget.onOpenNode == null ? null : () => onTapNode(r),
              ),
            ),
          if (arrows.isNotEmpty)
            Positioned.fill(
              key: const ValueKey('arrows'),
              child: _ArrowLayer(
                arrows: arrows,
                selected: widget.selectedLink,
                highlighted: highlighted,
                scale: view.scale,
                onTap: widget.onArrowTap,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                selectedColor: Theme.of(context).colorScheme.primary,
                // Les bandeaux de titre gardent leurs touchers (ouvrir le
                // nœud, saisir la région).
                titleBands: [
                  for (final r in regions)
                    Rect.fromLTWH(
                      regionRect(r).left,
                      regionRect(r).top,
                      regionRect(r).width,
                      scene.config.titleBand(r.depth),
                    ),
                ],
              ),
            ),
          // Édition : bandeau de titre à saisir pour déplacer la région.
          if (editing && !far)
            for (final r in regions)
              Positioned(
                key: ValueKey('grip ${r.node.id}'),
                left: regionRect(r).left,
                top: regionRect(r).top,
                width: regionRect(r).width,
                height: scene.config.titleBand(r.depth),
                child: _EditHandle(
                  target: RegionTarget(r.node.id),
                  cursor: SystemMouseCursors.grab,
                  onDown: widget.onEditDown,
                  onTap: () => onTapNode(r),
                ),
              ),
          if (far)
            Positioned.fill(
              key: const ValueKey('blocks'),
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _BlocksPainter([
                    for (final c in cards)
                      c.rect == cardRect(c)
                          ? c
                          : SceneCard(
                              item: c.item,
                              rect: cardRect(c),
                              mastery: c.mastery,
                              color: c.color,
                            ),
                  ], Theme.of(context).colorScheme),
                ),
              ),
            )
          else
            for (final c in cards)
              Positioned.fromRect(
                key: ValueKey('card ${c.item.id}'),
                rect: cardRect(c),
                child: Opacity(
                  // Un modèle sélectionné : le reste s'estompe.
                  opacity:
                      highlighted == null || highlighted.contains(c.item.id)
                      ? 1
                      : 0.25,
                  child: _maybeEditable(
                    editing,
                    CardTarget(c.item.id),
                    BoardCard(
                      card: c,
                      latex: view.detail == BoardDetail.near,
                      lifted: c.item.id == movingCard,
                      emphasized:
                          (highlighted?.contains(c.item.id) ?? false) ||
                          widget.picked.contains(c.item.id),
                      onTap: widget.onOpenItem == null
                          ? null
                          : () => widget.onOpenItem!(c.item),
                      onLongPress: widget.onLongPressItem == null
                          ? null
                          : () => widget.onLongPressItem!(c.item),
                    ),
                  ),
                ),
              ),
          // Édition : poignée de liaison au bord droit de chaque carte.
          if (editing && !far && widget.onConnectorDown != null)
            for (final c in cards)
              Positioned(
                key: CanvasConnector.keyOf(c.item.id),
                left: cardRect(c).right - grip / 2,
                top: cardRect(c).center.dy - grip / 2,
                width: grip,
                height: grip,
                child: CanvasConnector(
                  size: grip,
                  color: c.color,
                  onDown: (e) => widget.onConnectorDown!(e, c.item.id),
                ),
              ),
          if (widget.linkDraft != null)
            Positioned.fill(
              key: const ValueKey('link draft'),
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _LinkDraftPainter(
                      widget.linkDraft!,
                      rects,
                      Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ),
          // Écriture libre, au-dessus des cartes : seule la partie visible.
          // Calque à part, mis en cache : écrire un trait ne le redessine
          // pas, ni les cartes.
          // De très loin, l'écriture n'est plus dessinée ; de loin, elle est
          // simplifiée (moins de points).
          if (BoardLod.inkVisible(view.scale))
            Positioned.fill(
              key: const ValueKey('strokes'),
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _StrokesPainter(
                      [
                        for (final s in scene.strokes)
                          if (!widget.hiddenStrokes.contains(s.id) &&
                              _local(
                                s.bounds,
                                scene.origin,
                              ).overlaps(view.area))
                            s,
                      ],
                      scene.origin,
                      widget.selectedStrokes,
                      Theme.of(context).colorScheme.primary,
                      tolerance: BoardLod.inkTolerance(view.scale),
                      level: view.step,
                    ),
                  ),
                ),
              ),
            ),
          // De loin : les liens regroupés par paire de régions, comptés.
          if (aggregate && widget.links.isNotEmpty)
            Positioned.fill(
              key: const ValueKey('aggregated arrows'),
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _AggregatedPainter(
                    aggregateLinks(
                      widget.links,
                      nodeOfItem: {
                        for (final c in scene.cards) c.item.id: c.item.nodeId,
                      },
                      parentOf: {
                        for (final r in scene.regions)
                          r.node.id: r.node.parentId,
                      },
                      regions: {
                        for (final r in scene.regions)
                          r.node.id: BoardRect(
                            r.rect.left,
                            r.rect.top,
                            r.rect.width,
                            r.rect.height,
                          ),
                      },
                      // Très loin : entre arbres ; sinon entre chapitres.
                      depth: view.scale < 0.12 ? 0 : 1,
                      types: widget.visibleLinkTypes,
                      view: BoardRect(
                        view.area.left,
                        view.area.top,
                        view.area.width,
                        view.area.height,
                      ),
                    ),
                    view.scale,
                    Theme.of(context).colorScheme.onSurfaceVariant,
                    Theme.of(context).colorScheme.surface,
                  ),
                ),
              ),
            ),
          // Trait en cours et lasso : seul ce calque suit le stylet.
          Positioned.fill(
            key: const ValueKey('live ink'),
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _LiveInkPainter(
                    widget.liveStroke,
                    widget.lasso,
                    scene.origin,
                    Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
          if (far)
            for (final r in regions)
              if (_FarLabel.fits(r, view.scale))
                Positioned(
                  key: ValueKey('label ${r.node.id}'),
                  left: regionRect(r).left + scene.config.padding / 2,
                  top: regionRect(r).top + scene.config.padding / 2,
                  width: r.rect.width - scene.config.padding,
                  child: _maybeEditable(
                    editing,
                    RegionTarget(r.node.id),
                    _FarLabel(
                      region: r,
                      scale: view.scale,
                      onTap: widget.onOpenNode == null
                          ? null
                          : () => onTapNode(r),
                    ),
                  ),
                ),
          // Édition : poignées de redimensionnement (bords et coins).
          if (editing)
            for (final r in regions)
              for (final h in _handles)
                Positioned.fromRect(
                  key: ValueKey('resize ${r.node.id} ${h.$1} ${h.$2}'),
                  rect: _handleRect(regionRect(r), h.$1, h.$2, grip),
                  child: _EditHandle(
                    target: ResizeTarget(r.node.id, h.$1, h.$2),
                    cursor: _cursor(h.$1, h.$2),
                    onDown: widget.onEditDown,
                    mark: h.$1 != 0 && h.$2 != 0
                        ? r.color.withValues(alpha: 0.9)
                        : null,
                    markSize: 12 / view.scale,
                  ),
                ),
        ],
      ),
    );
  }

  Widget _maybeEditable(bool editing, BoardTarget target, Widget child) {
    if (!editing) return child;
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Listener(
        onPointerDown: (e) => widget.onEditDown?.call(e, target),
        child: child,
      ),
    );
  }

  /// Côtés tirés par chaque poignée : -1 gauche / haut, 1 droite / bas.
  static const _handles = [
    (-1, -1), (0, -1), (1, -1), //
    (-1, 0), (1, 0), //
    (-1, 1), (0, 1), (1, 1),
  ];

  static Rect _handleRect(Rect r, int hx, int hy, double grip) {
    double along(int h, double start, double end) => switch (h) {
      -1 => start - grip / 2,
      1 => end - grip / 2,
      _ => start + grip / 2,
    };
    final left = along(hx, r.left, r.right);
    final top = along(hy, r.top, r.bottom);
    final width = hx == 0 ? math.max(0.0, r.width - grip) : grip;
    final height = hy == 0 ? math.max(0.0, r.height - grip) : grip;
    return Rect.fromLTWH(left, top, width, height);
  }

  static MouseCursor _cursor(int hx, int hy) => switch ((hx, hy)) {
    (0, _) => SystemMouseCursors.resizeUpDown,
    (_, 0) => SystemMouseCursors.resizeLeftRight,
    (-1, -1) || (1, 1) => SystemMouseCursors.resizeUpLeftDownRight,
    _ => SystemMouseCursors.resizeUpRightDownLeft,
  };
}

/// Élément saisissable en mode édition : signale l'appui (le geste est
/// suivi par la page), et garde le toucher simple.
class _EditHandle extends StatelessWidget {
  const _EditHandle({
    required this.target,
    required this.cursor,
    this.onDown,
    this.onTap,
    this.mark,
    this.markSize = 12,
  });

  final BoardTarget target;
  final MouseCursor cursor;
  final void Function(PointerDownEvent event, BoardTarget target)? onDown;
  final VoidCallback? onTap;

  /// Repère visible (coins), sinon zone invisible.
  final Color? mark;
  final double markSize;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: cursor,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => onDown?.call(e, target),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: mark == null
              ? const SizedBox.expand()
              : Center(
                  child: Container(
                    width: markSize,
                    height: markSize,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: mark!, width: markSize / 5),
                      borderRadius: BorderRadius.circular(markSize / 4),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Fond, bord et titre d'une région : plus marqués pour un arbre.
class _RegionBox extends StatelessWidget {
  const _RegionBox({
    required this.region,
    required this.band,
    required this.showTitle,
    this.highlight = false,
    this.onTap,
  });

  final SceneRegion region;
  final double band;
  final bool showTitle;

  /// Région d'arrivée du geste en cours.
  final bool highlight;
  final VoidCallback? onTap;

  static double radius(int depth) => switch (depth) {
    0 => 28,
    1 => 18,
    _ => 12,
  };

  static double fontSize(int depth) => switch (depth) {
    0 => 40,
    1 => 28,
    _ => 20,
  };

  @override
  Widget build(BuildContext context) {
    final color = region.color;
    final depth = region.depth;
    return DecoratedBox(
      decoration: BoxDecoration(
        // Fonds translucides : une région imbriquée paraît plus foncée.
        color: highlight
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.12)
            : color.withValues(alpha: depth == 0 ? 0.05 : 0.07),
        borderRadius: BorderRadius.circular(radius(depth)),
        border: Border.all(
          color: highlight
              ? Theme.of(context).colorScheme.primary
              : color.withValues(alpha: depth == 0 ? 0.8 : 0.55),
          width:
              switch (depth) {
                0 => 4,
                1 => 2.5,
                _ => 1.5,
              } *
              (highlight ? 2.5 : 1),
        ),
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: band,
          child: !showTitle
              ? null
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: band * 0.4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        region.node.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: fontSize(depth),
                          fontWeight: depth == 0
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: Color.lerp(color, Colors.black, 0.25),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Titre d'une région vu de loin : taille constante à l'écran (au palier
/// de zoom près).
class _FarLabel extends StatelessWidget {
  const _FarLabel({required this.region, required this.scale, this.onTap});

  final SceneRegion region;
  final double scale;
  final VoidCallback? onTap;

  /// Taille à l'écran, selon la profondeur.
  static double screenSize(int depth) => switch (depth) {
    0 => 26,
    1 => 18,
    _ => 14,
  };

  /// Assez de place à l'écran pour un titre lisible.
  static bool fits(SceneRegion r, double scale) =>
      r.rect.width * scale >= 90 &&
      r.rect.height * scale >= screenSize(r.depth) * 2;

  @override
  Widget build(BuildContext context) {
    final size = screenSize(region.depth) / scale;
    final color = region.color;
    return Align(
      alignment: Alignment.topLeft,
      child: GestureDetector(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(
              context,
            ).colorScheme.surface.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(size / 3),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: size / 3,
              vertical: size / 8,
            ),
            child: Text(
              region.node.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: size,
                height: 1.15,
                fontWeight: region.depth == 0
                    ? FontWeight.w700
                    : FontWeight.w600,
                color: Color.lerp(color, Colors.black, 0.25),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Zone d'écriture d'une carte qui montre sa partie écrite : la carte moins
/// ses marges et la ligne du titre. Son coin est l'origine de la page de la
/// note-verso, à l'échelle 1 (écrire sur une carte, la dessiner, sa taille).
const cardInkInsets = EdgeInsets.fromLTRB(8, 32, 10, 6);

/// Zone d'écriture de [card], sur le tableau.
Rect cardInkArea(SceneCard card, Offset origin) =>
    cardInkInsets.deflateRect(card.rect.shift(origin));

/// Vrai si la carte montre son écriture telle quelle (à l'échelle 1,
/// depuis le coin de sa zone d'écriture) : elle y tient entière. Seule une
/// telle carte reçoit les traits écrits sur elle depuis le tableau.
bool cardInkAtScale(SceneCard card) {
  final area = cardInkInsets.deflateRect(card.rect);
  final ink = card.ink;
  return ink != null && inkFitsArea(ink, area.width, area.height);
}

/// Couleur de fond d'une carte selon sa maîtrise (comme l'arbre de
/// compétences) : neutre si nouvelle, de plus en plus soutenue ensuite.
Color cardColor(SceneCard card, ColorScheme scheme) =>
    card.item.scheduling.isNew
    ? scheme.surface
    : Color.lerp(
        scheme.surface,
        scheme.primaryContainer,
        0.35 + 0.65 * card.mastery,
      )!;

/// Carte d'une connaissance : glyphe (type et stade) et titre / recto.
class BoardCard extends StatelessWidget {
  const BoardCard({
    super.key,
    required this.card,
    required this.latex,
    this.lifted = false,
    this.emphasized = false,
    this.onTap,
    this.onLongPress,
  });

  final SceneCard card;
  final VoidCallback? onLongPress;

  /// Mise en évidence (un modèle sélectionné et ses cas).
  final bool emphasized;

  /// En train d'être déplacée : soulevée (ombre).
  final bool lifted;

  /// Titre avec ses formules (sinon texte simple, plus léger).
  final bool latex;
  final VoidCallback? onTap;

  /// De près, une carte écrite à la main : titre sur une ligne, puis
  /// l'écriture à l'échelle de la carte.
  Widget _inked(InkDrawing ink, ThemeData theme, TextStyle style) {
    final item = card.item;
    const insets = cardInkInsets;
    return Stack(
      children: [
        Positioned(
          left: insets.left,
          right: insets.right,
          top: 8,
          height: 20,
          child: Row(
            children: [
              ItemGlyph(
                family: item.kind.family,
                stage: GrowthStage.of(item.scheduling),
                size: 20,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.title.replaceAll(r'$', ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: insets,
            child: cardInkAtScale(card)
                // L'écriture à l'échelle du tableau, depuis le coin de la
                // zone d'écriture (l'origine de la page de note) : un trait
                // reste où il a été tracé.
                ? ClipRect(
                    child: CustomPaint(painter: InkPainter(ink: ink, scale: 1)),
                  )
                // Trop grande pour la carte (un verso écrit dans les notes,
                // une ancienne carte) : réduite pour être vue en entier.
                : _fitted(ink),
          ),
        ),
      ],
    );
  }

  /// L'écriture [ink] réduite pour tenir entière dans la zone.
  static Widget _fitted(InkDrawing ink) {
    final b = ink.bounds;
    if (b == null) return const SizedBox.shrink();
    return FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: b.right - b.left,
        height: b.bottom - b.top,
        child: CustomPaint(
          painter: InkPainter(ink: ink.translate(-b.left, -b.top), scale: 1),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final item = card.item;
    final style = theme.textTheme.bodyMedium!.copyWith(height: 1.25);
    // Volontairement léger (pas de Material ni d'ombre portée) : des
    // centaines de cartes peuvent être construites à la fois.
    final box = GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cardColor(card, scheme),
          borderRadius: BorderRadius.circular(12),
          border: emphasized
              ? Border.all(color: scheme.primary, width: 3)
              : card.item.isModel
              // Une carte modèle : bord double épaisseur.
              ? Border.all(color: card.color, width: 2.5)
              : Border.all(color: card.color.withValues(alpha: 0.6)),
          boxShadow: lifted
              ? const [BoxShadow(blurRadius: 16, color: Color(0x40000000))]
              : null,
        ),
        child: Padding(
          padding: latex && card.ink != null
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(8, 8, 10, 6),
          child: latex && card.ink != null
              ? _inked(card.ink!, theme, style)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ItemGlyph(
                      family: item.kind.family,
                      stage: GrowthStage.of(item.scheduling),
                      size: 28,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topLeft,
                                maxHeight: double.infinity,
                                child: latex
                                    ? MathText(item.title, style: style)
                                    : Text(
                                        item.title.replaceAll(r'$', ''),
                                        style: style,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                              ),
                            ),
                          ),
                          Text(
                            item.typeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
    if (!card.isReference) return box;
    // Référence (tableau de leçon) : un repère dans le coin.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: box),
        Positioned(
          right: -6,
          top: -6,
          child: IgnorePointer(
            child: Container(
              key: const ValueKey('reference marker'),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.link, size: 14, color: scheme.onPrimary),
            ),
          ),
        ),
      ],
    );
  }
}

/// Cartes vues de loin : de simples blocs colorés, en un seul dessin.
class _BlocksPainter extends CustomPainter {
  _BlocksPainter(this.cards, this.scheme);

  final List<SceneCard> cards;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    for (final c in cards) {
      final shape = RRect.fromRectAndRadius(c.rect, const Radius.circular(12));
      canvas.drawRRect(shape, fill..color = cardColor(c, scheme));
      canvas.drawRRect(shape, edge..color = c.color.withValues(alpha: 0.6));
    }
  }

  @override
  bool shouldRepaint(_BlocksPainter old) =>
      old.cards != cards || old.scheme != scheme;
}

Rect _local(BoardRect r, Offset origin) =>
    Rect.fromLTWH(r.x - origin.dx, r.y - origin.dy, r.width, r.height);

/// Écriture libre du tableau (traits visibles), traits pris au lasso mis
/// en évidence.
class _StrokesPainter extends CustomPainter {
  _StrokesPainter(
    this.strokes,
    this.origin,
    this.selected,
    this.accent, {
    this.tolerance = 0,
    this.level = 0,
  });

  /// Simplification (unités du tableau), selon le palier de zoom [level].
  final double tolerance;
  final int level;

  final List<BoardStroke> strokes;
  final Offset origin;
  final Set<String> selected;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (strokes.isEmpty) return;
    canvas.save();
    canvas.translate(-origin.dx, -origin.dy);
    final halo = Paint()
      ..color = accent.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final s in strokes) {
      if (!selected.contains(s.id) || s.stroke.points.length < 2) continue;
      final a = s.absolute;
      final path = Path()..moveTo(a.points.first.x, a.points.first.y);
      for (final p in a.points.skip(1)) {
        path.lineTo(p.x, p.y);
      }
      canvas.drawPath(path, halo..strokeWidth = a.width * 4 + 8);
    }
    final key = tolerance <= 0 ? -1000 : level;
    for (final s in strokes) {
      final cache = _pictures[s] ??= {};
      canvas.drawPicture(cache[key] ??= _record(s, tolerance));
    }
    canvas.restore();
  }

  /// Dessin de chaque trait, enregistré une fois par palier de
  /// simplification (coordonnées du tableau).
  static final _pictures = Expando<Map<int, ui.Picture>>('traits du tableau');

  static ui.Picture _record(BoardStroke s, double tolerance) {
    final recorder = ui.PictureRecorder();
    InkPainter(
      ink: InkDrawing([simplifyStroke(s.absolute, tolerance)]),
      scale: 1,
    ).paint(Canvas(recorder), Size.zero);
    return recorder.endRecording();
  }

  @override
  bool shouldRepaint(_StrokesPainter old) =>
      old.strokes.length != strokes.length ||
      !_sameIds(old.strokes, strokes) ||
      old.origin != origin ||
      old.selected != selected ||
      old.accent != accent ||
      old.tolerance != tolerance;

  static bool _sameIds(List<BoardStroke> a, List<BoardStroke> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }
}

/// Trait en cours et lasso, redessinés à chaque point sans reconstruire.
class _LiveInkPainter extends CustomPainter {
  _LiveInkPainter(this.stroke, this.lasso, this.origin, this.accent)
    : super(repaint: Listenable.merge([?stroke, ?lasso]));

  final ValueListenable<InkStroke?>? stroke;
  final ValueListenable<List<InkVertex>>? lasso;
  final Offset origin;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(-origin.dx, -origin.dy);
    final live = stroke?.value;
    if (live != null) {
      InkPainter(
        ink: InkDrawing.empty,
        scale: 1,
        current: live,
      ).paint(canvas, size);
    }
    final points = lasso?.value ?? const [];
    if (points.length > 1) {
      final path = Path()..moveTo(points.first.x, points.first.y);
      for (final p in points.skip(1)) {
        path.lineTo(p.x, p.y);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = accent.withValues(alpha: 0.08));
      canvas.drawPath(
        path,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LiveInkPainter old) =>
      old.stroke != stroke || old.lasso != lasso || old.origin != origin;
}

/// Poignée de liaison : un petit disque au bord d'une carte, d'où l'on tire
/// un lien vers une autre carte.
class CanvasConnector extends StatelessWidget {
  const CanvasConnector({
    super.key,
    required this.size,
    required this.color,
    required this.onDown,
  });

  final double size;
  final Color color;
  final ValueChanged<PointerDownEvent> onDown;

  static Key keyOf(String itemId) => BoardCanvas.connectorKey(itemId);

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.precise,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: onDown,
      child: Center(
        child: Container(
          width: size * 0.45,
          height: size * 0.45,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: color, width: size * 0.08),
          ),
          child: Icon(Icons.arrow_forward, size: size * 0.3, color: color),
        ),
      ),
    ),
  );
}

/// Style d'une flèche selon son type : trait plein (prérequis), tirets
/// (« cas de »), pointillés fins (« voir aussi »).
({double width, List<double>? dashes, bool head}) arrowStyle(
  ItemLinkType type,
) => switch (type) {
  ItemLinkType.prerequisite => (width: 2.5, dashes: null, head: true),
  ItemLinkType.caseOf => (width: 2.5, dashes: [12, 7], head: true),
  ItemLinkType.seeAlso => (width: 1.5, dashes: [3, 5], head: false),
};

/// Flèches des liens, touchables : seul un toucher près d'une flèche est
/// pris (le reste passe aux régions dessous).
class _ArrowLayer extends LeafRenderObjectWidget {
  const _ArrowLayer({
    required this.arrows,
    required this.selected,
    required this.highlighted,
    required this.scale,
    required this.onTap,
    required this.color,
    required this.selectedColor,
    this.titleBands = const [],
  });

  /// Zones où un toucher ne sélectionne pas de flèche.
  final List<Rect> titleBands;
  final Color color;
  final Color selectedColor;
  final List<BoardArrow> arrows;
  final ItemLink? selected;
  final Set<String>? highlighted;
  final double scale;
  final ValueChanged<ItemLink>? onTap;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderArrows(this);

  @override
  void updateRenderObject(BuildContext context, _RenderArrows render) =>
      render.widget = this;
}

class _RenderArrows extends RenderBox {
  _RenderArrows(this._widget);

  _ArrowLayer _widget;
  set widget(_ArrowLayer value) {
    _widget = value;
    _grid = null;
    markNeedsPaint();
  }

  /// Grille des flèches par case de [_cell] unités : un toucher (ou un
  /// survol de souris) ne teste que les flèches de sa case.
  Map<(int, int), List<BoardArrow>>? _grid;
  static const _cell = 256.0;

  Map<(int, int), List<BoardArrow>> get _cells {
    final cached = _grid;
    if (cached != null) return cached;
    final reach = 14 / _widget.scale;
    final grid = <(int, int), List<BoardArrow>>{};
    for (final a in _widget.arrows) {
      final b = a.bounds.inflate(reach);
      for (var x = (b.x / _cell).floor(); x <= (b.right / _cell).floor(); x++) {
        for (
          var y = (b.y / _cell).floor();
          y <= (b.bottom / _cell).floor();
          y++
        ) {
          (grid[(x, y)] ??= []).add(a);
        }
      }
    }
    return _grid = grid;
  }

  final _tap = TapGestureRecognizer();
  BoardArrow? _down;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  /// Flèche à moins de 14 px (à l'écran) de [p].
  BoardArrow? _arrowAt(Offset p) {
    final at = BoardPoint(p.dx, p.dy);
    final reach = 14 / _widget.scale;
    BoardArrow? best;
    var bestDistance = reach;
    final near =
        _cells[((p.dx / _cell).floor(), (p.dy / _cell).floor())] ?? const [];
    for (final a in near) {
      if (!a.bounds.inflate(reach).containsPoint(at)) continue;
      final d = a.distanceTo(at);
      if (d <= bestDistance) {
        best = a;
        bestDistance = d;
      }
    }
    return best;
  }

  @override
  bool hitTestSelf(Offset position) =>
      _widget.onTap != null &&
      !_widget.titleBands.any((band) => band.contains(position)) &&
      _arrowAt(position) != null;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) {
      _down = _arrowAt(event.localPosition);
      _tap
        ..onTap = () {
          final arrow = _down;
          if (arrow != null) _widget.onTap?.call(arrow.link);
        }
        ..addPointer(event);
    }
  }

  @override
  void detach() {
    _tap.dispose();
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    for (final a in _widget.arrows) {
      final style = arrowStyle(a.link.type);
      final isSelected = _widget.selected == a.link;
      final lit = _widget.highlighted;
      final dim =
          lit != null &&
          !(lit.contains(a.link.fromId) && lit.contains(a.link.toId));
      final color = (isSelected ? _widget.selectedColor : _widget.color)
          .withValues(alpha: dim ? 0.15 : 0.85);
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = style.width * (isSelected ? 2 : 1)
        ..strokeCap = StrokeCap.round;
      final path = Path()
        ..moveTo(a.start.x, a.start.y)
        ..quadraticBezierTo(a.control.x, a.control.y, a.end.x, a.end.y);
      final dashes = style.dashes;
      if (dashes == null) {
        canvas.drawPath(path, paint);
      } else {
        for (final metric in path.computeMetrics()) {
          var d = 0.0;
          var on = true;
          var k = 0;
          while (d < metric.length) {
            final len = dashes[k % dashes.length];
            if (on) canvas.drawPath(metric.extractPath(d, d + len), paint);
            d += len;
            on = !on;
            k++;
          }
        }
      }
      if (style.head) {
        final dir = a.endDirection;
        const size = 14.0;
        final back = Offset(a.end.x - dir.dx * size, a.end.y - dir.dy * size);
        final normal = Offset(-dir.dy * size * 0.5, dir.dx * size * 0.5);
        final head = Path()
          ..moveTo(a.end.x, a.end.y)
          ..lineTo(back.dx + normal.dx, back.dy + normal.dy)
          ..lineTo(back.dx - normal.dx, back.dy - normal.dy)
          ..close();
        canvas.drawPath(head, Paint()..color = color);
      }
    }
    canvas.restore();
  }
}

/// Lien en cours de tracé : de la carte source au doigt.
class _LinkDraftPainter extends CustomPainter {
  _LinkDraftPainter(this.draft, this.cards, this.accent)
    : super(repaint: draft);

  final ValueListenable<({String fromId, Offset to})?> draft;
  final Map<String, BoardRect> cards;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final d = draft.value;
    final from = d == null ? null : cards[d.fromId];
    if (d == null || from == null) return;
    final start = Offset(from.x + from.width / 2, from.y + from.height / 2);
    canvas.drawLine(
      start,
      d.to,
      Paint()
        ..color = accent
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(d.to, 8, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_LinkDraftPainter old) =>
      old.draft != draft || old.cards != cards || old.accent != accent;
}

/// Flèches regroupées de loin : une par paire de régions et par type,
/// épaissie selon le nombre de liens, avec ce nombre au milieu.
class _AggregatedPainter extends CustomPainter {
  _AggregatedPainter(this.arrows, this.scale, this.color, this.background);

  final List<AggregatedArrow> arrows;
  final double scale;
  final Color color;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    for (final g in arrows) {
      final a = g.arrow;
      final style = arrowStyle(g.type);
      // Épaisseur à l'écran : de 3 à 10 px selon le nombre.
      final px = (3 + 2 * math.log(g.count) / math.ln2).clamp(3.0, 10.0);
      final paint = Paint()
        ..color = color.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = px / scale;
      final path = Path()
        ..moveTo(a.start.x, a.start.y)
        ..quadraticBezierTo(a.control.x, a.control.y, a.end.x, a.end.y);
      if (style.dashes == null) {
        canvas.drawPath(path, paint);
      } else {
        final dash = style.dashes!.map((d) => d * 2 / scale).toList();
        for (final metric in path.computeMetrics()) {
          var d = 0.0;
          var k = 0;
          while (d < metric.length) {
            final len = dash[k % dash.length];
            if (k.isEven) {
              canvas.drawPath(metric.extractPath(d, d + len), paint);
            }
            d += len;
            k++;
          }
        }
      }
      if (style.head) {
        final dir = a.endDirection;
        final size = (px * 3) / scale;
        final back = Offset(a.end.x - dir.dx * size, a.end.y - dir.dy * size);
        final normal = Offset(-dir.dy * size * 0.5, dir.dx * size * 0.5);
        canvas.drawPath(
          Path()
            ..moveTo(a.end.x, a.end.y)
            ..lineTo(back.dx + normal.dx, back.dy + normal.dy)
            ..lineTo(back.dx - normal.dx, back.dy - normal.dy)
            ..close(),
          Paint()..color = color.withValues(alpha: 0.7),
        );
      }
      // Le nombre de liens, à taille constante à l'écran.
      final mid = a.pointAt(0.5);
      final text = TextPainter(
        text: TextSpan(
          text: '${g.count}',
          style: TextStyle(
            fontSize: 13 / scale,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pad = 4 / scale;
      final box = Rect.fromCenter(
        center: Offset(mid.x, mid.y),
        width: text.width + 2 * pad,
        height: text.height + pad,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, Radius.circular(box.height / 2)),
        Paint()..color = background.withValues(alpha: 0.9),
      );
      text.paint(canvas, box.topLeft + Offset(pad, pad / 2));
    }
  }

  @override
  bool shouldRepaint(_AggregatedPainter old) =>
      old.arrows.length != arrows.length ||
      old.scale != scale ||
      old.color != color ||
      !_same(old.arrows, arrows);

  static bool _same(List<AggregatedArrow> a, List<AggregatedArrow> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].count != b[i].count ||
          a[i].fromRegion != b[i].fromRegion ||
          a[i].toRegion != b[i].toRegion ||
          a[i].type != b[i].type) {
        return false;
      }
    }
    return true;
  }
}

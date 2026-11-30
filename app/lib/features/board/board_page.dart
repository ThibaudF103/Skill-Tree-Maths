import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

import '../../app/app_scope.dart';
import '../../ui/dialogs.dart';
import '../../ui/graph_viewer.dart';
import '../documents/pickers.dart';
import '../items/item_detail_page.dart';
import '../items/written_item_dialog.dart';
import '../notes/ink_tools.dart';
import '../trees/trees_page.dart';
import 'board_canvas.dart';
import 'board_focus.dart';
import 'board_minimap.dart';
import 'lesson_actions.dart';

/// Vue « Tableau » : toute la hiérarchie sur une toile infinie, les nœuds en
/// régions imbriquées et les connaissances en cartes (voir docs/TABLEAU.md).
///
/// En mode « Édition », un doigt sur une carte la déplace (vers une autre
/// région : elle change de nœud ; hors de toute région : « Non classées »),
/// sur un bandeau de titre déplace la région avec son contenu, sur une
/// poignée la redimensionne ; ailleurs il déplace la vue, et deux doigts
/// zooment toujours.
///
/// À l'ouverture puis à chaque changement des nœuds ou connaissances, ce
/// qui n'est pas encore placé l'est automatiquement, et enregistré.
class BoardPage extends StatefulWidget {
  const BoardPage({super.key});

  /// Zoom permis.
  static const minScale = 0.02;

  /// Au plus l'échelle de la page de note : l'écriture a la même taille
  /// qu'en prise de notes.
  static const maxScale = InkDrawing.maxScale;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

/// Outil du mode édition.
enum BoardTool {
  /// Déplacer et redimensionner cartes et régions.
  move,

  /// Écrire au stylet (ou à la souris) sur le tableau, avec les outils et
  /// la palette des notes ([InkPalette] : stylo, surligneur, gomme, lasso,
  /// couleurs, épaisseurs, annuler / rétablir) ; le bout gomme du stylet
  /// efface.
  write,
}

class _BoardPageState extends State<BoardPage>
    with SingleTickerProviderStateMixin {
  // --- Plan réduit, recherche ---------------------------------------------

  /// Plan réduit affiché (en haut à gauche, sous la barre des liens).
  var _minimap = true;

  /// Animation de la vue vers un résultat de recherche.
  late final _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  )..addListener(_onMoveTick);
  Matrix4Tween? _moveTween;

  /// Résultat mis en évidence un instant (carte ou région).
  String? _flashItem;
  String? _flashRegion;
  Timer? _flashTimer;

  final _controller = TransformationController();
  StreamSubscription<BoardSnapshot>? _sub;
  List<KnowledgeNode>? _nodes;
  List<KnowledgeItem>? _items;

  /// Génération du dernier instantané (voir `VergerStore.watchBoard`).
  var _generation = 0;

  /// Un instantané est arrivé pendant une sauvegarde automatique : à
  /// remettre en page ensuite.
  var _rebuildAfterSave = false;
  BoardScene? _scene;
  Size _viewport = Size.zero;
  var _saving = false;

  /// Vue retenue, lue au démarrage ; appliquée (ou tout cadré) une fois.
  ({double scale, double dx, double dy})? _savedView;
  var _savedViewLoaded = false;
  var _viewApplied = false;

  /// Vrai pendant un changement de vue par programme (pas à retenir).
  var _programmatic = false;
  Timer? _saveView;

  /// Mode édition (désactivé par défaut : lire et se déplacer sans risque).
  var _editing = false;
  _EditGesture? _gesture;
  BoardDrag? _drag;

  /// Doigts (ou pointeurs) posés sur le tableau.
  final _pointers = <int>{};

  /// Doigts posés (une paume compte comme un doigt).
  final _touches = <int>{};

  /// Stylets et souris posés : tant qu'il y en a un, les doigts (la paume
  /// posée) sont ignorés.
  final _pens = <int>{};

  static bool _isTouch(PointerEvent e) => e.kind == PointerDeviceKind.touch;
  final _canvasKey = GlobalKey();

  /// Une modification est en cours d'enregistrement : pas de nouveau geste
  /// (il partirait d'un instantané périmé), l'aperçu reste affiché.
  var _committing = false;

  /// Génération qu'un instantané doit atteindre pour refléter la
  /// modification enregistrée ; d'ici là, l'aperçu reste affiché et aucun
  /// nouveau geste ne commence.
  int? _awaitingGeneration;

  /// Un glissé vient d'avoir lieu : le toucher qui le termine n'ouvre rien.
  var _suppressTap = false;

  // --- Écriture sur le tableau ---------------------------------------------

  var _tool = BoardTool.move;
  StreamSubscription<List<BoardStroke>>? _strokesSub;
  StreamSubscription<List<Note>>? _notesSub;
  List<BoardStroke> _strokes = const [];

  /// Partie écrite à la main de chaque connaissance qui en a une.
  Map<String, InkDrawing> _writtenInk = const {};

  /// Trait ou lasso en cours (au stylet ou à la souris).
  _InkGesture? _ink;
  final _liveStroke = ValueNotifier<InkStroke?>(null);
  final _lasso = ValueNotifier<List<InkVertex>>(const []);

  /// Traits pris au lasso.
  Set<String> _selected = const {};

  /// Traits gommés, cachés en attendant leur retrait de la base.
  final _erased = <String>{};

  /// Outils d'écriture : les mêmes que dans une note.
  final _tools = InkTools();

  /// Annuler / rétablir l'écriture du tableau affiché (traits, gomme,
  /// écriture sur une carte), comme dans une note.
  final _inkUndo = <_InkStep>[];
  final _inkRedo = <_InkStep>[];

  /// Une annulation ou un rétablissement en cours d'enregistrement.
  var _inkBusy = false;

  /// Gestes d'écriture terminés en cours d'enregistrement.
  var _inkSaving = 0;

  bool get _writing => _editing && _tool == BoardTool.write;

  // --- Tableaux de leçon --------------------------------------------------------

  StreamSubscription<List<Lesson>>? _lessonsSub;
  List<Lesson> _lessons = const [];

  /// Tableau de leçon affiché ; `null` : le tableau principal.
  String? _lessonId;
  StreamSubscription<List<LessonRef>>? _refsSub;
  List<LessonRef> _refs = const [];

  /// Cartes choisies sur le tableau principal (appui long), à ajouter à
  /// une leçon.
  Set<String> _picked = const {};

  /// Référence choisie sur un tableau de leçon (appui long).
  String? _refSelected;

  /// Un déplacement de référence vient d'être enregistré : l'aperçu reste
  /// jusqu'à la relecture des références.
  var _awaitingRefs = false;

  /// Tout cadrer au prochain affichage (changement de tableau).
  var _fitNext = false;

  Lesson? get _lesson => _lessons.where((l) => l.id == _lessonId).firstOrNull;

  // --- Liens et modèles ------------------------------------------------------

  StreamSubscription<List<ItemLink>>? _linksSub;
  List<ItemLink> _links = const [];

  /// Types de liens montrés (barre en haut à gauche).
  var _visibleTypes = {...ItemLinkType.values};

  /// Carte modèle sélectionnée : ses cas sont mis en évidence et listés.
  String? _model;

  /// Flèche sélectionnée (supprimable).
  ItemLink? _selectedLink;

  /// Lien en cours de tracé depuis la poignée d'une carte.
  _LinkGesture? _linking;
  final _linkDraft = ValueNotifier<({String fromId, Offset to})?>(null);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sub != null) return;
    final store = AppScope.of(context).store;
    // Nœuds et connaissances lus ensemble : la mise en page part toujours
    // d'un état cohérent (jamais des régions placées sans leurs cartes, ou
    // l'inverse, entre deux émissions).
    _sub = store.watchBoard().listen((board) {
      _nodes = board.nodes;
      _items = board.items;
      _generation = board.generation;
      _rebuild();
    });
    _watchStrokes();
    _lessonsSub = store.watchLessons().listen((lessons) {
      if (!mounted) return;
      setState(() => _lessons = lessons);
      // Leçon supprimée : retour au tableau principal.
      if (_lessonId != null && !lessons.any((l) => l.id == _lessonId)) {
        _switchBoard(null);
      }
    });
    _linksSub = store.watchLinks().listen((links) {
      if (!mounted) return;
      setState(() {
        _links = links;
        if (_selectedLink != null && !links.contains(_selectedLink)) {
          _selectedLink = null;
        }
      });
    });
    _notesSub = store.watchNotes().listen((notes) {
      // La partie écrite : la plus ancienne note-verso avec de l'écriture.
      final ink = <String, InkDrawing>{};
      final sorted = [...notes]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      for (final n in sorted) {
        final drawing = n.ink;
        if (n.itemId == null || n.isReviewAttempt) continue;
        if (drawing == null || drawing.isEmpty) continue;
        ink.putIfAbsent(n.itemId!, () => drawing);
      }
      _writtenInk = ink;
      _rebuild();
    });
    boardFocus.addListener(_focusRequested);
    store.boardViewport().then((view) {
      if (!mounted) return;
      _savedView = view;
      _savedViewLoaded = true;
      _applyInitialView();
    });
    _controller.addListener(_onTransform);
  }

  /// Écriture du tableau affiché (principal ou leçon).
  void _watchStrokes() {
    _strokesSub?.cancel();
    _strokes = const [];
    _strokesSub = AppScope.of(context).store
        .watchBoardStrokes(lessonId: _lessonId)
        .listen((strokes) {
          final ids = {for (final s in strokes) s.id};
          _strokes = strokes;
          _erased.retainAll(ids);
          final pending = _pendingLive;
          if (pending != null && ids.contains(pending.id)) {
            _pendingLive = null;
            _clearLive(pending.live);
          }
          _selected = _selected.intersection(ids);
          _rebuild();
        });
  }

  /// Passe au tableau principal ([lessonId] `null`) ou à celui d'une leçon.
  void _switchBoard(String? lessonId) {
    if (!mounted) return;
    _cancelGesture();
    _cancelInk();
    _cancelLink();
    _refsSub?.cancel();
    _refsSub = null;
    setState(() {
      _lessonId = lessonId;
      _refs = const [];
      _picked = const {};
      _refSelected = null;
      _selected = const {};
      _model = null;
      _selectedLink = null;
      _fitNext = true;
      // Annuler ne vaut que pour le tableau affiché.
      _inkUndo.clear();
      _inkRedo.clear();
    });
    if (lessonId != null) {
      _refsSub = AppScope.of(context).store.watchLessonRefs(lessonId).listen((
        refs,
      ) {
        _refs = refs;
        if (_refSelected != null &&
            !refs.any((r) => r.itemId == _refSelected)) {
          _refSelected = null;
        }
        if (_awaitingRefs) {
          _awaitingRefs = false;
          _drag = null;
        }
        _rebuild();
      });
    }
    _watchStrokes();
    _rebuild();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _lessonsSub?.cancel();
    _refsSub?.cancel();
    _strokesSub?.cancel();
    _notesSub?.cancel();
    _linksSub?.cancel();
    _linkDraft.dispose();
    _move.dispose();
    _flashTimer?.cancel();
    boardFocus.removeListener(_focusRequested);
    _liveStroke.dispose();
    _lasso.dispose();
    _tools.dispose();
    _saveView?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Recalcule la mise en page ; enregistre ce qui vient d'être placé.
  void _rebuild() {
    final nodes = _nodes, items = _items;
    if (nodes == null || items == null || !mounted) return;
    final scope = AppScope.of(context);
    final layout = layoutBoard(nodes, items);
    final now = DateTime.now();
    double mastery(KnowledgeItem item) => item.scheduling.isNew
        ? 0
        : scope.mastery.of(
            item.scheduling,
            scope.scheduler.retrievability(item.scheduling, now),
          );
    // Tableau de leçon : seulement des références, à leurs positions
    // propres ; la mise en page du tableau principal continue d'être
    // enregistrée.
    final lessonId = _lessonId;
    final byId = {for (final i in items) i.id: i};
    final scene = lessonId == null
        ? BoardScene.build(
            nodes: nodes,
            items: items,
            layout: layout,
            mastery: mastery,
            writtenInk: _writtenInk,
            strokes: _strokes,
          )
        : BoardScene.build(
            nodes: nodes,
            items: [for (final r in _refs) ?byId[r.itemId]],
            layout: BoardLayout(
              regions: const {},
              cards: {for (final r in _refs) r.itemId: r.position},
              changedRegions: const {},
              changedCards: const {},
            ),
            mastery: mastery,
            writtenInk: _writtenInk,
            strokes: _strokes,
            references: true,
          );
    final previous = _scene;
    setState(() {
      _scene = scene;
      // L'aperçu disparaît quand l'instantané reflète la modification
      // (pas avant : il ramènerait l'élément à son ancienne place).
      final awaited = _awaitingGeneration;
      if (awaited != null && _generation >= awaited) {
        _awaitingGeneration = null;
        _drag = null;
      }
    });
    // Le repère du dessin a bougé (contenu étendu vers le haut ou la
    // gauche) : la vue suit, rien ne saute à l'écran.
    if (previous != null && previous.origin != scene.origin) {
      final shift = previous.origin - scene.origin;
      final m = _controller.value;
      final scale = m.getMaxScaleOnAxis();
      final t = m.getTranslation();
      _setView(
        m.clone()..setTranslationRaw(
          t.x - shift.dx * scale,
          t.y - shift.dy * scale,
          t.z,
        ),
      );
    }
    _applyInitialView();
    _focusRequested();
    if (_fitNext && !_viewport.isEmpty) {
      _fitNext = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fit();
      });
    }
    if (layout.hasChanges) {
      if (_saving) {
        _rebuildAfterSave = true;
      } else {
        _persist(layout, _generation);
      }
    }
  }

  /// Enregistre la géométrie calculée ; la base renvoie alors les nœuds et
  /// connaissances placés (et ce qui serait arrivé entre-temps). Calculée
  /// sur l'instantané de [generation] : si un geste est passé depuis, rien
  /// n'est écrit (le geste n'est jamais écrasé).
  Future<void> _persist(BoardLayout layout, int generation) async {
    _saving = true;
    try {
      await AppScope.of(context).store.saveBoardGeometry(
        regions: {
          for (final id in layout.changedRegions) id: layout.regions[id]!,
        },
        cards: {for (final id in layout.changedCards) id: layout.cards[id]!},
        ifGeneration: generation,
      );
    } finally {
      _saving = false;
    }
    if (_rebuildAfterSave && mounted) {
      _rebuildAfterSave = false;
      _rebuild();
    }
  }

  void _setView(Matrix4 matrix) {
    _programmatic = true;
    _controller.value = matrix;
    _programmatic = false;
  }

  /// Première vue : celle retenue, sinon tout le tableau.
  void _applyInitialView() {
    final scene = _scene;
    if (_viewApplied ||
        !_savedViewLoaded ||
        scene == null ||
        _viewport.isEmpty) {
      return;
    }
    _viewApplied = true;
    final saved = _savedView;
    if (saved == null) {
      _fit();
      return;
    }
    // Retenue dans le repère du tableau : écran = tableau × zoom + décalage ;
    // le zoom reste dans les bornes du tableau (elles ont pu changer).
    final scale = saved.scale.clamp(BoardPage.minScale, BoardPage.maxScale);
    _setView(
      Matrix4.identity()
        ..translateByDouble(
          saved.dx + scene.origin.dx * scale,
          saved.dy + scene.origin.dy * scale,
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1),
    );
  }

  /// Cadre tout le tableau (« Recentrer »).
  void _fit() {
    final scene = _scene;
    if (scene == null || _viewport.isEmpty) return;
    final content = scene.contentRect;
    if (content.isEmpty) {
      _setView(Matrix4.identity());
      return;
    }
    const inset = 24.0;
    final scale = math
        .min(
          (_viewport.width - 2 * inset) / content.width,
          (_viewport.height - 2 * inset) / content.height,
        )
        .clamp(BoardPage.minScale, 1.0);
    final dx = (_viewport.width - content.width * scale) / 2;
    final dy = (_viewport.height - content.height * scale) / 2;
    _setView(
      Matrix4.identity()
        ..translateByDouble(
          dx - content.left * scale,
          dy - content.top * scale,
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1),
    );
  }

  /// Vue changée par l'utilisateur : retenue après un court délai.
  void _onTransform() {
    if (_programmatic) return;
    _scheduleSaveView();
  }

  /// Retient la vue après un court délai (déplacement par l'utilisateur, ou
  /// saut voulu : plan réduit, recherche).
  void _scheduleSaveView() {
    _saveView?.cancel();
    _saveView = Timer(const Duration(milliseconds: 800), () {
      final scene = _scene;
      if (scene == null || !mounted) return;
      final m = _controller.value;
      final scale = m.getMaxScaleOnAxis();
      final t = m.getTranslation();
      AppScope.of(context).store.setBoardViewport((
        scale: scale,
        dx: t.x - scene.origin.dx * scale,
        dy: t.y - scene.origin.dy * scale,
      ));
    });
  }

  // --- Édition -------------------------------------------------------------

  void _setEditing(bool editing) {
    _cancelGesture();
    _cancelInk();
    setState(() {
      _editing = editing;
      _selected = const {};
    });
  }

  void _setTool(BoardTool tool) {
    _cancelInk();
    setState(() {
      _tool = tool;
      _selected = const {};
    });
  }

  // --- Liens -------------------------------------------------------------------

  /// Le modèle sélectionné et ses cas.
  Set<String>? get _highlighted {
    final model = _model;
    if (model == null) return null;
    return {
      model,
      for (final l in _links)
        if (l.type == ItemLinkType.caseOf && l.toId == model) l.fromId,
    };
  }

  static String linkLabel(ItemLinkType type) => switch (type) {
    ItemLinkType.prerequisite => 'Prérequis',
    ItemLinkType.caseOf => 'Cas de',
    ItemLinkType.seeAlso => 'Voir aussi',
  };

  /// Montrer ou cacher chaque type de flèche.
  Widget _linkTypeBar() => Material(
    elevation: 2,
    borderRadius: BorderRadius.circular(20),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Wrap(
        spacing: 4,
        children: [
          for (final type in ItemLinkType.values)
            FilterChip(
              label: Text(linkLabel(type)),
              avatar: CustomPaint(
                size: const Size(22, 12),
                painter: _LegendPainter(type),
              ),
              showCheckmark: false,
              selected: _visibleTypes.contains(type),
              onSelected: (on) => setState(() {
                _visibleTypes = on
                    ? {..._visibleTypes, type}
                    : (_visibleTypes.toSet()..remove(type));
                if (!on && _selectedLink?.type == type) _selectedLink = null;
              }),
            ),
        ],
      ),
    ),
  );

  /// Panneau du modèle sélectionné : ses cas, groupés par région ; un
  /// toucher centre le tableau sur la carte.
  Widget _modelPanel(BoardScene scene) {
    final model = _model!;
    final byId = {for (final i in _items ?? const <KnowledgeItem>[]) i.id: i};
    final nodeTitle = {
      for (final n in _nodes ?? const <KnowledgeNode>[]) n.id: n.title,
    };
    final cases = [
      for (final l in _links)
        if (l.type == ItemLinkType.caseOf && l.toId == model) ?byId[l.fromId],
    ];
    final groups = <String, List<KnowledgeItem>>{};
    for (final c in cases) {
      (groups[c.nodeId] ??= []).add(c);
    }
    final theme = Theme.of(context);
    final title = byId[model]?.title ?? '';
    return Positioned(
      right: 16,
      top: 120,
      bottom: 96,
      width: 320,
      child: SafeArea(
        child: Card(
          key: const ValueKey('model panel'),
          elevation: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                title: Text('Modèle : $title'),
                subtitle: Text(
                  cases.isEmpty
                      ? 'Aucun cas relié'
                      : '${cases.length} cas sur le tableau',
                ),
                trailing: IconButton(
                  tooltip: 'Fermer',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _model = null),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: OutlinedButton.icon(
                  onPressed: () {
                    setState(() => _model = null);
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ItemDetailPage(itemId: model),
                      ),
                    );
                  },
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Ouvrir la fiche'),
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView(
                  children: [
                    for (final MapEntry(key: node, value: items)
                        in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          nodeTitle[node] ?? '',
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      for (final c in items)
                        ListTile(
                          dense: true,
                          title: Text(c.title),
                          onTap: () => _centerOn(c.id),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Flèche sélectionnée : ses deux bouts, « Supprimer ».
  Widget _linkBar(ItemLink link) {
    final byId = {for (final i in _items ?? const <KnowledgeItem>[]) i.id: i};
    final from = byId[link.fromId]?.title ?? '?';
    final to = byId[link.toId]?.title ?? '?';
    final verb = switch (link.type) {
      ItemLinkType.prerequisite => 's\'appuie sur',
      ItemLinkType.caseOf => 'est un cas de',
      ItemLinkType.seeAlso => 'voir aussi',
    };
    // Au-dessus du bouton « Recentrer ».
    return Positioned(
      left: 0,
      right: 0,
      bottom: 88,
      child: SafeArea(
        child: Center(
          child: Material(
            key: const ValueKey('link bar'),
            elevation: 4,
            borderRadius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text('« $from » $verb « $to »')),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => _deleteLink(link),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Supprimer'),
                  ),
                  IconButton(
                    tooltip: 'Désélectionner',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _selectedLink = null),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _deleteLink(ItemLink link) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _selectedLink = null);
    final deletion = await store.removeLink(link);
    showActionSnackBar(
      messenger,
      content: const Text('Lien supprimé'),
      label: 'Annuler',
      onPressed: () =>
          _undo(store, messenger, () => store.undoDeletion(deletion)),
    );
  }

  /// Appui sur la poignée de liaison d'une carte : le glissé trace un lien.
  void _onConnectorDown(PointerDownEvent event, String itemId) {
    if (!_editing || _linking != null || _gesture != null) return;
    if (_isTouch(event)
        ? _touches.isNotEmpty || _pens.isNotEmpty
        : _pens.isNotEmpty) {
      return;
    }
    setState(() {
      _linking = _LinkGesture(
        pointer: event.pointer,
        fromId: itemId,
        matrix: _controller.value.clone(),
      );
    });
  }

  void _moveLink(PointerMoveEvent event) {
    final g = _linking!;
    if (_controller.value != g.matrix) _setView(g.matrix.clone());
    final at = _boardPoint(event.position);
    final scene = _scene;
    if (at == null || scene == null) return;
    _suppressTap = true;
    _linkDraft.value = (
      fromId: g.fromId,
      to: Offset(at.x - scene.origin.dx, at.y - scene.origin.dy),
    );
  }

  void _cancelLink() {
    _linkDraft.value = null;
    if (_linking != null) setState(() => _linking = null);
  }

  /// Fin du tracé : sur une autre carte, on choisit le type du lien.
  Future<void> _endLink(PointerUpEvent event) async {
    final g = _linking!;
    final at = _boardPoint(event.position);
    final scene = _scene;
    _cancelLink();
    if (at == null || scene == null) return;
    final local = Offset(at.x - scene.origin.dx, at.y - scene.origin.dy);
    final target = scene.cards
        .where((c) => c.item.id != g.fromId && c.rect.contains(local))
        .firstOrNull;
    final source = scene.cards.where((c) => c.item.id == g.fromId).firstOrNull;
    if (target == null || source == null) return;
    final type = await showDialog<ItemLinkType>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('« ${source.item.title} » → « ${target.item.title} »'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ItemLinkType.prerequisite),
            child: const ListTile(
              leading: Icon(Icons.arrow_right_alt),
              title: Text('Prérequis'),
              subtitle: Text('s\'appuie sur'),
            ),
          ),
          SimpleDialogOption(
            onPressed: target.item.isModel
                ? () => Navigator.pop(context, ItemLinkType.caseOf)
                : null,
            child: ListTile(
              enabled: target.item.isModel,
              leading: const Icon(Icons.hub_outlined),
              title: const Text('Cas de'),
              subtitle: Text(
                target.item.isModel
                    ? 'un cas de ce modèle'
                    : 'la cible n\'est pas une carte modèle',
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ItemLinkType.seeAlso),
            child: const ListTile(
              leading: Icon(Icons.more_horiz),
              title: Text('Voir aussi'),
              subtitle: Text('lien libre'),
            ),
          ),
        ],
      ),
    );
    if (type == null || !mounted) return;
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final link = (fromId: g.fromId, toId: target.item.id, type: type);
    try {
      await store.addLink(link);
      showActionSnackBar(
        messenger,
        content: Text('Lien « ${linkLabel(type)} » ajouté'),
        label: 'Annuler',
        onPressed: () => _undo(store, messenger, () async {
          await store.removeLink(link);
        }),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    }
  }

  // --- Écriture, gomme, lasso ------------------------------------------------

  /// L'outil choisi dans la palette, au stylet ou à la souris (au doigt
  /// si « Écrire au doigt ») ; sinon le doigt déplace la vue (la paume
  /// posée n'écrit pas). Mêmes règles que dans une note.
  void _startInk(PointerDownEvent event) {
    final kind = event.kind;
    final draws =
        inkPointerDraws(kind, fingerDraws: _tools.fingerDraws) &&
        (kind != PointerDeviceKind.mouse ||
            event.buttons == kPrimaryMouseButton);
    // Un seul trait à la fois (un doigt qui écrit, puis le stylet) ; pas
    // de trait pendant une annulation en cours d'enregistrement (il se
    // glisserait dans l'historique au mauvais endroit).
    if (!draws || _committing || _inkBusy || _ink != null) return;
    final at = _boardPoint(event.position);
    if (at == null) return;
    final mode = kind == PointerDeviceKind.invertedStylus
        ? InkMode.eraser
        : _tools.mode;
    final writes = mode == InkMode.pen || mode == InkMode.highlighter;
    // De trop loin, l'écriture n'est pas dessinée : ni gomme ni lasso sur
    // ce qu'on ne voit pas (le stylet déplace alors la vue).
    if (!writes && !BoardLod.inkVisible(BoardLod.stepped(_scale))) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Rapprochez-vous pour effacer ou entourer l\'écriture.',
          ),
        ),
      );
      return;
    }
    // Un trait commencé sur une carte va dans sa partie écrite ; un stylet
    // posé sur une carte ne l'ouvre pas (seul le doigt l'ouvre).
    final scene = _scene;
    final local = scene == null
        ? null
        : Offset(at.x - scene.origin.dx, at.y - scene.origin.dy);
    // Seulement une carte qui montre son écriture telle quelle (de près,
    // à l'échelle 1) : ailleurs, le trait n'atterrirait pas où il a été
    // tracé ; il reste libre.
    final onCard =
        !writes || local == null || BoardDetail.of(_scale) != BoardDetail.near
        ? null
        : scene!.cards
              .where((c) => c.rect.contains(local) && cardInkAtScale(c))
              .lastOrNull;
    _suppressTap = true;
    setState(() {
      _ink = _InkGesture(
        pointer: event.pointer,
        mode: mode,
        matrix: _controller.value.clone(),
        tools: _tools,
        card: onCard,
      );
      if (mode == InkMode.lasso) _selected = const {};
    });
    _addInkPoint(at, event);
  }

  void _moveInk(PointerMoveEvent event) {
    final g = _ink!;
    // La vue reste immobile pendant le trait.
    if (_controller.value != g.matrix) _setView(g.matrix.clone());
    final at = _boardPoint(event.position);
    if (at != null) _addInkPoint(at, event);
  }

  void _addInkPoint(BoardPoint at, PointerEvent event) {
    final g = _ink!;
    final point = (x: at.x, y: at.y, pressure: inkPressure(event));
    switch (g.mode) {
      case InkMode.pen || InkMode.highlighter:
        final last = g.points.lastOrNull;
        if (last != null && inkTooClose(last, point)) return;
        g.points.add(point);
        _liveStroke.value = g.live = g.stroke(List.of(g.points));
      case InkMode.lasso:
        g.points.add(point);
        _lasso.value = [for (final p in g.points) (x: p.x, y: p.y)];
      case InkMode.eraser:
        // Même gomme que dans une note, à l'écran.
        final radius = inkEraserRadius / g.matrix.getMaxScaleOnAxis();
        final from = g.points.lastOrNull ?? point;
        g.points.add(point);
        final hit = <String>{};
        for (final p in inkEraserPath(
          (x: from.x, y: from.y),
          (x: at.x, y: at.y),
          radius,
        )) {
          final here = BoardPoint(p.x, p.y);
          for (final s in _strokes) {
            // D'abord le rectangle englobant (peu coûteux), puis le trait.
            if (!_erased.contains(s.id) &&
                !hit.contains(s.id) &&
                s.bounds.inflate(radius).containsPoint(here) &&
                s.absolute.hits(p.x, p.y, radius)) {
              hit.add(s.id);
            }
          }
        }
        if (hit.isNotEmpty) {
          setState(() {
            _erased.addAll(hit);
            g.erased.addAll(hit);
          });
        }
    }
  }

  Future<void> _endInk() async {
    final g = _ink!;
    setState(() => _ink = null);
    _inkSaving++;
    try {
      await _saveInk(g);
    } finally {
      _inkSaving--;
    }
  }

  /// Enregistre le geste [g] terminé (trait, lasso, gomme).
  Future<void> _saveInk(_InkGesture g) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    switch (g.mode) {
      case InkMode.pen || InkMode.highlighter:
        if (g.points.isEmpty) return;
        final card = g.card;
        if (card != null) {
          await _writeOnCard(card, g);
          return;
        }
        try {
          final saved = await _addLooseStroke(
            store,
            g.stroke(List.unmodifiable(g.points)),
          );
          // Le trait en cours reste affiché jusqu'à ce que l'écriture
          // enregistrée le montre (pas de trou) ; un nouveau trait
          // commencé entre-temps n'est pas effacé.
          if (_strokes.any((s) => s.id == saved.id)) {
            _clearLive(g.live);
          } else {
            _pendingLive = (id: saved.id, live: g.live);
          }
        } catch (e) {
          _clearLive(g.live);
          messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
        }
      case InkMode.lasso:
        final polygon = [for (final p in g.points) (x: p.x, y: p.y)];
        _lasso.value = const [];
        setState(() {
          _selected = {
            for (final s in _strokes)
              if (!_erased.contains(s.id) && s.absolute.inLasso(polygon)) s.id,
          };
        });
      case InkMode.eraser:
        if (g.erased.isEmpty) return;
        await _eraseStrokes(store, g.erased);
    }
  }

  /// Trait libre enregistré sur le tableau affiché ; « Annuler » le retire.
  Future<BoardStroke> _addLooseStroke(
    VergerStore store,
    InkStroke stroke,
  ) async {
    final saved = await store.addBoardStroke(stroke, lessonId: _lessonId);
    Deletion? removed;
    _pushInk(
      _InkStep(
        undo: () async => removed = await store.deleteBoardStrokes([saved.id]),
        redo: () => store.undoDeletion(removed!),
      ),
    );
    return saved;
  }

  /// Retire les traits [ids] (gomme, « Effacer ») ; « Annuler » les remet.
  Future<void> _eraseStrokes(VergerStore store, Set<String> ids) async {
    var deletion = await store.deleteBoardStrokes(ids);
    _pushInk(
      _InkStep(
        undo: () => store.undoDeletion(deletion),
        redo: () async => deletion = await store.deleteBoardStrokes(ids),
      ),
    );
  }

  /// Nouvelle modification de l'écriture : « Rétablir » ne vaut plus.
  void _pushInk(_InkStep step) {
    if (!mounted) return;
    setState(() {
      _inkUndo.add(step);
      _inkRedo.clear();
    });
  }

  /// « Annuler » ([redo] faux) ou « Rétablir » de la palette.
  Future<void> _replayInk({required bool redo}) async {
    final from = redo ? _inkRedo : _inkUndo;
    final to = redo ? _inkUndo : _inkRedo;
    // Rien pendant un trait ou son enregistrement : l'historique reste
    // dans l'ordre (et aucun trait ne commence pendant l'annulation).
    if (from.isEmpty || _inkBusy || _ink != null || _inkSaving > 0) return;
    final messenger = ScaffoldMessenger.of(context);
    final step = from.removeLast();
    setState(() {
      _inkBusy = true;
      _selected = const {};
    });
    try {
      await (redo ? step.redo() : step.undo());
      to.add(step);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    } finally {
      if (mounted) setState(() => _inkBusy = false);
    }
  }

  /// Trait écrit sur la carte [card] : il rejoint sa partie écrite (la
  /// note-verso), exactement où il a été tracé ; « Annuler » (palette) le
  /// retire. Un
  /// trait qui sortirait d'une page de note ou de la zone d'écriture de la
  /// carte (elle ne la montrerait plus telle quelle) reste libre sur le
  /// tableau.
  Future<void> _writeOnCard(SceneCard card, _InkGesture g) async {
    final scene = _scene;
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    if (scene == null) {
      _clearLive(g.live);
      return;
    }
    final area = cardInkArea(card, scene.origin);
    final raw = g.stroke(List.unmodifiable(g.points));
    final stroke = strokeIntoCard(
      raw,
      BoardRect(area.left, area.top, area.width, area.height),
    );
    try {
      final ink = card.ink ?? InkDrawing.empty;
      if (!fitsNotePage(stroke) ||
          !inkFitsArea(ink.add(stroke), area.width, area.height)) {
        await _addLooseStroke(store, raw);
        return;
      }
      final itemId = card.item.id;
      var written = await store.appendItemInk(itemId, stroke);
      _pushInk(
        _InkStep(
          undo: () => store.undoDeletion(written.undo),
          redo: () async => written = await store.appendItemInk(itemId, stroke),
        ),
      );
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Écrit sur « ${card.item.title} »'),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    } finally {
      _clearLive(g.live);
    }
  }

  /// Trait enregistré dont l'affichage attend l'écriture relue.
  ({String id, InkStroke? live})? _pendingLive;

  /// Retire le trait en cours affiché s'il est encore [live].
  void _clearLive(InkStroke? live) {
    if (identical(_liveStroke.value, live)) _liveStroke.value = null;
  }

  void _cancelInk() {
    final g = _ink;
    if (g == null) return;
    _clearLive(g.live);
    _lasso.value = const [];
    setState(() {
      _ink = null;
      _erased.removeAll(g.erased);
    });
  }

  /// Efface les traits pris au lasso.
  Future<void> _eraseSelection() async {
    final ids = _selected;
    if (ids.isEmpty) return;
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _erased.addAll(ids);
      _selected = const {};
    });
    _inkSaving++;
    try {
      await _eraseStrokes(store, ids);
    } catch (e) {
      if (mounted) setState(() => _erased.removeAll(ids));
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    } finally {
      _inkSaving--;
    }
  }

  /// « Créer une connaissance » avec les traits pris au lasso : sa partie
  /// écrite est leur écriture, ramenée dans la carte ; son nœud est la
  /// région la plus profonde sous le centre de la sélection (« Non
  /// classées » hors de toute région) ; la carte prend la place des traits.
  Future<void> _createFromSelection() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      await _createFromSelectionOnce();
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  /// Une création en cours (dialogue ouvert ou enregistrement) : la barre
  /// de la sélection est inactive, la même écriture ne devient pas deux
  /// connaissances.
  var _creating = false;

  Future<void> _createFromSelectionOnce() async {
    final nodes = _nodes, items = _items, scene = _scene;
    final chosen = [
      for (final s in _strokes)
        if (_selected.contains(s.id)) s,
    ];
    if (chosen.isEmpty || nodes == null || items == null || scene == null) {
      return;
    }
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final area = chosen.map((s) => s.bounds).reduce((a, b) => a.union(b));
    final center = BoardPoint(
      area.x + area.width / 2,
      area.y + area.height / 2,
    );
    // Sur une leçon, pas de région : « Non classées » (modifiable), et la
    // carte est référencée sur la leçon à la place des traits.
    final lessonId = _lessonId;
    final target = lessonId != null
        ? KnowledgeNode.unsortedId
        : BoardEditor(nodes, items).regionAt(center) ??
              KnowledgeNode.unsortedId;
    final ink = InkDrawing([
      for (final s in chosen) s.absolute,
    ]).normalized(margin: 12);
    // Carte : l'écriture, ses marges, le titre et le glyphe.
    // Toute l'écriture visible, à l'échelle du tableau.
    final size = scene.config.cardSizeForInk(
      ink,
      insetsWidth: cardInkInsets.horizontal,
      insetsHeight: cardInkInsets.vertical,
    );
    final choice = await showWrittenItemDialog(
      context,
      nodeId: target,
      ink: ink,
    );
    if (choice == null || !mounted) return;
    // À la place des traits, si la branche est celle sous la sélection.
    final placement =
        lessonId == null &&
            choice.nodeId == target &&
            target != KnowledgeNode.unsortedId
        ? BoardEditor(
            _nodes ?? nodes,
            _items ?? items,
          ).placeNewCard(target, area.topLeft, size)
        : null;
    try {
      await store.createWrittenItem(
        nodeId: choice.nodeId,
        kind: choice.kind,
        title: choice.title,
        ink: ink,
        placement: placement,
        boardSize: size,
        consumedStrokes: [for (final s in chosen) s.id],
        lessonRef: lessonId == null
            ? null
            : (lessonId: lessonId, at: area.topLeft),
      );
      if (!mounted) return;
      setState(() => _selected = const {});
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(content: Text('Connaissance créée')),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    }
  }

  /// « Voir sur le tableau » : centre la vue sur la carte demandée, dès
  /// qu'elle est sur le tableau.
  void _focusRequested() {
    final id = boardFocus.value;
    if (id == null) return;
    if (_lessonId != null) {
      _switchBoard(null);
      return;
    }
    final scene = _scene;
    if (scene == null || _viewport.isEmpty) return;
    final card = scene.cards.where((c) => c.item.id == id).firstOrNull;
    if (card == null) return;
    boardFocus.value = null;
    _viewApplied = true;
    const scale = 1.0;
    _setView(
      Matrix4.identity()
        ..translateByDouble(
          _viewport.width / 2 - card.rect.center.dx * scale,
          _viewport.height / 2 - card.rect.center.dy * scale,
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1),
    );
  }

  double get _scale => _controller.value.getMaxScaleOnAxis();

  /// Vue de zoom [scale] centrée sur le point [p] du dessin.
  Matrix4 _centered(Offset p, double scale) => Matrix4.identity()
    ..translateByDouble(
      _viewport.width / 2 - p.dx * scale,
      _viewport.height / 2 - p.dy * scale,
      0,
      1,
    )
    ..scaleByDouble(scale, scale, scale, 1);

  /// Anime la vue jusqu'à [target].
  /// Anime la vue jusqu'à [target] ; faux si l'animation a été
  /// interrompue (un doigt posé, une autre animation).
  Future<bool> _animateTo(Matrix4 target) async {
    _move.stop();
    final tween = _moveTween = Matrix4Tween(
      begin: _controller.value.clone(),
      end: target,
    );
    try {
      await _move.forward(from: 0).orCancel;
    } on TickerCanceled {
      return false;
    } finally {
      // Une animation suivante a pu prendre la place.
      if (identical(_moveTween, tween)) _moveTween = null;
    }
    _scheduleSaveView();
    return true;
  }

  void _onMoveTick() {
    final tween = _moveTween;
    if (tween == null) return;
    _setView(tween.transform(Curves.easeInOut.transform(_move.value)));
  }

  /// « Rechercher » : cartes (et régions sur le tableau principal) par
  /// titre ; la vue va au résultat, mis en évidence un instant.
  Future<void> _search() async {
    final scene = _scene;
    if (scene == null) return;
    final cards = {for (final c in scene.cards) c.item.id: c.item.title};
    final regions = {for (final r in scene.regions) r.node.id: r.node.title};
    final hit = await showDialog<BoardSearchHit>(
      context: context,
      builder: (context) => _SearchDialog(cards: cards, regions: regions),
    );
    if (hit == null || !mounted) return;
    final current = _scene;
    if (current == null || _viewport.isEmpty) return;
    Rect? target;
    if (hit.isRegion) {
      target = current.regions
          .where((r) => r.node.id == hit.id)
          .firstOrNull
          ?.rect;
    } else {
      target = current.cards
          .where((c) => c.item.id == hit.id)
          .firstOrNull
          ?.rect;
    }
    if (target == null) return;
    // Une carte : lisible ; une région : entière dans la vue.
    final scale = hit.isRegion
        ? math
              .min(
                _viewport.width * 0.9 / target.width,
                _viewport.height * 0.9 / target.height,
              )
              .clamp(BoardPage.minScale, 1.0)
        : 1.0;
    final arrived = await _animateTo(_centered(target.center, scale));
    if (!arrived || !mounted) return;
    setState(() {
      _flashItem = hit.isRegion ? null : hit.id;
      _flashRegion = hit.isRegion ? hit.id : null;
    });
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 1000), () {
      if (mounted) {
        setState(() {
          _flashItem = null;
          _flashRegion = null;
        });
      }
    });
  }

  /// Centre la vue sur la carte [itemId] du tableau affiché.
  void _centerOn(String itemId) {
    final card = _scene?.cards.where((c) => c.item.id == itemId).firstOrNull;
    if (card == null || _viewport.isEmpty) return;
    _setView(
      Matrix4.identity()..translateByDouble(
        _viewport.width / 2 - card.rect.center.dx,
        _viewport.height / 2 - card.rect.center.dy,
        0,
        1,
      ),
    );
  }

  /// Point du tableau sous un point de l'écran.
  BoardPoint? _boardPoint(Offset global) {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    final scene = _scene;
    if (box == null || scene == null) return null;
    final local = box.globalToLocal(global);
    return BoardPoint(local.dx + scene.origin.dx, local.dy + scene.origin.dy);
  }

  /// Appui sur une carte, un bandeau de titre ou une poignée (mode
  /// édition) : à un seul doigt, le geste déplacera l'élément, pas la vue.
  void _onEditDown(PointerDownEvent event, BoardTarget target) {
    final nodes = _nodes, items = _items;
    if (!_editing ||
        _gesture != null ||
        _committing ||
        _awaitingGeneration != null ||
        // Un stylet n'est pas gêné par une paume posée ; un doigt ne
        // commence rien pendant qu'un autre doigt ou un stylet est posé.
        (_isTouch(event)
            ? _touches.isNotEmpty || _pens.isNotEmpty
            : _pens.isNotEmpty) ||
        nodes == null ||
        items == null ||
        (event.kind == PointerDeviceKind.mouse &&
            event.buttons != kPrimaryMouseButton)) {
      return;
    }
    setState(() {
      _gesture = _EditGesture(
        pointer: event.pointer,
        start: event.position,
        target: target,
        editor: BoardEditor(nodes, items),
        matrix: _controller.value.clone(),
        // Même seuil que le toucher : au-delà, celui-ci a renoncé.
        slop: computeHitSlop(
          event.kind,
          MediaQuery.maybeGestureSettingsOf(context),
        ),
      );
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    // Un doigt posé arrête l'animation de la vue (il prend la main).
    if (_move.isAnimating) _move.stop();
    _pointers.add(event.pointer);
    if (_pointers.length == 1) _suppressTap = false;
    if (_isTouch(event)) {
      _touches.add(event.pointer);
      // Paume posée pendant l'écriture : ignorée.
      if (_pens.isNotEmpty) return;
      // Deuxième doigt : pincer et déplacer la vue l'emportent (sur un
      // déplacement comme sur un lien en cours de tracé).
      if (_touches.length > 1) {
        _cancelGesture();
        _cancelLink();
        _cancelInk();
        return;
      }
      // « Écrire au doigt » : un seul doigt écrit, comme dans une note.
      if (_writing && _tools.fingerDraws) _startInk(event);
      return;
    }
    _pens.add(event.pointer);
    if (_pens.length == 1 && _writing) _startInk(event);
  }

  void _releasePointer(PointerEvent event) {
    _pointers.remove(event.pointer);
    _touches.remove(event.pointer);
    _pens.remove(event.pointer);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_linking?.pointer == event.pointer) {
      _moveLink(event);
      return;
    }
    if (_ink?.pointer == event.pointer) {
      _moveInk(event);
      return;
    }
    final g = _gesture;
    if (g == null || event.pointer != g.pointer) return;
    // La vue reste immobile pendant le geste.
    if (_controller.value != g.matrix) _setView(g.matrix.clone());
    final delta = event.position - g.start;
    if (!g.active && delta.distance <= g.slop) return;
    final at = _boardPoint(event.position);
    if (at == null) return;
    _suppressTap = true;
    g
      ..active = true
      ..delta = delta / g.matrix.getMaxScaleOnAxis()
      ..at = at;
    setState(() => _drag = _preview(g));
  }

  void _onPointerUp(PointerUpEvent event) {
    _releasePointer(event);
    if (_linking?.pointer == event.pointer) {
      _endLink(event);
      return;
    }
    if (_ink?.pointer == event.pointer) {
      _endInk();
      return;
    }
    final g = _gesture;
    if (g == null || event.pointer != g.pointer) return;
    if (!g.active) {
      // Simple toucher : la carte ou le nœud s'ouvre.
      setState(() => _gesture = null);
      return;
    }
    _commit(g);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _releasePointer(event);
    if (_linking?.pointer == event.pointer) _cancelLink();
    if (_ink?.pointer == event.pointer) _cancelInk();
    if (_gesture?.pointer == event.pointer) _cancelGesture();
  }

  void _cancelGesture() {
    if (_gesture == null && _drag == null) return;
    setState(() {
      _gesture = null;
      _drag = null;
    });
  }

  /// Rectangle demandé par une poignée tirée de [delta].
  static BoardRect _resized(BoardRect r, ResizeTarget t, Offset delta) {
    var left = r.x, top = r.y, right = r.right, bottom = r.bottom;
    if (t.hx < 0) left += delta.dx;
    if (t.hx > 0) right += delta.dx;
    if (t.hy < 0) top += delta.dy;
    if (t.hy > 0) bottom += delta.dy;
    return BoardRect(left, top, right - left, bottom - top);
  }

  BoardDrag _preview(_EditGesture g) {
    final editor = g.editor;
    final origin = _scene!.origin;
    return switch (g.target) {
      CardTarget() => BoardDrag(
        target: g.target,
        delta: g.delta,
        highlight: editor.regionAt(g.at),
      ),
      RegionTarget(:final nodeId) => BoardDrag(
        target: g.target,
        delta: g.delta,
        highlight: nodeId == KnowledgeNode.unsortedId
            ? null
            : editor.regionAt(g.at, excluding: nodeId, forRegion: true),
      ),
      final ResizeTarget t => () {
        final r = editor.clampResize(
          t.nodeId,
          _resized(editor.region(t.nodeId)!, t, g.delta),
        );
        return BoardDrag(
          target: t,
          resized: Rect.fromLTWH(
            r.x - origin.dx,
            r.y - origin.dy,
            r.width,
            r.height,
          ),
        );
      }(),
    };
  }

  /// Fin du geste : la modification est enregistrée en une transaction,
  /// avec « Annuler ».
  Future<void> _commit(_EditGesture g) async {
    if (_lessonId != null) {
      await _commitLessonMove(g);
      return;
    }
    final editor = g.editor;
    final d = g.delta;
    final edit = switch (g.target) {
      CardTarget(:final itemId) => editor.moveCard(
        itemId,
        topLeft: editor.card(itemId)!.translate(d.dx, d.dy),
        at: g.at,
      ),
      RegionTarget(:final nodeId) => editor.moveRegion(
        nodeId,
        topLeft: editor.region(nodeId)!.topLeft.translate(d.dx, d.dy),
        at: g.at,
      ),
      final ResizeTarget t => editor.resizeRegion(
        t.nodeId,
        _resized(editor.region(t.nodeId)!, t, d),
      ),
    };
    _gesture = null;
    if (edit.isEmpty) {
      setState(() => _drag = null);
      return;
    }
    // L'aperçu reste jusqu'à l'instantané qui reflète la modification.
    setState(() => _committing = true);
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final message = _describe(g.target, edit);
    // Une seule annulation vivante : la précédente disparaît.
    messenger.hideCurrentSnackBar();
    try {
      final undo = await store.applyBoardEdit(edit);
      if (!mounted) return;
      setState(() {
        _committing = false;
        if (_generation >= undo.generation) {
          _drag = null;
        } else {
          _awaitingGeneration = undo.generation;
        }
      });
      showActionSnackBar(
        messenger,
        content: Text(message),
        label: 'Annuler',
        onPressed: () =>
            _undo(store, messenger, () => store.undoBoardEdit(undo)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _committing = false;
        _awaitingGeneration = null;
        _drag = null;
      });
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    }
  }

  /// Tableau de leçon : une référence déplacée (aimantée sur la grille de
  /// 8), avec « Annuler ». Rien d'autre ne bouge.
  Future<void> _commitLessonMove(_EditGesture g) async {
    final lessonId = _lessonId!;
    _gesture = null;
    final target = g.target;
    final ref = target is CardTarget
        ? _refs.where((r) => r.itemId == target.itemId).firstOrNull
        : null;
    if (ref == null) {
      setState(() => _drag = null);
      return;
    }
    double snap(double v) => (v / 8).roundToDouble() * 8;
    final to = BoardPoint(
      snap(ref.position.x + g.delta.dx),
      snap(ref.position.y + g.delta.dy),
    );
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    _awaitingRefs = true;
    try {
      final before = await store.moveLessonRef(lessonId, ref.itemId, to);
      messenger.hideCurrentSnackBar();
      if (before != null) {
        showActionSnackBar(
          messenger,
          content: const Text('Référence déplacée'),
          label: 'Annuler',
          onPressed: () => _undo(
            store,
            messenger,
            () => store.moveLessonRef(lessonId, ref.itemId, before),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _awaitingRefs = false;
          _drag = null;
        });
      }
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    }
  }

  // --- Leçons : choix, ajout, références ---------------------------------------

  /// Appui long : sur le tableau principal, choisir des cartes pour une
  /// leçon ; sur une leçon, les actions d'une référence.
  void _onLongPressItem(KnowledgeItem item) {
    // Un doigt qui écrit (« Écrire au doigt ») et reste immobile pose un
    // point : il ne prend pas la carte.
    if (_ink != null) return;
    // Un glissé déjà commencé l'emporte ; sinon l'appui long gagne : la
    // carte ne bougera pas si le doigt glisse ensuite.
    final g = _gesture;
    if (g != null) {
      if (g.active) return;
      _cancelGesture();
    }
    _suppressTap = true;
    setState(() {
      if (_lessonId != null) {
        _refSelected = item.id;
      } else {
        _picked = _picked.contains(item.id)
            ? (_picked.toSet()..remove(item.id))
            : {..._picked, item.id};
      }
    });
  }

  /// « Ajouter à une leçon… » : les cartes choisies y sont référencées.
  Future<void> _addPickedToLesson() async {
    final ids = _picked;
    if (ids.isEmpty) return;
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final lesson = await pickLesson(context);
    if (lesson == null || !mounted) return;
    final added = await store.addLessonRefs(lesson.id, ids);
    setState(() => _picked = const {});
    showActionSnackBar(
      messenger,
      content: Text(
        added.length <= 1
            ? '${added.length} carte ajoutée à « ${lesson.title} »'
            : '${added.length} cartes ajoutées à « ${lesson.title} »',
      ),
      label: 'Ouvrir',
      onPressed: () => _switchBoard(lesson.id),
    );
  }

  /// Tableau de leçon : chercher une carte par son titre et la poser au
  /// centre de la vue.
  Future<void> _addCardToLesson() async {
    final lessonId = _lessonId;
    if (lessonId == null) return;
    final store = AppScope.of(context).store;
    final item = await pickItem(
      context,
      title: 'Ajouter une carte à la leçon',
      exclude: {for (final r in _refs) r.itemId},
    );
    if (item == null || !mounted) return;
    final scene = _scene;
    BoardPoint? at;
    if (scene != null && !_viewport.isEmpty) {
      final inverse = Matrix4.inverted(_controller.value);
      final c = MatrixUtils.transformPoint(
        inverse,
        _viewport.center(Offset.zero),
      );
      at = BoardPoint(
        c.dx + scene.origin.dx - scene.config.cardWidth / 2,
        c.dy + scene.origin.dy - scene.config.cardHeight / 2,
      );
    }
    await store.addLessonRefs(lessonId, [item.id], at: at);
  }

  Future<void> _removeRef(String itemId) async {
    final lessonId = _lessonId;
    if (lessonId == null) return;
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _refSelected = null);
    final deletion = await store.removeLessonRef(lessonId, itemId);
    showActionSnackBar(
      messenger,
      content: const Text('Retirée de la leçon (la carte reste)'),
      label: 'Annuler',
      onPressed: () =>
          _undo(store, messenger, () => store.undoDeletion(deletion)),
    );
  }

  Future<void> _annotateRef(LessonRef ref) async {
    final store = AppScope.of(context).store;
    final note = await askName(
      context,
      title: 'Annotation',
      initial: ref.note ?? '',
      hint: 'Exemple à développer, transition…',
    );
    if (note == null) return;
    await store.setLessonRefNote(ref.lessonId, ref.itemId, note);
  }

  Future<void> _renameLesson(Lesson lesson) async {
    final store = AppScope.of(context).store;
    final name = await askName(
      context,
      title: 'Renommer la leçon',
      initial: lesson.title,
    );
    if (name != null) await store.renameLesson(lesson.id, name);
  }

  Future<void> _deleteLesson(Lesson lesson) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    _switchBoard(null);
    final deletion = await store.deleteLesson(lesson.id);
    showActionSnackBar(
      messenger,
      content: Text('Leçon « ${lesson.title} » supprimée (les cartes restent)'),
      label: 'Annuler',
      onPressed: () =>
          _undo(store, messenger, () => store.undoDeletion(deletion)),
    );
  }

  /// Choix du tableau : principal ou une leçon ; actions de la leçon.
  Widget _boardSwitcher() {
    final lesson = _lesson;
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<Object>(
            key: const ValueKey('board switcher'),
            tooltip: 'Changer de tableau',
            onSelected: (choice) async {
              if (choice == 'main') {
                _switchBoard(null);
              } else if (choice == 'new') {
                final created = await createLessonDialog(context);
                if (created != null) _switchBoard(created.id);
              } else if (choice is Lesson) {
                _switchBoard(choice.id);
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'main',
                child: ListTile(
                  leading: Icon(Icons.dashboard_outlined),
                  title: Text('Tableau principal'),
                ),
              ),
              for (final l in _lessons)
                PopupMenuItem(
                  value: l,
                  child: ListTile(
                    leading: const Icon(Icons.co_present_outlined),
                    title: Text(l.title),
                  ),
                ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'new',
                child: ListTile(
                  leading: Icon(Icons.add),
                  title: Text('Nouvelle leçon…'),
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    lesson == null
                        ? Icons.dashboard_outlined
                        : Icons.co_present_outlined,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      lesson?.title ?? 'Tableau principal',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          ),
          if (lesson != null)
            PopupMenuButton<String>(
              key: const ValueKey('lesson menu'),
              tooltip: 'Leçon',
              onSelected: (action) {
                switch (action) {
                  case 'add':
                    _addCardToLesson();
                  case 'review':
                    reviewLesson(context, lesson);
                  case 'rename':
                    _renameLesson(lesson);
                  case 'delete':
                    _deleteLesson(lesson);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'add', child: Text('Ajouter une carte…')),
                PopupMenuItem(
                  value: 'review',
                  child: Text('Réviser cette leçon'),
                ),
                PopupMenuItem(value: 'rename', child: Text('Renommer')),
                PopupMenuItem(
                  value: 'delete',
                  child: Text('Supprimer la leçon'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// Barre d'une référence choisie : fiche, tableau principal, annotation,
  /// retrait.
  Widget _refBar(LessonRef ref) {
    final item = _items?.where((i) => i.id == ref.itemId).firstOrNull;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 88,
      child: SafeArea(
        child: Center(
          child: Material(
            key: const ValueKey('reference bar'),
            elevation: 4,
            borderRadius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    child: Text(
                      ref.note == null
                          ? item?.title ?? ''
                          : '${item?.title ?? ''} — ${ref.note}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: item == null
                        ? null
                        : () {
                            setState(() => _refSelected = null);
                            _openItem(item);
                          },
                    child: const Text('Ouvrir la fiche'),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _refSelected = null);
                      boardFocus.value = ref.itemId;
                    },
                    child: const Text('Voir sur le tableau principal'),
                  ),
                  TextButton(
                    onPressed: () => _annotateRef(ref),
                    child: const Text('Annotation…'),
                  ),
                  FilledButton.tonal(
                    onPressed: () => _removeRef(ref.itemId),
                    child: const Text('Retirer de la leçon'),
                  ),
                  IconButton(
                    tooltip: 'Fermer',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _refSelected = null),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// « Annuler » : refusé (avec un message) si le tableau a changé depuis.
  static Future<void> _undo(
    VergerStore store,
    ScaffoldMessengerState messenger,
    Future<void> Function() undo,
  ) async {
    try {
      await undo();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    }
  }

  static String _errorMessage(Object e) => switch (e) {
    ArgumentError(:final message) => '$message',
    StateError(:final message) => message,
    _ => 'La modification n\'a pas pu être enregistrée.',
  };

  String _describe(BoardTarget target, BoardEdit edit) {
    String title(String? id) =>
        _nodes?.where((n) => n.id == id).firstOrNull?.title ??
        KnowledgeNode.unsortedTitle;
    return switch (target) {
      CardTarget() => switch (edit.itemMove) {
        null => 'Carte déplacée',
        (nodeId: final n, itemId: _) => 'Carte rangée dans « ${title(n)} »',
      },
      RegionTarget(:final nodeId) => switch (edit.nodeMove) {
        null => 'Région déplacée',
        (parentId: null, nodeId: _) => '« ${title(nodeId)} » devient un arbre',
        (parentId: final p?, nodeId: _) =>
          '« ${title(nodeId)} » rattachée à « ${title(p)} »',
      },
      ResizeTarget() => 'Région redimensionnée',
    };
  }

  void _openItem(KnowledgeItem item) {
    if (_suppressTap) return;
    // Une carte modèle : d'abord la sélectionner (ses cas en évidence) ;
    // la fiche s'ouvre depuis le panneau.
    if (item.isModel && _model != item.id) {
      setState(() {
        _model = item.id;
        _selectedLink = null;
      });
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ItemDetailPage(itemId: item.id)),
    );
  }

  void _openNode(KnowledgeNode node) {
    if (_suppressTap) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => NodePage(nodeId: node.id)));
  }

  @override
  Widget build(BuildContext context) {
    final scene = _scene;
    if (scene == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (scene.regions.isEmpty && _lessonId == null) {
      final theme = Theme.of(context);
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'Le tableau est vide : créez un arbre dans l\'onglet « Arbres ».',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        if (viewport != _viewport) {
          _viewport = viewport;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(_applyInitialView);
          });
        }
        return Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _onPointerDown,
                  onPointerMove: _onPointerMove,
                  onPointerUp: _onPointerUp,
                  onPointerCancel: _onPointerCancel,
                  child: GraphViewer(
                    transformationController: _controller,
                    constrained: false,
                    minScale: BoardPage.minScale,
                    maxScale: BoardPage.maxScale,
                    boundaryMargin: const EdgeInsets.all(double.infinity),
                    panEnabled:
                        _gesture == null && _ink == null && _linking == null,
                    child: BoardCanvas(
                      key: _canvasKey,
                      scene: scene,
                      controller: _controller,
                      viewport: viewport,
                      onOpenItem: _openItem,
                      onOpenNode: _openNode,
                      editing: _editing && _tool == BoardTool.move,
                      drag: _drag,
                      onEditDown: _onEditDown,
                      liveStroke: _liveStroke,
                      lasso: _lasso,
                      selectedStrokes: _selected,
                      hiddenStrokes: _erased,
                      links: _links,
                      visibleLinkTypes: _visibleTypes,
                      selectedLink: _selectedLink,
                      highlighted: _highlighted,
                      linkDraft: _linkDraft,
                      onConnectorDown: _onConnectorDown,
                      onArrowTap: (link) => setState(() {
                        _selectedLink = link;
                      }),
                      onLongPressItem: _onLongPressItem,
                      picked: {..._picked, ?_refSelected, ?_flashItem},
                      flashRegion: _flashRegion,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 16,
              top: 16,
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FilterChip(
                      avatar: const Icon(Icons.edit_outlined),
                      label: const Text('Édition'),
                      tooltip:
                          'Déplacer, redimensionner, écrire au stylet sur le '
                          'tableau',
                      selected: _editing,
                      showCheckmark: false,
                      elevation: 2,
                      onSelected: _setEditing,
                    ),
                    if (_editing) ...[
                      const SizedBox(height: 8),
                      Material(
                        elevation: 2,
                        borderRadius: BorderRadius.circular(24),
                        child: SegmentedButton<BoardTool>(
                          segments: const [
                            ButtonSegment(
                              value: BoardTool.move,
                              icon: Icon(Icons.open_with),
                              label: Text('Déplacer'),
                            ),
                            ButtonSegment(
                              value: BoardTool.write,
                              icon: Icon(Icons.draw_outlined),
                              label: Text('Écrire'),
                            ),
                          ],
                          selected: {_tool},
                          showSelectedIcon: false,
                          onSelectionChanged: (s) => _setTool(s.first),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Positioned(
              left: 16,
              top: 16,
              child: SafeArea(child: _linkTypeBar()),
            ),
            if (_minimap && !viewport.isEmpty)
              Positioned(
                left: 16,
                top: 72,
                child: SafeArea(
                  child: BoardMinimap(
                    scene: scene,
                    controller: _controller,
                    viewport: viewport,
                    onJump: (p) {
                      _move.stop();
                      _setView(_centered(p, _scale));
                      _scheduleSaveView();
                    },
                  ),
                ),
              ),
            if (_model != null) _modelPanel(scene),
            if (_selectedLink case final link?) _linkBar(link),
            if (_selected.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: SafeArea(
                  child: Center(
                    child: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(28),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: _creating
                                  ? null
                                  : _createFromSelection,
                              icon: const Icon(Icons.add_card),
                              label: const Text('Créer une connaissance'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _creating ? null : _eraseSelection,
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Effacer'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _selected = const {}),
                              child: const Text('Désélectionner'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 16,
              left: 0,
              right: 0,
              child: SafeArea(child: Center(child: _boardSwitcher())),
            ),
            // Le message ne prend pas les touchers : on écrit dessous.
            if (_lessonId != null && _refs.isEmpty)
              const IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(48),
                    child: Text(
                      'Aucune carte dans cette leçon. Ajoutez-en depuis le '
                      'tableau principal (appui long sur des cartes), depuis '
                      'leur fiche, ou « Ajouter une carte… ».',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            if (_picked.isNotEmpty && _lessonId == null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 88,
                child: SafeArea(
                  child: Center(
                    child: Material(
                      key: const ValueKey('picked bar'),
                      elevation: 4,
                      borderRadius: BorderRadius.circular(28),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: _addPickedToLesson,
                              icon: const Icon(Icons.co_present_outlined),
                              label: Text(
                                'Ajouter à une leçon… (${_picked.length})',
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _picked = const {}),
                              child: const Text('Désélectionner'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_refSelected case final id?)
              if (_refs.where((r) => r.itemId == id).firstOrNull
                  case final ref?)
                _refBar(ref),
            // La palette des notes : annuler / rétablir sous les outils du
            // mode édition, son bouton au-dessus de « Recentrer ».
            if (_writing)
              Positioned.fill(
                child: SafeArea(
                  child: InkPalette(
                    tools: _tools,
                    canUndo: _inkUndo.isNotEmpty && !_inkBusy,
                    canRedo: _inkRedo.isNotEmpty && !_inkBusy,
                    onUndo: () => _replayInk(redo: false),
                    onRedo: () => _replayInk(redo: true),
                    margin: const EdgeInsets.fromLTRB(16, 116, 16, 184),
                  ),
                ),
              ),
            Positioned(
              right: 16,
              bottom: 16,
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FloatingActionButton.small(
                      heroTag: null,
                      tooltip: 'Rechercher une carte ou une région',
                      onPressed: _search,
                      child: const Icon(Icons.search),
                    ),
                    const SizedBox(height: 8),
                    FloatingActionButton.small(
                      heroTag: null,
                      tooltip: _minimap
                          ? 'Masquer le plan'
                          : 'Afficher le plan',
                      onPressed: () => setState(() => _minimap = !_minimap),
                      child: Icon(_minimap ? Icons.map : Icons.map_outlined),
                    ),
                    const SizedBox(height: 8),
                    FloatingActionButton.extended(
                      heroTag: null,
                      onPressed: _fit,
                      icon: const Icon(Icons.fit_screen),
                      label: const Text('Recentrer'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Geste d'édition en cours (un seul doigt).
class _EditGesture {
  _EditGesture({
    required this.pointer,
    required this.start,
    required this.target,
    required this.editor,
    required this.matrix,
    required this.slop,
  });

  /// Seuil au-delà duquel le geste devient un glissé (celui du toucher).
  final double slop;

  final int pointer;

  /// Point de départ, à l'écran.
  final Offset start;
  final BoardTarget target;

  /// Opérations sur l'instantané du début du geste.
  final BoardEditor editor;

  /// Vue au début du geste, maintenue pendant le geste.
  final Matrix4 matrix;

  /// Au-delà du seuil de glissé (sinon : simple toucher).
  var active = false;

  /// Déplacement, en unités du tableau.
  var delta = Offset.zero;

  /// Point du tableau sous le doigt.
  var at = const BoardPoint(0, 0);
}

/// Une modification de l'écriture du tableau, à annuler puis rétablir.
class _InkStep {
  _InkStep({required this.undo, required this.redo});

  final Future<void> Function() undo;
  final Future<void> Function() redo;
}

/// Trait, gomme ou lasso en cours (un seul stylet, souris ou doigt).
class _InkGesture {
  _InkGesture({
    required this.pointer,
    required this.mode,
    required this.matrix,
    required InkTools tools,
    this.card,
  }) : _style = tools.stroke(const []);

  /// Carte sous le début du trait : il ira dans sa partie écrite.
  final SceneCard? card;

  final int pointer;

  /// Outil du geste (la gomme pour le bout gomme du stylet).
  final InkMode mode;

  /// Couleur, épaisseur et outil du début du geste.
  final InkStroke _style;

  /// Trait de l'outil du geste sur [points].
  InkStroke stroke(List<InkPoint> points) => InkStroke(
    points: points,
    color: _style.color,
    width: _style.width,
    tool: _style.tool,
  );

  /// Vue au début du geste, maintenue pendant le geste.
  final Matrix4 matrix;

  /// Points, en coordonnées du tableau.
  final points = <InkPoint>[];

  /// Traits touchés par la gomme.
  final erased = <String>{};

  /// Dernier état affiché du trait en cours.
  InkStroke? live;
}

/// Lien en cours de tracé depuis la poignée d'une carte.
class _LinkGesture {
  _LinkGesture({
    required this.pointer,
    required this.fromId,
    required this.matrix,
  });

  final int pointer;
  final String fromId;

  /// Vue au début du geste, maintenue pendant le geste.
  final Matrix4 matrix;
}

/// Échantillon du style d'une flèche (barre des types de liens).
class _LegendPainter extends CustomPainter {
  _LegendPainter(this.type);

  final ItemLinkType type;

  @override
  void paint(Canvas canvas, Size size) {
    final style = arrowStyle(type);
    final paint = Paint()
      ..color = const Color(0xFF555555)
      ..strokeWidth = style.width;
    final y = size.height / 2;
    final dashes = style.dashes;
    if (dashes == null) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    } else {
      var x = 0.0;
      var on = true;
      var k = 0;
      while (x < size.width) {
        final len = dashes[k % dashes.length] / 2;
        if (on) {
          canvas.drawLine(
            Offset(x, y),
            Offset((x + len).clamp(0, size.width).toDouble(), y),
            paint,
          );
        }
        x += len;
        on = !on;
        k++;
      }
    }
  }

  @override
  bool shouldRepaint(_LegendPainter old) => old.type != type;
}

/// Recherche d'une carte ou d'une région par son titre.
class _SearchDialog extends StatefulWidget {
  const _SearchDialog({required this.cards, required this.regions});

  final Map<String, String> cards;
  final Map<String, String> regions;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hits = searchBoard(
      _query.text,
      cards: widget.cards,
      regions: widget.regions,
    );
    return AlertDialog(
      title: const Text('Rechercher sur le tableau'),
      content: SizedBox(
        width: 460,
        height: 380,
        child: Column(
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Titre d\'une carte ou d\'une région',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (hits.isNotEmpty) Navigator.pop(context, hits.first);
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  for (final h in hits)
                    ListTile(
                      leading: Icon(
                        h.isRegion
                            ? Icons.crop_square
                            : Icons.sticky_note_2_outlined,
                      ),
                      title: Text(h.title),
                      subtitle: Text(h.isRegion ? 'Région' : 'Carte'),
                      onTap: () => Navigator.pop(context, h),
                    ),
                  if (_query.text.trim().isNotEmpty && hits.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Aucun résultat.'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

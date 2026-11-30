import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:verger_core/verger_core.dart';

import 'database.dart';

/// Un nœud ne peut pas être supprimé : il contient encore des sous-nœuds ou
/// des connaissances (utiliser `recursive: true`).
class NodeNotEmptyException implements Exception {
  const NodeNotEmptyException(this.nodeId);
  final String nodeId;
  @override
  String toString() => 'NodeNotEmptyException($nodeId)';
}

/// La révision a été calculée à partir d'un état qui n'est plus l'état
/// enregistré (révision concurrente ou écran périmé).
class StaleReviewException implements Exception {
  const StaleReviewException(this.itemId);
  final String itemId;
  @override
  String toString() => 'StaleReviewException($itemId)';
}

/// Ce qu'une suppression a retiré, pour la défaire avec
/// [VergerStore.undoDeletion] (bouton « Annuler »). Les lignes sont remises
/// telles quelles, avec les mêmes identifiants.
final class Deletion {
  Deletion._(this._undo);
  final Future<void> Function() _undo;
}

/// Annulation d'une modification du tableau, rendue par
/// [VergerStore.applyBoardEdit] (à passer à [VergerStore.undoBoardEdit]).
class BoardUndo {
  BoardUndo._(this.generation, this._undo);

  /// Génération du tableau après la modification : un instantané de
  /// [VergerStore.watchBoard] d'au moins cette génération la reflète.
  final int generation;
  final Future<void> Function() _undo;
}

/// Bilan d'une mise à jour de PDF.
/// PDF joint à un paquet (ou téléchargé à l'import), déjà analysé.
/// Endroit d'un contenu rattaché à une connaissance créée depuis une note
/// (voir [VergerStore.createWrittenItem]) : zone d'une page de PDF, ou
/// extrait d'une vidéo.
typedef ItemAnnex = ({
  String documentId,
  int? page,
  NormalizedRect? region,
  int? startMs,
  int? endMs,
  Uint8List? snapshot,
});

/// Instantané du tableau (voir [VergerStore.watchBoard]).
typedef BoardSnapshot = ({
  List<KnowledgeNode> nodes,
  List<KnowledgeItem> items,
  int generation,
});

typedef PackPdf = ({
  Uint8List bytes,
  String contentHash,
  List<Uint8List> fingerprints,
});

typedef DocumentUpdate = ({
  /// Ancres déplacées vers une autre page (pages insérées ou supprimées).
  int moved,

  /// Ancres dont la page n'a pas été retrouvée : à vérifier.
  int flagged,

  /// Pages apparues (à partir de 1), pour y attacher les nouveaux versos.
  List<int> newPages,
});

/// Import d'un paquet dont un arbre est déjà sur l'appareil (même
/// identifiant : paquet réimporté, ou mis à jour par son auteur).
enum PackImportMode {
  /// L'arbre local devient celui du paquet : branches, connaissances, notes
  /// et recto/verso absents du paquet sont supprimés.
  replace,

  /// Le paquet met à jour et complète l'arbre local, sans rien en supprimer.
  combine,
}

/// Effet de l'import d'un paquet sur les arbres déjà présents.
final class PackImportPreview {
  const PackImportPreview({
    this.existing = const [],
    this.branches = 0,
    this.items = 0,
    this.notes = 0,
    this.anchors = 0,
    this.links = 0,
    this.prerequisites = 0,
    this.reviews = 0,
  });

  /// Arbres (ou branches) locaux que le paquet met à jour.
  final List<KnowledgeNode> existing;

  /// Éléments locaux absents du paquet : supprimés par
  /// [PackImportMode.replace], conservés par [PackImportMode.combine].
  final int branches;
  final int items;
  final int notes;
  final int anchors;

  /// Rattachements de contenus aux nœuds de l'arbre.
  final int links;

  /// Prérequis entre connaissances de l'arbre.
  final int prerequisites;

  /// Révisions des connaissances que [PackImportMode.replace] supprime.
  final int reviews;

  bool get updatesExisting => existing.isNotEmpty;

  /// Vrai si remplacer et combiner diffèrent (sinon, rien à demander).
  bool get wouldLose =>
      branches + items + notes + anchors + links + prerequisites > 0;
}

/// Correspondance d'un paquet avec les données locales (voir `_planPack`).
class _PackPlan {
  const _PackPlan({
    required this.existing,
    required this.localNodes,
    required this.localItems,
    required this.targetNodes,
    required this.targetItems,
    required this.nodeIds,
    required this.itemIds,
    required this.anchorIds,
    required this.noteIds,
    required this.lostNodes,
    required this.lostItems,
    required this.lostAnchors,
    required this.lostNotes,
    required this.localDocuments,
    required this.documentIds,
    required this.pageRemaps,
    required this.lostLinks,
    required this.lostPrerequisites,
    required this.localAnchorPages,
    required this.localNotePages,
  });

  /// Racines du paquet déjà présentes.
  final List<KnowledgeNode> existing;
  final Map<String, KnowledgeNode> localNodes;
  final Set<String> localItems;

  /// Partie locale mise à jour : descendance des racines déjà présentes.
  final Set<String> targetNodes;
  final Set<String> targetItems;

  /// Identifiant du paquet → identifiant enregistré.
  final Map<String, String> nodeIds;
  final Map<String, String> itemIds;
  final Map<String, String> anchorIds;
  final Map<String, String> noteIds;

  /// Éléments de la partie locale absents du paquet.
  final Set<String> lostNodes;
  final Set<String> lostItems;
  final Set<String> lostAnchors;
  final Set<String> lostNotes;

  /// Rattachements de contenus et prérequis internes absents du paquet.
  final List<ResourceLink> lostLinks;
  final List<Prerequisite> lostPrerequisites;

  final Map<String, SourceDocument> localDocuments;

  /// Contenu du paquet → contenu enregistré (local réutilisé, ou ajouté).
  final Map<String, String> documentIds;

  /// Pages du paquet → pages du contenu local, quand les versions diffèrent
  /// (clé : identifiant du contenu dans le paquet).
  final Map<String, PageRemap> pageRemaps;

  /// Pages des ancres et des notes locales, gardées quand celle du paquet
  /// n'est pas retrouvée dans la version locale du contenu.
  final Map<String, int?> localAnchorPages;
  final Map<String, int?> localNotePages;
}

/// Accès aux données du Verger. L'application ne manipule que des types du
/// domaine (`verger_core`) ; drift reste un détail d'implémentation.
class VergerStore {
  VergerStore(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final VergerDatabase _db;
  final DateTime Function() _clock;

  DateTime _now() => _clock().toUtc();

  Future<void> close() => _db.close();

  // --- Nœuds ---------------------------------------------------------------

  Future<List<KnowledgeNode>> allNodes() async =>
      (await _nodesQuery().get()).map(_toNode).toList();

  Stream<List<KnowledgeNode>> watchNodes() =>
      _nodesQuery().watch().map((rows) => rows.map(_toNode).toList());

  Future<KnowledgeNode?> node(String id) async {
    final row = await (_db.select(
      _db.nodes,
    )..where((n) => n.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toNode(row);
  }

  /// Crée un nœud à la fin de ses frères (un arbre si [parentId] est `null`).
  Future<KnowledgeNode> createNode({
    required String title,
    String? parentId,
    String? curriculumKey,
    NodeOrigin origin = NodeOrigin.user,
  }) => _db.transaction(() async {
    _checkParent(parentId);
    final row = NodeRow(
      id: newId(),
      parentId: parentId,
      title: title.trim(),
      sortIndex: (await _siblings(parentId)).length,
      curriculumKey: curriculumKey,
      origin: origin,
      createdAt: _now(),
    );
    await _db.into(_db.nodes).insert(row);
    return _toNode(row);
  });

  Future<void> renameNode(String id, String title) =>
      (_db.update(_db.nodes)..where((n) => n.id.equals(id))).write(
        NodesCompanion(title: Value(title.trim())),
      );

  /// Déplace un nœud sous [newParentId] (`null` : en fait un arbre), à la
  /// position [index] parmi ses nouveaux frères (à la fin par défaut).
  /// « Non classées » reste un arbre et n'accueille aucun nœud.
  Future<void> moveNode(String id, {String? newParentId, int? index}) =>
      _db.transaction(() async {
        _checkParent(newParentId);
        if (id == KnowledgeNode.unsortedId && newParentId != null) {
          throw ArgumentError(_unsortedStaysTree);
        }
        // Interdit de déplacer un nœud dans sa propre descendance.
        for (String? cursor = newParentId; cursor != null;) {
          if (cursor == id) {
            throw ArgumentError(
              'Un nœud ne peut pas devenir son propre '
              'descendant.',
            );
          }
          cursor = (await node(cursor))?.parentId;
        }
        final moving = await node(id);
        if (moving == null) throw ArgumentError.value(id, 'id', 'inconnu');

        final oldSiblings = (await _siblings(
          moving.parentId,
        )).where((n) => n.id != id).toList();
        await _renumber(oldSiblings.map((n) => n.id).toList());

        final newSiblings = moving.parentId == newParentId
            ? oldSiblings
            : await _siblings(newParentId);
        final ids = newSiblings.map((n) => n.id).toList()
          ..insert(
            (index ?? newSiblings.length).clamp(0, newSiblings.length),
            id,
          );
        await (_db.update(_db.nodes)..where((n) => n.id.equals(id))).write(
          NodesCompanion(parentId: Value(newParentId)),
        );
        await _renumber(ids);
        // Ailleurs dans l'arbre : la branche sera replacée sur le tableau.
        if (moving.parentId != newParentId) await _clearBranchGeometry(id);
      });

  /// Supprime un nœud. Sans [recursive], refuse s'il n'est pas vide ; avec,
  /// supprime aussi sous-nœuds, connaissances et historiques.
  Future<void> deleteNode(String id, {bool recursive = false}) =>
      _db.transaction(() async {
        final victim = await node(id);
        if (victim == null) return;
        final all = await allNodes();
        final subtree = <String>[id];
        for (var i = 0; i < subtree.length; i++) {
          subtree.addAll(
            all.where((n) => n.parentId == subtree[i]).map((n) => n.id),
          );
        }
        if (!recursive) {
          final hasItems =
              await (_db.select(_db.items)
                    ..where((i) => i.nodeId.equals(id))
                    ..limit(1))
                  .getSingleOrNull() !=
              null;
          if (subtree.length > 1 || hasItems) throw NodeNotEmptyException(id);
        }
        await (_db.delete(
          _db.items,
        )..where((i) => i.nodeId.isIn(subtree))).go();
        // Des feuilles vers la racine, pour respecter les clés étrangères.
        for (final nodeId in subtree.reversed) {
          await (_db.delete(_db.nodes)..where((n) => n.id.equals(nodeId))).go();
        }
        await _renumber(
          (await _siblings(victim.parentId)).map((n) => n.id).toList(),
        );
      });

  // --- Connaissances -------------------------------------------------------

  Future<List<KnowledgeItem>> allItems() async =>
      (await _itemsQuery().get()).map(_toItem).toList();

  Stream<List<KnowledgeItem>> watchItems({String? nodeId}) => _itemsQuery(
    nodeId: nodeId,
  ).watch().map((rows) => rows.map(_toItem).toList());

  Future<KnowledgeItem?> item(String id) async {
    final row = await (_db.select(
      _db.items,
    )..where((i) => i.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toItem(row);
  }

  Future<KnowledgeItem> createItem({
    required String nodeId,
    required ItemKind kind,
    required String title,
    String? body,
    ExerciseLevel? level,
    String? autoExercise,
  }) => _db.transaction(() async {
    final now = _now();
    final item = KnowledgeItem(
      id: newId(),
      nodeId: nodeId,
      kind: kind,
      title: title.trim(),
      body: _blankToNull(body),
      level: kind.family == ItemFamily.exercise ? level : null,
      autoExercise: kind.family == ItemFamily.exercise
          ? _blankToNull(autoExercise)
          : null,
      sortIndex: await _nextItemIndex(nodeId),
      createdAt: now,
      updatedAt: now,
    );
    await _db.into(_db.items).insert(_itemCompanion(item));
    return item;
  });

  /// Position après la dernière connaissance de [nodeId].
  Future<int> _nextItemIndex(String nodeId) async {
    final max = _db.items.sortIndex.max();
    final row =
        await (_db.selectOnly(_db.items)
              ..addColumns([max])
              ..where(_db.items.nodeId.equals(nodeId)))
            .getSingle();
    final value = row.read(max);
    return value == null ? 0 : value + 1;
  }

  /// Modifie le contenu d'une connaissance (jamais son état de révision).
  /// Changée de nœud, elle se place après les connaissances de celui-ci ;
  /// la difficulté et l'exercice corrigé ne concernent que les exercices.
  Future<void> updateItem(
    String id, {
    String? title,
    String? Function()? body,
    ItemKind? kind,
    ExerciseLevel? Function()? level,
    String? Function()? autoExercise,
    String? nodeId,
    bool? suspended,
  }) => _db.transaction(() async {
    final current = await item(id);
    if (current == null) return;
    final moved = nodeId != null && nodeId != current.nodeId;
    final family = (kind ?? current.kind).family;
    final newLevel = family != ItemFamily.exercise
        ? const Value<ExerciseLevel?>(null)
        : level == null
        ? const Value<ExerciseLevel?>.absent()
        : Value(level());
    final newAuto = family != ItemFamily.exercise
        ? const Value<String?>(null)
        : autoExercise == null
        ? const Value<String?>.absent()
        : Value(_blankToNull(autoExercise()));
    await (_db.update(_db.items)..where((i) => i.id.equals(id))).write(
      ItemsCompanion(
        title: title == null ? const Value.absent() : Value(title.trim()),
        body: body == null ? const Value.absent() : Value(_blankToNull(body())),
        kind: Value.absentIfNull(kind),
        level: newLevel,
        autoExercise: newAuto,
        nodeId: moved ? Value(nodeId) : const Value.absent(),
        sortIndex: moved
            ? Value(await _nextItemIndex(nodeId))
            : const Value.absent(),
        // Changée de nœud : replacée sur le tableau, dans sa région.
        boardX: moved ? const Value(null) : const Value.absent(),
        boardY: moved ? const Value(null) : const Value.absent(),
        suspended: Value.absentIfNull(suspended),
        updatedAt: Value(_now()),
      ),
    );
    if (moved) await _dropEmptyUnsorted();
  });

  /// Place une connaissance dans [nodeId] à la position [index] parmi les
  /// autres connaissances de ce nœud (à la fin par défaut).
  Future<void> moveItem(String id, {required String nodeId, int? index}) =>
      _db.transaction(() async {
        final moving = await item(id);
        if (moving == null) throw ArgumentError.value(id, 'id', 'inconnu');
        if (await node(nodeId) == null) {
          throw ArgumentError.value(nodeId, 'nodeId', 'inconnu');
        }
        if (moving.nodeId != nodeId) {
          final left = (await _itemsQuery(
            nodeId: moving.nodeId,
          ).get()).where((i) => i.id != id).map((i) => i.id).toList();
          await _renumberItems(left);
        }
        final siblings = (await _itemsQuery(
          nodeId: nodeId,
        ).get()).where((i) => i.id != id).map((i) => i.id).toList();
        siblings.insert(
          (index ?? siblings.length).clamp(0, siblings.length),
          id,
        );
        if (moving.nodeId != nodeId) {
          await (_db.update(_db.items)..where((i) => i.id.equals(id))).write(
            ItemsCompanion(
              nodeId: Value(nodeId),
              updatedAt: Value(_now()),
              boardX: const Value(null),
              boardY: const Value(null),
            ),
          );
        }
        await _renumberItems(siblings);
        await _dropEmptyUnsorted();
      });

  Future<void> _renumberItems(List<String> orderedIds) async {
    for (final (index, id) in orderedIds.indexed) {
      await (_db.update(_db.items)..where((i) => i.id.equals(id))).write(
        ItemsCompanion(sortIndex: Value(index)),
      );
    }
  }

  /// Supprime une connaissance avec son historique de révision et ses liens
  /// (prérequis, recto / verso) ; ses notes restent, détachées. L'annulation
  /// rétablit tout, notes rattachées comprises.
  Future<Deletion> deleteItem(String id) => _db.transaction(() async {
    final item = await (_db.select(
      _db.items,
    )..where((i) => i.id.equals(id))).getSingleOrNull();
    final logs = await (_db.select(
      _db.reviewLogs,
    )..where((l) => l.itemId.equals(id))).get();
    final edges = await (_db.select(
      _db.prerequisites,
    )..where((p) => p.itemId.equals(id) | p.requiresId.equals(id))).get();
    final anchors = await _anchorsQuery(itemId: id).get();
    final typed = await (_db.select(
      _db.itemLinks,
    )..where((l) => l.itemId.equals(id) | l.targetId.equals(id))).get();
    final refs = await (_db.select(
      _db.lessonRefs,
    )..where((r) => r.itemId.equals(id))).get();
    final noteIds = [
      for (final n in await (_db.select(
        _db.notes,
      )..where((n) => n.itemId.equals(id))).get())
        n.id,
    ];
    await (_db.delete(_db.items)..where((i) => i.id.equals(id))).go();
    final removedUnsorted = await _dropEmptyUnsorted();
    return Deletion._(() async {
      if (item == null) return;
      if (removedUnsorted != null && await node(removedUnsorted.id) == null) {
        await _db.into(_db.nodes).insert(removedUnsorted);
      }
      if (await node(item.nodeId) == null) {
        throw StateError('La branche de la connaissance a été supprimée.');
      }
      if (await this.item(item.id) != null) {
        throw StateError(
          'La connaissance est déjà revenue (sauvegarde restaurée ?).',
        );
      }
      // Sans sa place sur le tableau : une autre carte a pu la prendre ; la
      // mise en page automatique la replace.
      await _db
          .into(_db.items)
          .insert(
            item.copyWith(boardX: const Value(null), boardY: const Value(null)),
          );
      for (final log in logs) {
        await _db.into(_db.reviewLogs).insert(log);
      }
      // Seulement les liens vers des connaissances et contenus encore là, et
      // sans cycle (un autre lien a pu être ajouté entre-temps).
      final items = {for (final i in await _db.select(_db.items).get()) i.id};
      for (final edge in edges) {
        if (!items.contains(edge.itemId) || !items.contains(edge.requiresId)) {
          continue;
        }
        final graph = PrerequisiteGraph(await prerequisites());
        if (graph.wouldCreateCycle(edge.itemId, edge.requiresId)) continue;
        await _db.into(_db.prerequisites).insertOnConflictUpdate(edge);
      }
      await _insertLinks([for (final row in typed) _toLink2(row)]);
      // Ses références dans les leçons encore là.
      final lessonIds = {for (final l in await lessons()) l.id};
      for (final row in refs) {
        if (lessonIds.contains(row.lessonId)) {
          await _db.into(_db.lessonRefs).insertOnConflictUpdate(row);
        }
      }
      final documents = {
        for (final d in await _db.select(_db.documents).get()) d.id,
      };
      for (final anchor in anchors) {
        if (documents.contains(anchor.documentId)) {
          await _db.into(_db.anchors).insert(anchor);
        }
      }
      await (_db.update(_db.notes)
            ..where((n) => n.id.isIn(noteIds) & n.itemId.isNull()))
          .write(NotesCompanion(itemId: Value(id)));
    });
  });

  /// Défait une suppression ([deleteItem], [deleteAnchor],
  /// [removePrerequisite]). Lève une [StateError] (message en français) si
  /// ce dont elle dépend a disparu entre-temps (branche, connaissance,
  /// contenu…) ou si ce qu'elle remet est déjà revenu (sauvegarde
  /// restaurée).
  Future<void> undoDeletion(Deletion deletion) =>
      _db.transaction(deletion._undo);

  // --- Tableau -------------------------------------------------------------

  /// Nœuds et connaissances lus ensemble, à chaque changement de l'une ou
  /// l'autre table : un instantané cohérent (jamais les régions d'une
  /// écriture sans ses cartes), base de la mise en page du tableau.
  /// [generation] : nombre de modifications du tableau (gestes,
  /// annulations) déjà reflétées par l'instantané.
  Stream<BoardSnapshot> watchBoard() => _db
      // Requête propre à ce flux : drift partage les flux de même SQL, et
      // celui-ci ne doit suivre que ses tables.
      .customSelect('SELECT 1 AS board', readsFrom: {_db.nodes, _db.items})
      .watch()
      .asyncMap(
        (_) => _db.transaction(
          () async => (
            nodes: await allNodes(),
            items: await allItems(),
            generation: _boardEdits,
          ),
        ),
      );

  /// Enregistre, en une transaction, des régions de nœuds et des positions
  /// de cartes (unités du tableau). Les identifiants inconnus sont ignorés.
  ///
  /// [ifGeneration] : géométrie calculée sur l'instantané de cette
  /// génération (mise en page automatique) ; si une modification du tableau
  /// est passée depuis, rien n'est écrit (renvoie faux) : l'instantané
  /// suivant sera remis en page.
  Future<bool> saveBoardGeometry({
    Map<String, BoardRect> regions = const {},
    Map<String, BoardPoint> cards = const {},
    int? ifGeneration,
  }) => _db.transaction(() async {
    if (ifGeneration != null && ifGeneration != _boardEdits) return false;
    for (final MapEntry(key: id, value: r) in regions.entries) {
      await (_db.update(_db.nodes)..where((n) => n.id.equals(id))).write(
        NodesCompanion(
          boardX: Value(r.x),
          boardY: Value(r.y),
          boardWidth: Value(r.width),
          boardHeight: Value(r.height),
        ),
      );
    }
    for (final MapEntry(key: id, value: p) in cards.entries) {
      await (_db.update(_db.items)..where((i) => i.id.equals(id))).write(
        ItemsCompanion(boardX: Value(p.x), boardY: Value(p.y)),
      );
    }
    return true;
  });

  /// Applique une modification du tableau (geste d'édition) en une
  /// transaction : géométrie, et changement de nœud d'une carte ou de
  /// parent d'une région (historique et état de révision intacts ; les
  /// frères quittés sont renumérotés). « Non classées » est créé au besoin,
  /// et supprimé quand une carte le vide. Renvoie de quoi tout remettre
  /// comme avant ; seule la dernière modification peut être annulée.
  Future<BoardUndo> applyBoardEdit(BoardEdit edit) => _db.transaction(() async {
    const unsorted = KnowledgeNode.unsortedId;
    final move = edit.itemMove;
    final reparent = edit.nodeMove;
    final movedItem = move == null ? null : await item(move.itemId);
    if (move != null && movedItem == null) {
      throw StateError(_vanished);
    }
    final movedNode = reparent == null ? null : await node(reparent.nodeId);
    if (reparent != null && movedNode == null) {
      throw StateError(_vanished);
    }
    if (reparent != null) {
      _checkParent(reparent.parentId);
      if (reparent.nodeId == unsorted && reparent.parentId != null) {
        throw ArgumentError(_unsortedStaysTree);
      }
    }
    // Tout ce que le geste déplace existe encore (rien n'a été supprimé
    // depuis le début du geste).
    final knownNodes = {
      for (final r in await (_db.select(
        _db.nodes,
      )..where((n) => n.id.isIn(edit.regions.keys))).get())
        r.id,
    };
    final cardIds = {...edit.cards.keys, ...edit.clearedCards};
    final knownItems = {
      for (final r in await (_db.select(
        _db.items,
      )..where((i) => i.id.isIn(cardIds))).get())
        r.id,
    };
    if (knownNodes.length != edit.regions.length ||
        knownItems.length != cardIds.length ||
        (reparent?.parentId != null &&
            await node(reparent!.parentId!) == null)) {
      throw StateError(_vanished);
    }
    // Lignes touchées, frères quittés compris (renumérotés).
    final nodeIds = {
      ...edit.regions.keys,
      ?reparent?.nodeId,
      if (movedNode != null)
        for (final n in await _siblings(movedNode.parentId)) n.id,
    };
    final itemIds = {
      ...edit.cards.keys,
      ...edit.clearedCards,
      ?move?.itemId,
      if (movedItem != null)
        for (final i in await _itemsQuery(nodeId: movedItem.nodeId).get()) i.id,
    };
    Future<List<NodeRow>> nodeRows() =>
        (_db.select(_db.nodes)..where((n) => n.id.isIn(nodeIds))).get();
    Future<List<ItemRow>> itemRows() =>
        (_db.select(_db.items)..where((i) => i.id.isIn(itemIds))).get();
    final nodesBefore = await nodeRows();
    final itemsBefore = await itemRows();
    var createdUnsorted = false;
    NodeRow? removedUnsorted;

    if (move != null) {
      if (move.nodeId == unsorted) createdUnsorted = await _ensureUnsorted();
      if (await node(move.nodeId) == null) {
        throw StateError(_vanished);
      }
      if (move.nodeId != movedItem!.nodeId) {
        await (_db.update(
          _db.items,
        )..where((i) => i.id.equals(move.itemId))).write(
          ItemsCompanion(
            nodeId: Value(move.nodeId),
            sortIndex: Value(await _nextItemIndex(move.nodeId)),
            updatedAt: Value(_now()),
          ),
        );
        await _renumberItems([
          for (final i in await _itemsQuery(nodeId: movedItem.nodeId).get())
            i.id,
        ]);
      }
    }
    if (reparent != null && reparent.parentId != movedNode!.parentId) {
      for (String? cursor = reparent.parentId; cursor != null;) {
        if (cursor == reparent.nodeId) {
          throw ArgumentError(
            'Un nœud ne peut pas devenir son propre descendant.',
          );
        }
        cursor = (await node(cursor))?.parentId;
      }
      final siblings = (await _siblings(
        reparent.parentId,
      )).where((n) => n.id != reparent.nodeId);
      await (_db.update(
        _db.nodes,
      )..where((n) => n.id.equals(reparent.nodeId))).write(
        NodesCompanion(
          parentId: Value(reparent.parentId),
          sortIndex: Value(siblings.length),
        ),
      );
      await _renumber([
        for (final n in await _siblings(movedNode.parentId)) n.id,
      ]);
    }
    await saveBoardGeometry(regions: edit.regions, cards: edit.cards);
    if (edit.clearedCards.isNotEmpty) {
      await (_db.update(
        _db.items,
      )..where((i) => i.id.isIn(edit.clearedCards))).write(
        const ItemsCompanion(boardX: Value(null), boardY: Value(null)),
      );
    }
    // « Non classées » vidée par ce geste : retirée.
    removedUnsorted = await _dropEmptyUnsorted();
    final nodesAfter = {for (final r in await nodeRows()) r.id: r};
    final itemsAfter = {for (final r in await itemRows()) r.id: r};
    final generation = ++_boardEdits;

    return BoardUndo._(generation, () async {
      if (generation != _boardEdits) {
        throw StateError(
          'Seul le dernier déplacement du tableau peut être annulé.',
        );
      }
      // Rien de ce qu'on remet ne doit avoir changé depuis (la mise en page
      // automatique a seulement pu placer ce qui était sans place).
      bool same(double? after, double? now) => after == null || after == now;
      for (final row in await nodeRows()) {
        final after = nodesAfter[row.id];
        if (after == null) continue;
        if (row.parentId != after.parentId ||
            !same(after.boardX, row.boardX) ||
            !same(after.boardY, row.boardY) ||
            !same(after.boardWidth, row.boardWidth) ||
            !same(after.boardHeight, row.boardHeight)) {
          throw StateError(_changedSince);
        }
      }
      for (final row in await itemRows()) {
        final after = itemsAfter[row.id];
        if (after == null) continue;
        if (row.nodeId != after.nodeId ||
            !same(after.boardX, row.boardX) ||
            !same(after.boardY, row.boardY)) {
          throw StateError(_changedSince);
        }
      }
      // Hiérarchie rétablie sans cycle.
      final parents = {for (final n in await allNodes()) n.id: n.parentId};
      final removed = removedUnsorted;
      if (removed != null) parents[removed.id] = removed.parentId;
      for (final row in nodesBefore) {
        if (parents.containsKey(row.id) &&
            (row.parentId == null || parents.containsKey(row.parentId))) {
          parents[row.id] = row.parentId;
        }
      }
      for (final id in parents.keys) {
        final seen = <String>{};
        for (String? c = id; c != null; c = parents[c]) {
          if (!seen.add(c)) throw StateError(_changedSince);
        }
      }

      if (removed != null && await node(unsorted) == null) {
        await _db.into(_db.nodes).insert(removed);
      }
      for (final row in nodesBefore) {
        final parentGone =
            row.parentId != null && await node(row.parentId!) == null;
        await (_db.update(_db.nodes)..where((n) => n.id.equals(row.id))).write(
          NodesCompanion(
            parentId: parentGone ? const Value.absent() : Value(row.parentId),
            sortIndex: Value(row.sortIndex),
            boardX: Value(row.boardX),
            boardY: Value(row.boardY),
            boardWidth: Value(row.boardWidth),
            boardHeight: Value(row.boardHeight),
          ),
        );
      }
      for (final row in itemsBefore) {
        final nodeGone = await node(row.nodeId) == null;
        await (_db.update(_db.items)..where((i) => i.id.equals(row.id))).write(
          ItemsCompanion(
            nodeId: nodeGone ? const Value.absent() : Value(row.nodeId),
            sortIndex: Value(row.sortIndex),
            boardX: Value(row.boardX),
            boardY: Value(row.boardY),
          ),
        );
      }
      if (createdUnsorted) await _dropEmptyUnsorted();
      _boardEdits++;
    });
  });

  static const _vanished = 'Ce que vous déplaciez a été supprimé entre-temps.';
  static const _unsortedStaysTree =
      '« Non classées » reste un arbre et n\'accueille que des cartes.';

  /// Crée « Non classées » s'il n'existe pas ; vrai s'il vient d'être créé.
  Future<bool> _ensureUnsorted() async {
    const unsorted = KnowledgeNode.unsortedId;
    if (await node(unsorted) != null) return false;
    await _db
        .into(_db.nodes)
        .insert(
          NodeRow(
            id: unsorted,
            title: KnowledgeNode.unsortedTitle,
            sortIndex: (await _siblings(null)).length,
            origin: NodeOrigin.user,
            createdAt: _now(),
          ),
        );
    return true;
  }

  // --- Écriture libre du tableau, connaissances écrites --------------------

  /// Écriture libre du tableau principal, ou du tableau de la leçon
  /// [lessonId].
  Stream<List<BoardStroke>> watchBoardStrokes({String? lessonId}) =>
      _strokesQuery(lessonId).watch().map(_toStrokes);

  /// Écriture du tableau principal, ou de la leçon [lessonId] ; [all] :
  /// de tous les tableaux.
  Future<List<BoardStroke>> boardStrokes({
    String? lessonId,
    bool all = false,
  }) async => _toStrokes(
    await (all
            ? (_db.select(_db.boardStrokes)
                ..orderBy([(b) => OrderingTerm.asc(b.createdAt)]))
            : _strokesQuery(lessonId))
        .get(),
  );

  SimpleSelectStatement<$BoardStrokesTable, BoardStrokeRow> _strokesQuery(
    String? lessonId,
  ) => _db.select(_db.boardStrokes)
    ..where(
      (b) =>
          lessonId == null ? b.lessonId.isNull() : b.lessonId.equals(lessonId),
    )
    ..orderBy([(b) => OrderingTerm.asc(b.createdAt)]);

  /// Ajoute un trait donné en coordonnées du tableau (même très étendu :
  /// écrit de loin). Un trait illisible ensuite (point non fini, épaisseur
  /// ou pression hors bornes) est refusé ([ArgumentError]).
  /// [lessonId] : sur le tableau de cette leçon.
  Future<BoardStroke> addBoardStroke(
    InkStroke absolute, {
    String? lessonId,
  }) async {
    if (!InkDrawing.isValidStroke(absolute)) {
      throw ArgumentError('Trait du tableau illisible.');
    }
    final stroke = BoardStroke.fromAbsolute(
      newId(),
      absolute,
      _now(),
      lessonId: lessonId,
    );
    await _db.into(_db.boardStrokes).insert(_strokeRow(stroke));
    return stroke;
  }

  /// Efface des traits du tableau (gomme) ; renvoie de quoi les remettre.
  Future<Deletion> deleteBoardStrokes(Iterable<String> ids) => _db.transaction(
    () async {
      final rows = await (_db.select(
        _db.boardStrokes,
      )..where((b) => b.id.isIn(ids))).get();
      await (_db.delete(_db.boardStrokes)..where((b) => b.id.isIn(ids))).go();
      return Deletion._(() async {
        // Un trait d'une leçon supprimée entre-temps ne revient pas.
        final lessons = {for (final l in await this.lessons()) l.id};
        final kept = [
          for (final row in rows)
            if (row.lessonId == null || lessons.contains(row.lessonId)) row,
        ];
        if (kept.isEmpty && rows.isNotEmpty) {
          throw StateError('Écriture non rétablie : sa leçon a été supprimée.');
        }
        for (final row in kept) {
          await _db.into(_db.boardStrokes).insertOnConflictUpdate(row);
        }
      });
    },
  );

  /// Traits lisibles (une ligne illisible est ignorée, pas perdue).
  static List<BoardStroke> _toStrokes(List<BoardStrokeRow> rows) => [
    for (final row in rows) ?_toStroke(row),
  ];

  static BoardStroke? _toStroke(BoardStrokeRow row) {
    try {
      final ink = InkDrawing.fromJson(
        (jsonDecode(row.ink) as Map).cast<String, Object?>(),
        extent: InkExtent.board,
      );
      if (ink.strokes.length != 1) return null;
      return BoardStroke(
        id: row.id,
        origin: BoardPoint(row.x, row.y),
        stroke: ink.strokes.single,
        createdAt: row.createdAt.toUtc(),
        lessonId: row.lessonId,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static BoardStrokeRow _strokeRow(BoardStroke b) => BoardStrokeRow(
    id: b.id,
    x: b.origin.x,
    y: b.origin.y,
    ink: jsonEncode(InkDrawing([b.stroke]).toJson()),
    createdAt: b.createdAt.toUtc(),
    lessonId: b.lessonId,
  );

  /// Crée une connaissance dont la partie écrite est [body] et / ou [ink]
  /// (une note qui en est le verso), en une transaction.
  ///
  /// - [nodeId] : son nœud ; « Non classées » est créé au besoin.
  /// - [title] facultatif : à défaut, la première ligne du texte, ou
  ///   « Connaissance manuscrite ».
  /// - [placement] : place sur le tableau (`cards[BoardEditor.newCardId]`)
  ///   et régions agrandies ou poussées (voir `BoardEditor.placeNewCard`) ;
  ///   sans placement, la mise en page automatique la place.
  /// - [annex] : zone d'un PDF ou extrait d'une vidéo, rattaché comme recto.
  /// - [consumedStrokes] : traits du tableau devenus cette connaissance,
  ///   retirés de l'écriture libre.
  /// - [lessonRef] : écrite sur un tableau de leçon, la connaissance y est
  ///   aussi référencée, à cet endroit (sa place officielle reste sa
  ///   région).
  Future<KnowledgeItem> createWrittenItem({
    required String nodeId,
    required ItemKind kind,
    String? title,
    String body = '',
    InkDrawing? ink,
    BoardEdit? placement,
    BoardSize? boardSize,
    ItemAnnex? annex,
    Iterable<String> consumedStrokes = const [],
    ({String lessonId, BoardPoint at})? lessonRef,
  }) => _db.transaction(() async {
    if (lessonRef != null && await lesson(lessonRef.lessonId) == null) {
      throw StateError(_vanished);
    }
    if (nodeId == KnowledgeNode.unsortedId) await _ensureUnsorted();
    if (await node(nodeId) == null) throw StateError(_vanished);
    final now = _now();
    final headline = noteHeadline(body);
    final name = (title ?? '').trim().isNotEmpty
        ? title!.trim()
        : headline.isNotEmpty
        ? (headline.length > 80 ? '${headline.substring(0, 79)}…' : headline)
        : 'Connaissance manuscrite';
    final item = KnowledgeItem(
      id: newId(),
      nodeId: nodeId,
      kind: kind,
      title: name,
      sortIndex: await _nextItemIndex(nodeId),
      createdAt: now,
      updatedAt: now,
      boardPosition: placement?.cards[BoardEditor.newCardId],
      boardSize: boardSize,
    );
    await _db.into(_db.items).insert(_itemCompanion(item));
    await createNote(
      body: body,
      ink: ink == null || ink.isEmpty ? null : ink,
      itemId: item.id,
    );
    if (annex != null && await document(annex.documentId) != null) {
      await addAnchor(
        itemId: item.id,
        documentId: annex.documentId,
        role: AnchorRole.source,
        page: annex.page,
        startMs: annex.startMs,
        endMs: annex.endMs,
        region: annex.region,
        snapshot: annex.snapshot,
      );
    }
    if (placement != null) {
      await saveBoardGeometry(
        regions: placement.regions,
        cards: {
          for (final MapEntry(:key, :value) in placement.cards.entries)
            if (key != BoardEditor.newCardId) key: value,
        },
      );
      _boardEdits++;
    }
    final consumed = consumedStrokes.toList();
    if (consumed.isNotEmpty) {
      await (_db.delete(
        _db.boardStrokes,
      )..where((b) => b.id.isIn(consumed))).go();
    }
    if (lessonRef != null) {
      await addLessonRefs(lessonRef.lessonId, [item.id], at: lessonRef.at);
    }
    return item;
  });

  /// Ajoute un trait (coordonnées d'une page de note) à la partie écrite
  /// de la connaissance [itemId] : sa plus ancienne note-verso écrite à la
  /// main, sinon une nouvelle note (une note tapée au clavier ne devient
  /// jamais mixte). Renvoie la note et de quoi annuler : seul ce trait est
  /// retiré (ce qui a été écrit depuis, dans les notes, reste), et la note
  /// créée pour lui part si elle ne contient rien d'autre.
  Future<({Note note, Deletion undo})> appendItemInk(
    String itemId,
    InkStroke stroke,
  ) => _db.transaction(() async {
    if (await item(itemId) == null) throw StateError(_vanished);
    if (!fitsNotePage(stroke)) throw ArgumentError('Trait illisible.');
    final versos = [
      for (final n in await notes(itemId: itemId))
        if (!n.isReviewAttempt && !(n.ink?.isEmpty ?? true)) n,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final target = versos.firstOrNull;
    final Note written;
    final int index;
    if (target == null) {
      written = await createNote(itemId: itemId, ink: InkDrawing([stroke]));
      index = 0;
    } else {
      index = target.ink!.strokes.length;
      await updateNote(target.id, ink: target.ink!.add(stroke));
      written = (await note(target.id))!;
    }
    // Le trait tel qu'il est enregistré (coordonnées arrondies).
    final saved = written.ink!.strokes[index];
    return (
      note: written,
      undo: Deletion._(() => _removeItemInk(written.id, saved, index)),
    );
  });

  /// Retire le trait [stroke] de la note [noteId] : à l'indice [index] s'il
  /// y est encore, sinon son dernier exemplaire ; rien s'il a été effacé.
  /// Une note ne contenant plus rien (créée pour ce trait) est retirée.
  Future<void> _removeItemInk(String noteId, InkStroke stroke, int index) =>
      _db.transaction(() async {
        final current = await note(noteId);
        if (current == null) throw StateError('La note a été supprimée.');
        final strokes = [...?current.ink?.strokes];
        final at = index < strokes.length && strokes[index] == stroke
            ? index
            : strokes.lastIndexOf(stroke);
        if (at < 0) return;
        strokes.removeAt(at);
        if (strokes.isEmpty && current.body.trim().isEmpty) {
          await (_db.delete(_db.notes)..where((n) => n.id.equals(noteId))).go();
          return;
        }
        await updateNote(noteId, ink: InkDrawing(strokes));
      });

  /// Refuse « Non classées » comme parent d'un nœud.
  static void _checkParent(String? parentId) {
    if (parentId == KnowledgeNode.unsortedId) {
      throw ArgumentError(_unsortedStaysTree);
    }
  }

  /// Retire « Non classées » s'il est vide ; renvoie la ligne retirée
  /// (pour une annulation), `null` sinon. Appelé par tout ce qui peut
  /// en faire sortir la dernière carte.
  Future<NodeRow?> _dropEmptyUnsorted() async {
    const unsorted = KnowledgeNode.unsortedId;
    final row = await (_db.select(
      _db.nodes,
    )..where((n) => n.id.equals(unsorted))).getSingleOrNull();
    if (row == null) return null;
    final empty =
        (await _itemsQuery(nodeId: unsorted).get()).isEmpty &&
        (await _siblings(unsorted)).isEmpty;
    if (!empty) return null;
    await (_db.delete(_db.nodes)..where((n) => n.id.equals(unsorted))).go();
    await _renumber([for (final n in await _siblings(null)) n.id]);
    return row;
  }

  static const _changedSince =
      'Le tableau a changé depuis ce déplacement : impossible de l\'annuler.';

  /// Nombre de modifications du tableau appliquées ou annulées : seule la
  /// dernière garde une annulation valable.
  var _boardEdits = 0;

  /// Défait une modification du tableau ([applyBoardEdit]). Lève une
  /// [StateError] (message en français) si ce n'est plus la dernière, si
  /// ce qu'elle a touché a changé depuis, ou si la hiérarchie rétablie
  /// aurait un cycle : rien n'est alors modifié.
  Future<void> undoBoardEdit(BoardUndo undo) => _db.transaction(undo._undo);

  /// Efface la géométrie d'un nœud, de sa descendance et de leurs cartes.
  Future<void> _clearBranchGeometry(String nodeId) async {
    final all = await allNodes();
    final branch = <String>[nodeId];
    for (var i = 0; i < branch.length; i++) {
      branch.addAll(all.where((n) => n.parentId == branch[i]).map((n) => n.id));
    }
    await (_db.update(_db.nodes)..where((n) => n.id.isIn(branch))).write(
      const NodesCompanion(
        boardX: Value(null),
        boardY: Value(null),
        boardWidth: Value(null),
        boardHeight: Value(null),
      ),
    );
    await (_db.update(_db.items)..where((i) => i.nodeId.isIn(branch))).write(
      const ItemsCompanion(boardX: Value(null), boardY: Value(null)),
    );
  }

  /// Vue du tableau retenue : zoom et décalage (`null` : tout cadrer).
  Future<({double scale, double dx, double dy})?> boardViewport() async {
    final v = await _setting(_boardViewportKey);
    if (v is! List || v.length != 3 || v.any((x) => x is! num)) return null;
    final [scale, dx, dy] = [for (final x in v) (x as num).toDouble()];
    return scale > 0 ? (scale: scale, dx: dx, dy: dy) : null;
  }

  Future<void> setBoardViewport(({double scale, double dx, double dy})? view) =>
      view == null
      ? _deleteSetting(_boardViewportKey)
      : _putSetting(_boardViewportKey, [view.scale, view.dx, view.dy]);

  // --- Révisions -----------------------------------------------------------

  /// Enregistre une révision : ajoute la trace et met à jour l'état de la
  /// connaissance, de façon atomique.
  Future<void> applyReview(String itemId, ReviewRecord record) =>
      _db.transaction(() async {
        final current = await item(itemId);
        if (current == null) {
          throw ArgumentError.value(itemId, 'itemId', 'inconnu');
        }
        if (current.scheduling != record.before) {
          throw StaleReviewException(itemId);
        }
        await _insertReview(itemId, record);
        await (_db.update(_db.items)..where((i) => i.id.equals(itemId))).write(
          _schedulingCompanion(record.after),
        );
      });

  /// Historique d'une connaissance, du plus ancien au plus récent.
  Future<List<ReviewRecord>> history(String itemId) async {
    final rows =
        await (_db.select(_db.reviewLogs)
              ..where((r) => r.itemId.equals(itemId))
              ..orderBy([(r) => OrderingTerm.asc(r.reviewedAt)]))
            .get();
    return rows.map(_toRecord).toList();
  }

  // --- Réglages ------------------------------------------------------------

  static const _schedulerKey = 'scheduler';

  Future<SchedulerSettings> schedulerSettings() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_schedulerKey))).getSingleOrNull();
    if (row == null) return const SchedulerSettings();
    try {
      return SchedulerSettings.fromJson(
        jsonDecode(row.value) as Map<String, Object?>,
      );
    } catch (_) {
      // Valeur illisible ou hors bornes : l'application doit démarrer.
      return const SchedulerSettings();
    }
  }

  Future<void> saveSchedulerSettings(SchedulerSettings settings) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingRow(key: _schedulerKey, value: jsonEncode(settings.toJson())),
      );

  static const _lastNodeKey = 'lastNode';

  /// Dernière branche choisie pour créer une connaissance, si elle existe
  /// encore.
  Future<KnowledgeNode?> lastNode() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_lastNodeKey))).getSingleOrNull();
    if (row == null) return null;
    final id = jsonDecode(row.value);
    return id is String ? node(id) : null;
  }

  Future<void> setLastNode(String nodeId) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingRow(key: _lastNodeKey, value: jsonEncode(nodeId)),
      );

  static const _reviewScopeKey = 'reviewScope';

  /// Nœuds auxquels les révisions sont restreintes (vide : tout le verger).
  Stream<Set<String>> watchReviewScope() =>
      (_db.select(_db.settings)..where((s) => s.key.equals(_reviewScopeKey)))
          .watchSingleOrNull()
          .map((row) {
            if (row == null) return const <String>{};
            final ids = jsonDecode(row.value);
            return ids is List ? ids.whereType<String>().toSet() : const {};
          });

  Future<void> setReviewScope(Set<String> nodeIds) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingRow(key: _reviewScopeKey, value: jsonEncode(nodeIds.toList())),
      );

  static const _strictKey = 'strictPrerequisites';

  /// Déblocage progressif : une nouvelle connaissance n'est proposée qu'une
  /// fois tous ses prérequis vus (activé par défaut).
  Stream<bool> watchStrictPrerequisites() =>
      (_db.select(_db.settings)..where((s) => s.key.equals(_strictKey)))
          .watchSingleOrNull()
          .map((row) => row == null || jsonDecode(row.value) != false);

  Future<bool> strictPrerequisites() => watchStrictPrerequisites().first;

  Future<void> setStrictPrerequisites(bool strict) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingRow(key: _strictKey, value: jsonEncode(strict)),
      );

  // --- Reprise au lancement -------------------------------------------------

  static const _homeTabKey = 'homeTab';
  static const _treeSelectionKey = 'treeSelection';
  static const _openPagesKey = 'openPages';
  static const _boardViewportKey = 'boardViewport';

  Future<Object?> _setting(String key) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    if (row == null) return null;
    try {
      return jsonDecode(row.value);
    } on FormatException {
      return null;
    }
  }

  Future<void> _putSetting(String key, Object? value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingRow(key: key, value: jsonEncode(value)));

  Future<void> _deleteSetting(String key) =>
      (_db.delete(_db.settings)..where((s) => s.key.equals(key))).go();

  /// Onglet de la navigation principale choisi en dernier (0 : Verger).
  Future<int> homeTab() async {
    final tab = await _setting(_homeTabKey);
    return tab is int && tab >= 0 ? tab : 0;
  }

  Future<void> setHomeTab(int tab) => _putSetting(_homeTabKey, tab);

  /// Nœud affiché en dernier dans l'onglet « Arbres » (grand écran).
  Future<String?> treeSelection() async {
    final id = await _setting(_treeSelectionKey);
    return id is String ? id : null;
  }

  /// [nodeId] `null` : aucun nœud retenu.
  Future<void> setTreeSelection(String? nodeId) => nodeId == null
      ? _deleteSetting(_treeSelectionKey)
      : _putSetting(_treeSelectionKey, nodeId);

  /// Pages de contenu ouvertes, de la plus ancienne (au-dessus de l'accueil)
  /// à celle du dessus, à rouvrir au lancement.
  /// Les entrées illisibles sont écartées et oubliées.
  Future<List<OpenPage>> openPages() async {
    final raw = await _setting(_openPagesKey);
    final entries = raw is List ? raw : const [];
    final pages = [for (final p in entries) ?OpenPage.fromJson(p)];
    if (pages.length != entries.length || (raw != null && raw is! List)) {
      await setOpenPages(pages);
    }
    return pages;
  }

  Future<void> setOpenPages(List<OpenPage> pages) async {
    if (pages.isEmpty) {
      await _deleteSetting(_openPagesKey);
    } else {
      await _putSetting(_openPagesKey, [for (final p in pages) p.toJson()]);
    }
  }

  /// Vrai si le fichier du PDF [documentId] est sur cet appareil (sans le
  /// lire).
  Future<bool> hasDocumentFile(String documentId) async {
    final query = _db.selectOnly(_db.documentFiles)
      ..addColumns([_db.documentFiles.documentId])
      ..where(_db.documentFiles.documentId.equals(documentId));
    return await query.getSingleOrNull() != null;
  }

  // --- Documents PDF -------------------------------------------------------

  Future<List<SourceDocument>> allDocuments() async =>
      (await _documentsQuery().get()).map(_toDocument).toList();

  Stream<List<SourceDocument>> watchDocuments() =>
      _documentsQuery().watch().map((rows) => rows.map(_toDocument).toList());

  /// État du fichier d'un document, suivi sans charger le PDF : change à
  /// chaque mise à jour (empreinte) et quand le fichier est joint ou retiré.
  /// `null` si le document n'existe pas.
  Stream<({String contentHash, bool hasFile})?> watchDocumentFile(
    String id,
  ) => _db
      .customSelect(
        'SELECT d.content_hash AS hash, EXISTS (SELECT 1 FROM document_files f '
        'WHERE f.document_id = d.id) AS has_file '
        'FROM documents d WHERE d.id = ?',
        variables: [Variable.withString(id)],
        readsFrom: {_db.documents, _db.documentFiles},
      )
      .watchSingleOrNull()
      .map(
        (row) => row == null
            ? null
            : (
                contentHash: row.read<String>('hash'),
                hasFile: row.read<bool>('has_file'),
              ),
      )
      .distinct();

  Future<SourceDocument?> document(String id) async {
    final row = await (_db.select(
      _db.documents,
    )..where((d) => d.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toDocument(row);
  }

  /// Contenu du PDF, ou `null` s'il n'est pas sur cet appareil (sauvegarde
  /// restaurée ailleurs, par exemple).
  Future<Uint8List?> documentBytes(String id) async {
    final row = await (_db.select(
      _db.documentFiles,
    )..where((f) => f.documentId.equals(id))).getSingleOrNull();
    return row?.bytes;
  }

  /// Joint le fichier d'un PDF connu par ses seules empreintes (paquet
  /// importé sans le PDF, sauvegarde restaurée ailleurs). Sans effet si le
  /// fichier est déjà là ; renvoie `true` s'il a été ajouté.
  Future<bool> attachDocumentFile(String id, Uint8List bytes) =>
      _db.transaction(() async {
        if (await documentBytes(id) != null) return false;
        await _db
            .into(_db.documentFiles)
            .insert(DocumentFileRow(documentId: id, bytes: bytes));
        return true;
      });

  /// Ajoute un PDF à la bibliothèque. [fingerprints] : une empreinte par page.
  /// Le contenu est rattaché aux nœuds [nodeIds].
  Future<SourceDocument> importDocument({
    required String title,
    required Uint8List bytes,
    required String contentHash,
    required List<Uint8List> fingerprints,
    String? url,
    Iterable<String> nodeIds = const [],
  }) => _db.transaction(() async {
    final row = DocumentRow(
      id: newId(),
      title: title.trim(),
      kind: ResourceKind.pdf,
      url: _blankToNull(url),
      pageCount: fingerprints.length,
      contentHash: contentHash,
      importedAt: _now(),
      version: 1,
      fingerprints: _packFingerprints(fingerprints),
      newPages: '[]',
      lastPage: 1,
    );
    await _db.into(_db.documents).insert(row);
    await _db
        .into(_db.documentFiles)
        .insert(DocumentFileRow(documentId: row.id, bytes: bytes));
    for (final nodeId in nodeIds) {
      await linkResource(row.id, nodeId);
    }
    return _toDocument(row);
  });

  /// Ajoute une vidéo en ligne ([videoId] : identifiant YouTube), rattachée
  /// aux nœuds [nodeIds].
  Future<SourceDocument> addVideo({
    required String title,
    required String url,
    required String videoId,
    Iterable<String> nodeIds = const [],
  }) => _db.transaction(() async {
    final row = DocumentRow(
      id: newId(),
      title: title.trim(),
      kind: ResourceKind.video,
      url: url.trim(),
      pageCount: 0,
      contentHash: videoId,
      importedAt: _now(),
      version: 1,
      fingerprints: Uint8List(0),
      newPages: '[]',
      lastPage: 1,
    );
    await _db.into(_db.documents).insert(row);
    for (final nodeId in nodeIds) {
      await linkResource(row.id, nodeId);
    }
    return _toDocument(row);
  });

  // --- Rattachement des contenus aux nœuds ----------------------------------

  Future<void> linkResource(String documentId, String nodeId) => _db
      .into(_db.resourceLinks)
      .insertOnConflictUpdate(
        ResourceLinkRow(documentId: documentId, nodeId: nodeId),
      );

  Future<void> unlinkResource(String documentId, String nodeId) =>
      (_db.delete(_db.resourceLinks)..where(
            (l) => l.documentId.equals(documentId) & l.nodeId.equals(nodeId),
          ))
          .go();

  Future<List<ResourceLink>> resourceLinks() async =>
      (await _db.select(_db.resourceLinks).get()).map(_toLink).toList();

  Stream<List<ResourceLink>> watchResourceLinks() => _db
      .select(_db.resourceLinks)
      .watch()
      .map((rows) => rows.map(_toLink).toList());

  static ResourceLink _toLink(ResourceLinkRow row) =>
      (documentId: row.documentId, nodeId: row.nodeId);

  // --- Tableaux de leçon -----------------------------------------------------

  Future<List<Lesson>> lessons() async =>
      (await _lessonsQuery().get()).map(_toLesson).toList();

  Stream<List<Lesson>> watchLessons() =>
      _lessonsQuery().watch().map((rows) => rows.map(_toLesson).toList());

  SimpleSelectStatement<$LessonsTable, LessonRow> _lessonsQuery() =>
      _db.select(_db.lessons)..orderBy([
        (l) => OrderingTerm.asc(l.sortIndex),
        (l) => OrderingTerm.asc(l.createdAt),
      ]);

  Future<Lesson?> lesson(String id) async {
    final row = await (_db.select(
      _db.lessons,
    )..where((l) => l.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toLesson(row);
  }

  /// Crée un tableau de leçon, après les autres.
  Future<Lesson> createLesson(String title, {String? description}) =>
      _db.transaction(() async {
        final lesson = Lesson(
          id: newId(),
          title: title.trim(),
          description: _blankToNull(description),
          sortIndex: (await _db.select(_db.lessons).get()).length,
          createdAt: _now(),
        );
        await _db.into(_db.lessons).insert(_lessonRow(lesson));
        return lesson;
      });

  Future<void> renameLesson(String id, String title) =>
      (_db.update(_db.lessons)..where((l) => l.id.equals(id))).write(
        LessonsCompanion(title: Value(title.trim())),
      );

  Future<void> setLessonDescription(String id, String? description) =>
      (_db.update(_db.lessons)..where((l) => l.id.equals(id))).write(
        LessonsCompanion(description: Value(_blankToNull(description))),
      );

  /// Supprime un tableau de leçon avec ses références et son écriture (les
  /// cartes, elles, restent) ; l'annulation remet tout.
  Future<Deletion> deleteLesson(String id) => _db.transaction(() async {
    final row = await (_db.select(
      _db.lessons,
    )..where((l) => l.id.equals(id))).getSingleOrNull();
    final refs = await (_db.select(
      _db.lessonRefs,
    )..where((r) => r.lessonId.equals(id))).get();
    final strokes = await (_db.select(
      _db.boardStrokes,
    )..where((b) => b.lessonId.equals(id))).get();
    await (_db.delete(_db.lessons)..where((l) => l.id.equals(id))).go();
    return Deletion._(() async {
      if (row == null) return;
      if (await lesson(id) != null) {
        throw StateError('Cette leçon est déjà revenue.');
      }
      await _db.into(_db.lessons).insert(row);
      for (final r in refs) {
        if (await item(r.itemId) != null) {
          await _db.into(_db.lessonRefs).insert(r);
        }
      }
      for (final b in strokes) {
        await _db.into(_db.boardStrokes).insertOnConflictUpdate(b);
      }
    });
  });

  /// Références du tableau de la leçon [lessonId].
  Future<List<LessonRef>> lessonRefs(String lessonId) async =>
      (await _refsQuery(lessonId).get()).map(_toRef).toList();

  Stream<List<LessonRef>> watchLessonRefs(String lessonId) =>
      _refsQuery(lessonId).watch().map((rows) => rows.map(_toRef).toList());

  SimpleSelectStatement<$LessonRefsTable, LessonRefRow> _refsQuery(
    String lessonId,
  ) => _db.select(_db.lessonRefs)..where((r) => r.lessonId.equals(lessonId));

  /// Leçons où figure la carte [itemId], à chaque changement.
  Stream<List<Lesson>> watchLessonsOf(String itemId) => _db
      .customSelect(
        'SELECT 1 AS lessons_of_item',
        readsFrom: {_db.lessons, _db.lessonRefs},
      )
      .watch()
      .asyncMap((_) => lessonsOf(itemId));

  Future<List<Lesson>> lessonsOf(String itemId) async {
    final ids = {
      for (final r in await (_db.select(
        _db.lessonRefs,
      )..where((r) => r.itemId.equals(itemId))).get())
        r.lessonId,
    };
    return [
      for (final l in await lessons())
        if (ids.contains(l.id)) l,
    ];
  }

  /// Pose des références aux cartes [itemIds] sur le tableau de la leçon
  /// (celles déjà présentes ne bougent pas) : en [at] (puis à côté), ou en
  /// rangées sous les références existantes. Renvoie les références
  /// ajoutées.
  Future<List<LessonRef>> addLessonRefs(
    String lessonId,
    Iterable<String> itemIds, {
    BoardPoint? at,
    BoardLayoutConfig config = const BoardLayoutConfig(),
  }) => _db.transaction(() async {
    if (await lesson(lessonId) == null) throw StateError(_vanished);
    final existing = await lessonRefs(lessonId);
    final present = {for (final r in existing) r.itemId};
    final items = <KnowledgeItem>[];
    for (final id in itemIds.toSet()) {
      if (present.contains(id)) continue;
      final it = await item(id);
      if (it != null) items.add(it);
    }
    if (items.isEmpty) return const <LessonRef>[];
    final sizes = {for (final i in await allItems()) i.id: i.boardSize};
    final taken = [
      for (final r in existing)
        BoardRect.at(
          r.position,
          sizes[r.itemId]?.width ?? config.cardWidth,
          sizes[r.itemId]?.height ?? config.cardHeight,
        ),
    ];
    // Jamais sur une référence existante, avec la vraie taille des cartes.
    final spots = placeLessonRefs(taken, [
      for (final it in items)
        it.boardSize ?? (width: config.cardWidth, height: config.cardHeight),
    ], at: at);
    final added = [
      for (final (k, it) in items.indexed)
        LessonRef(lessonId: lessonId, itemId: it.id, position: spots[k]),
    ];
    for (final r in added) {
      await _db.into(_db.lessonRefs).insert(_refRow(r));
    }
    return added;
  });

  /// Déplace une référence ; renvoie sa position d'avant (`null` si elle
  /// n'existe pas).
  Future<BoardPoint?> moveLessonRef(
    String lessonId,
    String itemId,
    BoardPoint position,
  ) => _db.transaction(() async {
    final row = await _refRow2(lessonId, itemId);
    if (row == null) return null;
    await (_db.update(_db.lessonRefs)
          ..where((r) => r.lessonId.equals(lessonId) & r.itemId.equals(itemId)))
        .write(LessonRefsCompanion(x: Value(position.x), y: Value(position.y)));
    return BoardPoint(row.x, row.y);
  });

  /// Annotation libre d'une référence (`null` ou vide : aucune).
  Future<void> setLessonRefNote(String lessonId, String itemId, String? note) =>
      (_db.update(_db.lessonRefs)..where(
            (r) => r.lessonId.equals(lessonId) & r.itemId.equals(itemId),
          ))
          .write(LessonRefsCompanion(note: Value(_blankToNull(note))));

  /// Retire une référence (la carte reste) ; l'annulation la remet.
  Future<Deletion> removeLessonRef(String lessonId, String itemId) =>
      _db.transaction(() async {
        final row = await _refRow2(lessonId, itemId);
        await (_db.delete(_db.lessonRefs)..where(
              (r) => r.lessonId.equals(lessonId) & r.itemId.equals(itemId),
            ))
            .go();
        return Deletion._(() async {
          if (row == null) return;
          if (await lesson(lessonId) == null || await item(itemId) == null) {
            throw StateError('La leçon ou la carte a été supprimée.');
          }
          await _db.into(_db.lessonRefs).insertOnConflictUpdate(row);
        });
      });

  Future<LessonRefRow?> _refRow2(String lessonId, String itemId) =>
      (_db.select(_db.lessonRefs)..where(
            (r) => r.lessonId.equals(lessonId) & r.itemId.equals(itemId),
          ))
          .getSingleOrNull();

  static Lesson _toLesson(LessonRow row) => Lesson(
    id: row.id,
    title: row.title,
    description: row.description,
    sortIndex: row.sortIndex,
    createdAt: row.createdAt.toUtc(),
  );

  static LessonRow _lessonRow(Lesson l) => LessonRow(
    id: l.id,
    title: l.title,
    description: l.description,
    sortIndex: l.sortIndex,
    createdAt: l.createdAt.toUtc(),
  );

  static LessonRef _toRef(LessonRefRow row) => LessonRef(
    lessonId: row.lessonId,
    itemId: row.itemId,
    position: BoardPoint(row.x, row.y),
    note: row.note,
  );

  static LessonRefRow _refRow(LessonRef r) => LessonRefRow(
    lessonId: r.lessonId,
    itemId: r.itemId,
    x: r.position.x,
    y: r.position.y,
    note: r.note,
  );

  // --- Liens typés et cartes modèles ---------------------------------------

  /// Fait de [itemId] une carte modèle, ou non. Les liens « cas de » vers
  /// une carte qui n'est plus un modèle sont retirés ([removed]) ;
  /// l'annulation remet l'indicateur et ces liens.
  Future<({int removed, Deletion undo})> setModel(
    String itemId,
    bool isModel,
  ) => _db.transaction(() async {
    final before = await item(itemId);
    await (_db.update(_db.items)..where((i) => i.id.equals(itemId))).write(
      ItemsCompanion(isModel: Value(isModel), updatedAt: Value(_now())),
    );
    final removed = await _dropOrphanCaseOf();
    return (
      removed: removed.length,
      undo: Deletion._(() async {
        if (before == null || await item(itemId) == null) {
          throw StateError('La connaissance a été supprimée.');
        }
        await (_db.update(_db.items)..where((i) => i.id.equals(itemId))).write(
          ItemsCompanion(isModel: Value(before.isModel)),
        );
        await _insertLinks([for (final row in removed) _toLink2(row)]);
      }),
    );
  });

  /// Retire les liens « cas de » dont la cible n'est pas (ou plus) une
  /// carte modèle ; renvoie les lignes retirées. Appelé par tout ce qui
  /// peut retirer l'indicateur (fiche, import d'un paquet, restauration).
  Future<List<ItemLinkRow>> _dropOrphanCaseOf() async {
    final models = _db.selectOnly(_db.items)
      ..addColumns([_db.items.id])
      ..where(_db.items.isModel.equals(true));
    final orphans =
        await (_db.select(_db.itemLinks)..where(
              (l) =>
                  l.type.equalsValue(ItemLinkType.caseOf) &
                  l.targetId.isNotInQuery(models),
            ))
            .get();
    for (final row in orphans) {
      await (_db.delete(_db.itemLinks)..where(
            (l) =>
                l.itemId.equals(row.itemId) &
                l.targetId.equals(row.targetId) &
                l.type.equalsValue(row.type),
          ))
          .go();
    }
    return orphans;
  }

  /// Tous les liens entre connaissances, prérequis compris.
  Future<List<ItemLink>> links() => _db.transaction(
    () async => [
      for (final p in await prerequisites())
        (fromId: p.itemId, toId: p.requiresId, type: ItemLinkType.prerequisite),
      ...await _typedLinks(),
    ],
  );

  /// [links], à chaque changement des prérequis ou des liens.
  Stream<List<ItemLink>> watchLinks() => _db
      .customSelect(
        'SELECT 1 AS links',
        readsFrom: {_db.prerequisites, _db.itemLinks},
      )
      .watch()
      .asyncMap((_) => links());

  Future<List<ItemLink>> _typedLinks() async =>
      (await _db.select(_db.itemLinks).get()).map(_toLink2).toList();

  static ItemLink _toLink2(ItemLinkRow row) =>
      (fromId: row.itemId, toId: row.targetId, type: row.type);

  /// Ajoute un lien (sans effet s'il existe déjà). Prérequis : refusé
  /// ([StateError]) s'il créerait un cycle ; « cas de » : la cible doit
  /// être une carte modèle ([ArgumentError]) ; jamais vers soi-même.
  Future<void> addLink(ItemLink link) => _db.transaction(() async {
    if (link.fromId == link.toId) {
      throw ArgumentError('Une connaissance ne se relie pas à elle-même.');
    }
    final to = await item(link.toId);
    if (await item(link.fromId) == null || to == null) {
      throw StateError('L\'une des deux connaissances a été supprimée.');
    }
    switch (link.type) {
      case ItemLinkType.prerequisite:
        await addPrerequisite(link.fromId, link.toId);
      case ItemLinkType.caseOf:
        if (!to.isModel) {
          throw ArgumentError(
            '« Cas de » : « ${to.title} » n\'est pas une carte modèle.',
          );
        }
        await _insertLinks([link]);
      case ItemLinkType.seeAlso:
        await _insertLinks([link]);
    }
  });

  /// Retire un lien ; l'annulation le remet (refusée si elle n'a plus de
  /// sens : connaissance supprimée, cycle, cible qui n'est plus un modèle).
  Future<Deletion> removeLink(ItemLink link) => _db.transaction(() async {
    if (link.type == ItemLinkType.prerequisite) {
      return removePrerequisite(link.fromId, link.toId);
    }
    final l = link.normalized;
    await (_db.delete(_db.itemLinks)..where(
          (r) =>
              r.itemId.equals(l.fromId) &
              r.targetId.equals(l.toId) &
              r.type.equalsValue(l.type),
        ))
        .go();
    return Deletion._(() => addLink(l));
  });

  /// Insère des liens « cas de » / « voir aussi » (forme canonique) ; un
  /// lien vers un inconnu, ou un « cas de » vers une carte qui n'est pas un
  /// modèle, est ignoré.
  Future<void> _insertLinks(Iterable<ItemLink> links) async {
    for (final raw in links) {
      if (raw.type == ItemLinkType.prerequisite || raw.fromId == raw.toId) {
        continue;
      }
      final l = raw.normalized;
      final from = await item(l.fromId), to = await item(l.toId);
      if (from == null || to == null) continue;
      if (l.type == ItemLinkType.caseOf && !to.isModel) continue;
      await _db
          .into(_db.itemLinks)
          .insertOnConflictUpdate(
            ItemLinkRow(itemId: l.fromId, targetId: l.toId, type: l.type),
          );
    }
  }

  // --- Prérequis entre connaissances ---------------------------------------

  /// Ajoute « [itemId] s'appuie sur [requiresId] » (sans effet s'il existe
  /// déjà). Lève [StateError] si le lien créerait un cycle.
  Future<void> addPrerequisite(String itemId, String requiresId) =>
      _db.transaction(() async {
        final graph = PrerequisiteGraph(await prerequisites());
        if (graph.wouldCreateCycle(itemId, requiresId)) {
          throw StateError(
            'Prérequis refusé : la connaissance en dépendrait d\'elle-même.',
          );
        }
        await _db
            .into(_db.prerequisites)
            .insertOnConflictUpdate(
              PrerequisiteRow(itemId: itemId, requiresId: requiresId),
            );
      });

  /// Retire un prérequis ; l'annulation le remet (refusée par [StateError]
  /// s'il créerait désormais un cycle).
  Future<Deletion> removePrerequisite(String itemId, String requiresId) async {
    await (_db.delete(_db.prerequisites)..where(
          (p) => p.itemId.equals(itemId) & p.requiresId.equals(requiresId),
        ))
        .go();
    return Deletion._(() async {
      if (await item(itemId) == null || await item(requiresId) == null) {
        throw StateError('L\'une des deux connaissances a été supprimée.');
      }
      await addPrerequisite(itemId, requiresId);
    });
  }

  Future<List<Prerequisite>> prerequisites() async =>
      (await _db.select(_db.prerequisites).get()).map(_toPrerequisite).toList();

  Stream<List<Prerequisite>> watchPrerequisites() => _db
      .select(_db.prerequisites)
      .watch()
      .map((rows) => rows.map(_toPrerequisite).toList());

  static Prerequisite _toPrerequisite(PrerequisiteRow row) =>
      (itemId: row.itemId, requiresId: row.requiresId);

  Future<void> _insertPrerequisites(Iterable<Prerequisite> edges) async {
    for (final e in edges) {
      await _db
          .into(_db.prerequisites)
          .insertOnConflictUpdate(
            PrerequisiteRow(itemId: e.itemId, requiresId: e.requiresId),
          );
    }
  }

  /// Adresse de téléchargement d'un PDF (paquets « par référence »).
  Future<void> setDocumentUrl(String id, String? url) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(url: Value(_blankToNull(url))),
      );

  Future<void> renameDocument(String id, String title) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
        DocumentsCompanion(title: Value(title.trim())),
      );

  /// Supprime le contenu, ses rattachements et toutes les ancres qui y
  /// renvoient.
  Future<void> deleteDocument(String id) =>
      (_db.delete(_db.documents)..where((d) => d.id.equals(id))).go();

  /// Remplace le fichier par une nouvelle version (carnet réexporté) et
  /// recale les ancres d'après les empreintes des pages.
  Future<DocumentUpdate> updateDocument(
    String id, {
    required Uint8List bytes,
    required String contentHash,
    required List<Uint8List> fingerprints,
  }) => _db.transaction(() async {
    final old = await document(id);
    if (old == null) throw ArgumentError.value(id, 'id', 'inconnu');
    final remap = remapPages(old.fingerprints, fingerprints);

    var moved = 0;
    var flagged = 0;
    for (final anchor in await _anchorsQuery(documentId: id).get()) {
      // Déjà à vérifier : son numéro de page ne désigne plus rien de sûr dans
      // la version actuelle, on ne le recale pas au hasard.
      if (anchor.needsReview || anchor.page == null) continue;
      final match = remap.matches[anchor.page!];
      if (match?.page != null) {
        if (match!.page != anchor.page) moved++;
        await (_db.update(_db.anchors)..where((a) => a.id.equals(anchor.id)))
            .write(AnchorsCompanion(page: Value(match.page!)));
      } else if (!anchor.needsReview) {
        flagged++;
        await (_db.update(_db.anchors)..where((a) => a.id.equals(anchor.id)))
            .write(const AnchorsCompanion(needsReview: Value(true)));
      }
    }

    // Les notes suivent leurs pages ; une page introuvable garde son numéro.
    for (final note in await _notesQuery(documentId: id).get()) {
      final page = note.page;
      final target = page == null ? null : remap.matches[page]?.page;
      if (target != null && target != page) {
        await (_db.update(_db.notes)..where((n) => n.id.equals(note.id))).write(
          NotesCompanion(page: Value(target)),
        );
      }
    }

    await (_db.update(_db.documents)..where((d) => d.id.equals(id))).write(
      DocumentsCompanion(
        pageCount: Value(fingerprints.length),
        contentHash: Value(contentHash),
        importedAt: Value(_now()),
        version: Value(old.version + 1),
        fingerprints: Value(_packFingerprints(fingerprints)),
        newPages: Value(jsonEncode(remap.newPages)),
      ),
    );
    await _db
        .into(_db.documentFiles)
        .insertOnConflictUpdate(DocumentFileRow(documentId: id, bytes: bytes));
    return (moved: moved, flagged: flagged, newPages: remap.newPages);
  });

  // --- Ancres (recto / verso) ----------------------------------------------

  Future<Anchor> addAnchor({
    required String itemId,
    required String documentId,
    required AnchorRole role,
    int? page,
    int? startMs,
    int? endMs,
    NormalizedRect? region,
    String? textSnippet,
    Uint8List? snapshot,
  }) async {
    final anchor = Anchor(
      id: newId(),
      itemId: itemId,
      documentId: documentId,
      role: role,
      page: page,
      startMs: startMs,
      endMs: endMs,
      region: region,
      textSnippet: _blankToNull(textSnippet),
      snapshot: snapshot,
      createdAt: _now(),
    );
    await _db.into(_db.anchors).insert(_anchorRow(anchor));
    return anchor;
  }

  Future<List<Anchor>> anchorsOf(String itemId) async =>
      (await _anchorsQuery(itemId: itemId).get()).map(_toAnchor).toList();

  Stream<List<Anchor>> watchAnchors({String? itemId, String? documentId}) =>
      _anchorsQuery(
        itemId: itemId,
        documentId: documentId,
      ).watch().map((rows) => rows.map(_toAnchor).toList());

  /// Recale une ancre à la main (page et zone) ; elle n'est plus à vérifier.
  Future<void> relocateAnchor(
    String id, {
    required int page,
    NormalizedRect? region,
    Uint8List? snapshot,
  }) => (_db.update(_db.anchors)..where((a) => a.id.equals(id))).write(
    AnchorsCompanion(
      page: Value(page),
      left: Value(region?.left),
      top: Value(region?.top),
      right: Value(region?.right),
      bottom: Value(region?.bottom),
      snapshot: snapshot == null ? const Value.absent() : Value(snapshot),
      needsReview: const Value(false),
    ),
  );

  /// Retire un lien recto / verso ; l'annulation le remet tel quel
  /// (miniature comprise).
  Future<Deletion> deleteAnchor(String id) => _db.transaction(() async {
    final row = await (_db.select(
      _db.anchors,
    )..where((a) => a.id.equals(id))).getSingleOrNull();
    await (_db.delete(_db.anchors)..where((a) => a.id.equals(id))).go();
    return Deletion._(() async {
      if (row == null) return;
      if (await item(row.itemId) == null) {
        throw StateError('La connaissance a été supprimée.');
      }
      if (await document(row.documentId) == null) {
        throw StateError('Le contenu (PDF ou vidéo) a été supprimé.');
      }
      final existing = await (_db.select(
        _db.anchors,
      )..where((a) => a.id.equals(row.id))).getSingleOrNull();
      if (existing != null) {
        throw StateError('Ce lien est déjà revenu (sauvegarde restaurée ?).');
      }
      await _db.into(_db.anchors).insert(row);
    });
  });

  // --- Notes de travail ---------------------------------------------------

  Future<Note> createNote({
    String body = '',
    String? documentId,
    int? page,
    int? startMs,
    int? endMs,
    NormalizedRect? region,
    Uint8List? snapshot,
    String? itemId,
    InkDrawing? ink,
    Rating? reviewRating,
  }) async {
    final now = _now();
    final note = Note(
      id: newId(),
      body: body,
      documentId: documentId,
      page: page,
      startMs: startMs,
      endMs: endMs,
      region: region,
      snapshot: snapshot,
      itemId: itemId,
      ink: ink,
      reviewRating: reviewRating,
      createdAt: now,
      updatedAt: now,
    );
    await _db.into(_db.notes).insert(_noteRow(note));
    return note;
  }

  Future<Note?> note(String id) async {
    final row = await (_db.select(
      _db.notes,
    )..where((n) => n.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toNote(row);
  }

  /// Suit une note (`null` si elle est supprimée).
  Stream<Note?> watchNote(String id) =>
      (_db.select(_db.notes)..where((n) => n.id.equals(id)))
          .watchSingleOrNull()
          .map((row) => row == null ? null : _toNote(row));

  /// Notes d'un PDF (par page puis date) ou d'une connaissance (tentatives
  /// de révision comprises : [Note.isReviewAttempt]).
  Future<List<Note>> notes({String? documentId, String? itemId}) async =>
      (await _notesQuery(
        documentId: documentId,
        itemId: itemId,
      ).get()).map(_toNote).toList();

  Stream<List<Note>> watchNotes({String? documentId, String? itemId}) =>
      _notesQuery(
        documentId: documentId,
        itemId: itemId,
      ).watch().map((rows) => rows.map(_toNote).toList());

  /// Modifie le texte, l'écriture manuscrite ([ink] vide : effacée) et/ou
  /// la connaissance liée ([itemId] : fonction renvoyant le nouvel
  /// identifiant, `null` pour délier).
  Future<void> updateNote(
    String id, {
    String? body,
    InkDrawing? ink,
    String? Function()? itemId,
  }) => (_db.update(_db.notes)..where((n) => n.id.equals(id))).write(
    NotesCompanion(
      body: Value.absentIfNull(body),
      ink: ink == null
          ? const Value.absent()
          : Value(ink.isEmpty ? null : ink.encode()),
      itemId: itemId == null ? const Value.absent() : Value(itemId()),
      updatedAt: Value(_now()),
    ),
  );

  /// Redimensionne la zone d'une note sur sa page (et son aperçu).
  Future<void> relocateNote(
    String id, {
    required NormalizedRect region,
    Uint8List? snapshot,
  }) => (_db.update(_db.notes)..where((n) => n.id.equals(id))).write(
    NotesCompanion(
      left: Value(region.left),
      top: Value(region.top),
      right: Value(region.right),
      bottom: Value(region.bottom),
      snapshot: snapshot == null ? const Value.absent() : Value(snapshot),
      updatedAt: Value(_now()),
    ),
  );

  Future<void> deleteNote(String id) =>
      (_db.delete(_db.notes)..where((n) => n.id.equals(id))).go();

  /// Supprime la note seulement si elle est toujours vide (ni texte, ni
  /// écriture, ni zone d'un PDF), en une seule requête : une modification
  /// enregistrée entre-temps n'est jamais perdue. Vrai si elle est supprimée.
  Future<bool> deleteNoteIfBlank(String id) async {
    final count =
        await (_db.delete(_db.notes)..where(
              (n) =>
                  n.id.equals(id) &
                  n.body.trim().equals('') &
                  n.ink.isNull() &
                  n.left.isNull(),
            ))
            .go();
    return count > 0;
  }

  /// Mémorise la page consultée pour reprendre la lecture.
  Future<void> setLastPage(String documentId, int page) =>
      (_db.update(_db.documents)..where((d) => d.id.equals(documentId))).write(
        DocumentsCompanion(lastPage: Value(page)),
      );

  // --- Échange (sauvegarde, modèles) --------------------------------------

  /// Sauvegarde complète : structure, connaissances, historique, réglages.
  Future<VergerArchive> exportArchive() async {
    final reviews = await (_db.select(
      _db.reviewLogs,
    )..orderBy([(r) => OrderingTerm.asc(r.reviewedAt)])).get();
    return VergerArchive(
      nodes: await allNodes(),
      items: await allItems(),
      reviews: [
        for (final row in reviews) (itemId: row.itemId, record: _toRecord(row)),
      ],
      settings: await schedulerSettings(),
      documents: await allDocuments(),
      anchors: (await _anchorsQuery().get()).map(_toAnchor).toList(),
      notes: (await _notesQuery().get()).map(_toNote).toList(),
      resourceLinks: await resourceLinks(),
      prerequisites: await prerequisites(),
      boardStrokes: await boardStrokes(all: true),
      lessons: await lessons(),
      lessonRefs: [
        for (final row in await _db.select(_db.lessonRefs).get()) _toRef(row),
      ],
      links: await _typedLinks(),
    );
  }

  /// Remplace **toutes** les données par celles de l'archive (restauration
  /// d'une sauvegarde), en conservant identifiants et dates.
  Future<void> restoreArchive(VergerArchive archive) =>
      _db.transaction(() async {
        archive.validate();
        await _db.delete(_db.reviewLogs).go();
        await _db.delete(_db.boardStrokes).go();
        await _db.delete(_db.lessonRefs).go();
        await _db.delete(_db.lessons).go();
        await _db.delete(_db.itemLinks).go();
        await _db.delete(_db.prerequisites).go();
        await _db.delete(_db.resourceLinks).go();
        await _db.delete(_db.notes).go();
        await _db.delete(_db.anchors).go();
        await _db.delete(_db.items).go();
        await _db.delete(_db.nodes).go();
        // Les PDF déjà présents sur l'appareil sont conservés s'ils figurent
        // dans la sauvegarde (qui ne contient pas les fichiers eux-mêmes).
        final keptDocuments = {for (final d in archive.documents) d.id};
        // Un PDF présent sur l'appareil n'est gardé que s'il est bien la
        // version décrite par la sauvegarde ; sinon il faudra le réimporter
        // (ancres et notes restent cohérentes avec leurs pages).
        final archived = {for (final d in archive.documents) d.id: d};
        for (final current in await allDocuments()) {
          final saved = archived[current.id];
          if (saved != null && saved.contentHash != current.contentHash) {
            await (_db.delete(
              _db.documentFiles,
            )..where((f) => f.documentId.equals(current.id))).go();
          }
        }
        await (_db.delete(
          _db.documents,
        )..where((d) => d.id.isNotIn(keptDocuments))).go();
        for (final d in archive.documents) {
          await _db
              .into(_db.documents)
              .insertOnConflictUpdate(
                DocumentRow(
                  id: d.id,
                  title: d.title,
                  kind: d.kind,
                  url: d.url,
                  pageCount: d.pageCount,
                  contentHash: d.contentHash,
                  importedAt: d.importedAt.toUtc(),
                  version: d.version,
                  fingerprints: _packFingerprints(d.fingerprints),
                  newPages: jsonEncode(d.newPages),
                  lastPage: d.lastPage,
                ),
              );
        }
        await _insertNodes(archive.nodes);
        for (final item in archive.items) {
          await _db.into(_db.items).insert(_itemCompanion(item));
        }
        for (final anchor in archive.anchors) {
          await _db.into(_db.anchors).insert(_anchorRow(anchor));
        }
        for (final note in archive.notes) {
          await _db.into(_db.notes).insert(_noteRow(note));
        }
        for (final link in archive.resourceLinks) {
          await linkResource(link.documentId, link.nodeId);
        }
        await _insertPrerequisites(archive.prerequisites);
        await _insertLinks(archive.links);
        await _dropOrphanCaseOf();
        for (final l in archive.lessons) {
          await _db.into(_db.lessons).insert(_lessonRow(l));
        }
        for (final r in archive.lessonRefs) {
          await _db.into(_db.lessonRefs).insert(_refRow(r));
        }
        for (final stroke in archive.boardStrokes) {
          await _db.into(_db.boardStrokes).insert(_strokeRow(stroke));
        }
        for (final review in archive.reviews) {
          await _insertReview(review.itemId, review.record);
        }
        if (archive.settings != null) {
          await saveSchedulerSettings(archive.settings!);
        }
      });

  /// Ajoute le contenu d'un modèle (arbres et connaissances) à côté des
  /// données existantes : nouveaux identifiants, aucune progression reprise.
  /// Renvoie les arbres créés.
  Future<List<KnowledgeNode>> importTemplate(VergerArchive archive) =>
      _db.transaction(() async {
        archive.validate();
        return (await _importStructure(archive)).$1;
      });

  /// Insère nœuds et connaissances d'une archive sous de nouveaux
  /// identifiants (arbres placés après les existants, sans progression).
  /// Renvoie les arbres créés et les correspondances d'identifiants.
  Future<(List<KnowledgeNode>, Map<String, String>, Map<String, String>)>
  _importStructure(VergerArchive archive) async {
    final now = _now();
    final newIds = {for (final n in archive.nodes) n.id: newId()};
    final trees = await _siblings(null);
    var nextTreeIndex = trees.length;
    final nodes = [
      for (final n in archive.nodes)
        KnowledgeNode(
          id: newIds[n.id]!,
          parentId: n.parentId == null ? null : newIds[n.parentId],
          title: n.title,
          sortIndex: n.parentId == null ? nextTreeIndex++ : n.sortIndex,
          curriculumKey: n.curriculumKey,
          origin: n.origin,
          createdAt: now,
        ),
    ];
    await _insertNodes(nodes);
    final itemIds = <String, String>{};
    for (final (i, item) in archive.items.indexed) {
      // Décalage d'une milliseconde : conserve l'ordre du modèle.
      final created = now.add(Duration(milliseconds: i));
      final id = itemIds[item.id] = newId();
      await _db
          .into(_db.items)
          .insert(
            _itemCompanion(
              KnowledgeItem(
                id: id,
                nodeId: newIds[item.nodeId]!,
                kind: item.kind,
                title: item.title,
                body: item.body,
                level: item.level,
                autoExercise: item.autoExercise,
                sortIndex: item.sortIndex,
                createdAt: created,
                updatedAt: created,
                isModel: item.isModel,
              ),
            ),
          );
    }
    await _insertPrerequisites([
      for (final e in archive.prerequisites)
        (itemId: itemIds[e.itemId]!, requiresId: itemIds[e.requiresId]!),
    ]);
    await _insertLinks([
      for (final l in archive.links)
        (fromId: itemIds[l.fromId]!, toId: itemIds[l.toId]!, type: l.type),
    ]);
    return (nodes.where((n) => n.isTree).toList(), newIds, itemIds);
  }

  /// Paquet d'un nœud (arbre ou branche, qui devient un arbre à l'import) :
  /// descendance, connaissances (sans état de révision), contenus rattachés
  /// (y compris hérités des ancêtres) ou utilisés, ancres et notes.
  Future<VergerArchive> exportTree(String nodeId) async {
    if (nodeId == KnowledgeNode.unsortedId) {
      throw ArgumentError('« Non classées » ne se partage pas.');
    }
    final all = await allNodes();
    final root = all.firstWhere((n) => n.id == nodeId);
    final subtree = <String>{nodeId};
    for (var grew = true; grew;) {
      grew = false;
      for (final n in all) {
        if (n.parentId != null &&
            subtree.contains(n.parentId) &&
            subtree.add(n.id)) {
          grew = true;
        }
      }
    }
    final ancestors = <String>{};
    for (var p = root.parentId; p != null;) {
      ancestors.add(p);
      p = all.where((n) => n.id == p).firstOrNull?.parentId;
    }
    final nodes = [
      for (final n in all)
        if (subtree.contains(n.id))
          // Sans géométrie : l'arbre est mis en page à l'import.
          KnowledgeNode(
            id: n.id,
            parentId: n.id == nodeId ? null : n.parentId,
            title: n.title,
            sortIndex: n.id == nodeId ? 0 : n.sortIndex,
            curriculumKey: n.curriculumKey,
            origin: n.origin,
            createdAt: n.createdAt,
          ),
    ];
    final items = [
      for (final i in await allItems())
        if (subtree.contains(i.nodeId))
          KnowledgeItem(
            id: i.id,
            nodeId: i.nodeId,
            kind: i.kind,
            title: i.title,
            body: i.body,
            level: i.level,
            autoExercise: i.autoExercise,
            sortIndex: i.sortIndex,
            createdAt: i.createdAt,
            updatedAt: i.updatedAt,
            isModel: i.isModel,
          ),
    ];
    final itemIds = {for (final i in items) i.id};
    final links = <ResourceLink>{
      for (final l in await resourceLinks())
        if (subtree.contains(l.nodeId))
          l
        // Contenus hérités des ancêtres : rattachés à la racine du paquet.
        else if (ancestors.contains(l.nodeId))
          (documentId: l.documentId, nodeId: nodeId),
    };
    final anchors = [
      for (final row in await _anchorsQuery().get())
        if (itemIds.contains(row.itemId)) _toAnchor(row),
    ];
    final documentIds = {
      for (final l in links) l.documentId,
      for (final a in anchors) a.documentId,
    };
    final notes = [
      // Sans les tentatives de révision : personnelles, comme l'historique.
      for (final row in await _notesQuery().get())
        if (row.reviewRating == null &&
            (itemIds.contains(row.itemId) ||
                (row.itemId == null && documentIds.contains(row.documentId))))
          _toNote(row),
    ];
    documentIds.addAll([
      for (final n in notes)
        if (n.documentId != null) n.documentId!,
    ]);
    return VergerArchive(
      nodes: nodes,
      items: items,
      documents: [
        for (final d in await allDocuments())
          if (documentIds.contains(d.id)) d,
      ],
      anchors: anchors,
      notes: notes,
      resourceLinks: links.toList(),
      // Prérequis internes au paquet (ceux vers d'autres arbres sont omis).
      prerequisites: [
        for (final e in await prerequisites())
          if (itemIds.contains(e.itemId) && itemIds.contains(e.requiresId)) e,
      ],
      // Liens « cas de » / « voir aussi » internes au paquet.
      links: [
        for (final l in await _typedLinks())
          if (itemIds.contains(l.fromId) && itemIds.contains(l.toId)) l,
      ],
      title: root.title,
    );
  }

  /// Un paquet garde ses identifiants : celui, réservé, de « Non
  /// classées » remplacerait les cartes non classées de l'appareil.
  static void _refuseReservedNodes(VergerArchive archive) {
    if (archive.nodes.any((n) => n.id == KnowledgeNode.unsortedId)) {
      throw const ArchiveFormatException(
        'Ce paquet contient « Non classées », qui ne se partage pas.',
      );
    }
  }

  /// Ce que l'import de [archive] changerait aux arbres déjà présents (même
  /// identifiant) : à montrer avant de choisir entre remplacer et combiner.
  Future<PackImportPreview> previewPack(VergerArchive archive) async {
    archive.validate();
    _refuseReservedNodes(archive);
    final plan = await _planPack(archive);
    final reviews = plan.lostItems.isEmpty
        ? 0
        : (await (_db.select(
            _db.reviewLogs,
          )..where((r) => r.itemId.isIn(plan.lostItems))).get()).length;
    return PackImportPreview(
      existing: plan.existing,
      branches: plan.lostNodes.length,
      items: plan.lostItems.length,
      notes: plan.lostNotes.length,
      anchors: plan.lostAnchors.length,
      links: plan.lostLinks.length,
      prerequisites: plan.lostPrerequisites.length,
      reviews: reviews,
    );
  }

  /// Importe un paquet en conservant ses identifiants : un arbre déjà présent
  /// (paquet réimporté, ou mis à jour par son auteur) est mis à jour au lieu
  /// d'être dupliqué, selon [mode] ; les autres s'ajoutent après les arbres
  /// existants. La progression des connaissances déjà présentes est toujours
  /// conservée (un paquet n'en contient pas).
  ///
  /// Un contenu déjà présent (même empreinte, ou même identifiant dans une
  /// autre version : les pages du paquet y sont recalées) est réutilisé tel
  /// quel ; un PDF fourni
  /// dans [files] (inclus ou téléchargé) est enregistré, et s'il diffère de
  /// la version décrite par le paquet, ses ancres sont recalées comme lors
  /// d'une mise à jour. Renvoie les arbres importés.
  Future<List<KnowledgeNode>> importPack(
    VergerArchive archive, {
    Map<String, PackPdf> files = const {},
    PackImportMode mode = PackImportMode.replace,
  }) => _db.transaction(() async {
    archive.validate();
    _refuseReservedNodes(archive);
    final plan = await _planPack(archive);
    final replace = mode == PackImportMode.replace;

    final documentIds = plan.documentIds;
    final outdated = <String, PackPdf>{};
    for (final d in archive.documents) {
      final file = files[d.id];
      final id = documentIds[d.id]!;
      final existing = plan.localDocuments[id];
      if (existing != null) {
        // Contenu local conservé ; un fichier n'est joint que s'il en est
        // bien la version.
        if (file != null && file.contentHash == existing.contentHash) {
          await attachDocumentFile(existing.id, file.bytes);
        }
        continue;
      }
      await _db
          .into(_db.documents)
          .insert(
            DocumentRow(
              id: id,
              title: d.title,
              kind: d.kind,
              url: d.url,
              pageCount: d.pageCount,
              contentHash: d.contentHash,
              importedAt: _now(),
              version: 1,
              fingerprints: _packFingerprints(d.fingerprints),
              newPages: '[]',
              lastPage: 1,
            ),
          );
      if (file != null) {
        await _db
            .into(_db.documentFiles)
            .insert(DocumentFileRow(documentId: id, bytes: file.bytes));
        if (file.contentHash != d.contentHash) outdated[id] = file;
      }
    }

    // Nœuds : mis à jour s'ils existent, sinon insérés une fois leur parent
    // présent. Une racine déjà présente garde sa place (une branche
    // partagée puis réimportée reste dans son arbre).
    final nodeIds = plan.nodeIds;
    final present = {...plan.localNodes.keys};
    var nextTreeIndex = (await _siblings(null)).length;
    final pending = [...archive.nodes];
    while (pending.isNotEmpty) {
      final ready = pending
          .where(
            (n) => n.parentId == null || present.contains(nodeIds[n.parentId]),
          )
          .toList();
      if (ready.isEmpty) throw StateError('Hiérarchie incohérente');
      for (final n in ready) {
        pending.remove(n);
        final id = nodeIds[n.id]!;
        final isRoot = n.parentId == null;
        if (plan.localNodes.containsKey(id)) {
          final reparented =
              !isRoot && plan.localNodes[id]!.parentId != nodeIds[n.parentId];
          await (_db.update(_db.nodes)..where((r) => r.id.equals(id))).write(
            NodesCompanion(
              title: Value(n.title),
              curriculumKey: Value(n.curriculumKey),
              origin: Value(n.origin),
              parentId: isRoot
                  ? const Value.absent()
                  : Value(nodeIds[n.parentId]),
              sortIndex: isRoot ? const Value.absent() : Value(n.sortIndex),
            ),
          );
          if (reparented) await _clearBranchGeometry(id);
        } else {
          await _db
              .into(_db.nodes)
              .insert(
                NodeRow(
                  id: id,
                  parentId: isRoot ? null : nodeIds[n.parentId],
                  title: n.title,
                  sortIndex: isRoot ? nextTreeIndex++ : n.sortIndex,
                  curriculumKey: n.curriculumKey,
                  origin: n.origin,
                  createdAt: n.createdAt.toUtc(),
                ),
              );
          present.add(id);
        }
      }
    }

    // Connaissances : contenu repris du paquet, état de révision conservé.
    for (final item in archive.items) {
      final id = plan.itemIds[item.id]!;
      final nodeId = nodeIds[item.nodeId]!;
      if (plan.localItems.contains(id)) {
        final moved = (await this.item(id))?.nodeId != nodeId;
        await (_db.update(_db.items)..where((i) => i.id.equals(id))).write(
          ItemsCompanion(
            boardX: moved ? const Value(null) : const Value.absent(),
            boardY: moved ? const Value(null) : const Value.absent(),
            nodeId: Value(nodeId),
            kind: Value(item.kind),
            title: Value(item.title),
            body: Value(item.body),
            level: Value(item.level),
            autoExercise: Value(item.autoExercise),
            sortIndex: Value(item.sortIndex),
            updatedAt: Value(item.updatedAt.toUtc()),
            isModel: Value(item.isModel),
          ),
        );
      } else {
        await _db
            .into(_db.items)
            .insert(
              _itemCompanion(
                KnowledgeItem(
                  id: id,
                  nodeId: nodeId,
                  kind: item.kind,
                  title: item.title,
                  body: item.body,
                  level: item.level,
                  autoExercise: item.autoExercise,
                  sortIndex: item.sortIndex,
                  createdAt: item.createdAt,
                  updatedAt: item.updatedAt,
                  isModel: item.isModel,
                ),
              ),
            );
      }
    }

    if (replace) {
      // Une note survivrait à sa connaissance (lien remis à zéro) ; les
      // tentatives de révision suivent leur connaissance, comme l'historique.
      await (_db.delete(_db.notes)..where(
            (n) =>
                n.id.isIn(plan.lostNotes) |
                (n.reviewRating.isNotNull() & n.itemId.isIn(plan.lostItems)),
          ))
          .go();
      // Historique, ancres et prérequis suivent leur connaissance.
      await (_db.delete(
        _db.items,
      )..where((i) => i.id.isIn(plan.lostItems))).go();
      await (_db.delete(
        _db.anchors,
      )..where((a) => a.id.isIn(plan.lostAnchors))).go();
      // Rattachements et prérequis internes : ceux du paquet.
      await (_db.delete(
        _db.resourceLinks,
      )..where((l) => l.nodeId.isIn(plan.targetNodes))).go();
      await (_db.delete(_db.prerequisites)..where(
            (p) =>
                p.itemId.isIn(plan.targetItems) &
                p.requiresId.isIn(plan.targetItems),
          ))
          .go();
    }

    // Un nœud conservé dont le parent disparaît se rattache à son plus
    // proche ancêtre conservé, à défaut devient un arbre.
    final removed = replace ? plan.lostNodes : const <String>{};
    final parentOf = <String, String?>{
      for (final n in plan.localNodes.values) n.id: n.parentId,
      for (final n in archive.nodes)
        nodeIds[n.id]!: n.parentId == null
            ? plan.localNodes[nodeIds[n.id]]?.parentId
            : nodeIds[n.parentId],
    };
    String? survivor(String? id) {
      for (var i = 0; id != null && removed.contains(id); i++) {
        if (i > parentOf.length) return null;
        id = parentOf[id];
      }
      return id;
    }

    for (final e in parentOf.entries.toList()) {
      if (removed.contains(e.key) || !removed.contains(e.value)) continue;
      final parent = survivor(e.value);
      await (_db.update(_db.nodes)..where((n) => n.id.equals(e.key))).write(
        NodesCompanion(
          parentId: Value(parent),
          sortIndex: Value((await _siblings(parent)).length),
        ),
      );
      parentOf[e.key] = parent;
    }
    int depth(String id) {
      var d = 0;
      for (var p = parentOf[id]; p != null && d <= parentOf.length; d++) {
        p = parentOf[p];
      }
      return d;
    }

    // Des feuilles vers la racine, pour respecter les clés étrangères.
    for (final id
        in removed.toList()..sort((a, b) => depth(b).compareTo(depth(a)))) {
      await (_db.delete(_db.nodes)..where((n) => n.id.equals(id))).go();
    }

    for (final l in archive.resourceLinks) {
      await linkResource(documentIds[l.documentId]!, nodeIds[l.nodeId]!);
    }
    // Contenu local d'une autre version que celle du paquet : les pages du
    // paquet sont recalées sur la version locale, comme lors d'une mise à
    // jour ; une page introuvable est à vérifier.
    ({int? page, bool lost}) place(String documentId, int? page) {
      final remap = plan.pageRemaps[documentId];
      if (remap == null || page == null) return (page: page, lost: false);
      final target = remap.matches[page]?.page;
      return (page: target ?? page, lost: target == null);
    }

    for (final a in archive.anchors) {
      final placed = place(a.documentId, a.page);
      final id = plan.anchorIds[a.id]!;
      if (placed.lost && plan.localAnchorPages.containsKey(id)) {
        // Page du paquet introuvable : l'ancre locale garde la sienne.
        await (_db.update(_db.anchors)..where((r) => r.id.equals(id))).write(
          const AnchorsCompanion(needsReview: Value(true)),
        );
        continue;
      }
      await _db
          .into(_db.anchors)
          .insertOnConflictUpdate(
            _anchorRow(
              Anchor(
                id: id,
                itemId: plan.itemIds[a.itemId]!,
                documentId: documentIds[a.documentId]!,
                role: a.role,
                page: placed.page,
                startMs: a.startMs,
                endMs: a.endMs,
                region: a.region,
                textSnippet: a.textSnippet,
                snapshot: a.snapshot,
                needsReview: a.needsReview || placed.lost,
                createdAt: a.createdAt,
              ),
            ),
          );
    }
    int? notePage(Note n) {
      if (n.documentId == null) return n.page;
      final placed = place(n.documentId!, n.page);
      final id = plan.noteIds[n.id]!;
      return placed.lost && plan.localNotePages.containsKey(id)
          ? plan.localNotePages[id]
          : placed.page;
    }

    for (final n in archive.notes) {
      await _db
          .into(_db.notes)
          .insertOnConflictUpdate(
            _noteRow(
              Note(
                id: plan.noteIds[n.id]!,
                body: n.body,
                documentId: n.documentId == null
                    ? null
                    : documentIds[n.documentId],
                page: notePage(n),
                startMs: n.startMs,
                endMs: n.endMs,
                region: n.region,
                snapshot: n.snapshot,
                itemId: n.itemId == null ? null : plan.itemIds[n.itemId],
                ink: n.ink,
                reviewRating: n.reviewRating,
                createdAt: n.createdAt,
                updatedAt: n.updatedAt,
              ),
            ),
          );
    }
    // Une connaissance qui n'est plus un modèle (selon le paquet) perd ses
    // « cas de » : l'ensemble reste cohérent (et sauvegardable).
    await _dropOrphanCaseOf();
    // Liens « cas de » / « voir aussi » : en remplaçant, ceux du paquet
    // remplacent les liens internes ; un « cas de » dont la cible n'est plus
    // un modèle est ignoré.
    if (replace) {
      await (_db.delete(_db.itemLinks)..where(
            (l) =>
                l.itemId.isIn(plan.targetItems) &
                l.targetId.isIn(plan.targetItems),
          ))
          .go();
    }
    await _insertLinks([
      for (final l in archive.links)
        (
          fromId: plan.itemIds[l.fromId]!,
          toId: plan.itemIds[l.toId]!,
          type: l.type,
        ),
    ]);
    // Prérequis du paquet, sauf ceux qui formeraient un cycle avec les liens
    // locaux conservés.
    final edges = await prerequisites();
    for (final e in archive.prerequisites) {
      final edge = (
        itemId: plan.itemIds[e.itemId]!,
        requiresId: plan.itemIds[e.requiresId]!,
      );
      if (edges.contains(edge) ||
          PrerequisiteGraph(
            edges,
          ).wouldCreateCycle(edge.itemId, edge.requiresId)) {
        continue;
      }
      await _insertPrerequisites([edge]);
      edges.add(edge);
    }

    // Positions : les éléments locaux conservés s'intercalent avec ceux du
    // paquet, puis tout est renuméroté.
    final region = {
      ...plan.targetNodes,
      ...nodeIds.values,
      for (final r in plan.existing) ?r.parentId,
    }..removeAll(removed);
    for (final id in region) {
      await _renumber((await _siblings(id)).map((n) => n.id).toList());
      await _renumberItems(
        (await _itemsQuery(nodeId: id).get()).map((i) => i.id).toList(),
      );
    }

    // Version différente de celle du paquet : recalage des pages.
    for (final e in outdated.entries) {
      await updateDocument(
        e.key,
        bytes: e.value.bytes,
        contentHash: e.value.contentHash,
        fingerprints: e.value.fingerprints,
      );
    }
    return [
      for (final n in archive.nodes)
        if (n.parentId == null) (await node(nodeIds[n.id]!))!,
    ];
  });

  /// Correspondance entre le paquet et les données locales. Une racine du
  /// paquet déjà présente désigne la partie locale à mettre à jour (sa
  /// descendance) ; un identifiant déjà pris ailleurs est renouvelé.
  Future<_PackPlan> _planPack(VergerArchive archive) async {
    final localNodes = {for (final n in await allNodes()) n.id: n};
    final existing = [
      for (final n in archive.nodes)
        if (n.parentId == null && localNodes.containsKey(n.id))
          localNodes[n.id]!,
    ];
    final targetNodes = {for (final n in existing) n.id};
    for (var grew = true; grew;) {
      grew = false;
      for (final n in localNodes.values) {
        if (n.parentId != null &&
            targetNodes.contains(n.parentId) &&
            targetNodes.add(n.id)) {
          grew = true;
        }
      }
    }
    final items = await allItems();
    final targetItems = {
      for (final i in items)
        if (targetNodes.contains(i.nodeId)) i.id,
    };
    final anchors = await _anchorsQuery().get();
    final targetAnchors = {
      for (final a in anchors)
        if (targetItems.contains(a.itemId)) a.id,
    };
    final links = await resourceLinks();
    // Contenus de l'arbre : rattachés à ses nœuds ou ancrés par ses
    // connaissances.
    final targetDocuments = {
      for (final l in links)
        if (targetNodes.contains(l.nodeId)) l.documentId,
      for (final a in anchors)
        if (targetItems.contains(a.itemId)) a.documentId,
    };
    final notes = await _notesQuery().get();
    // Notes d'une connaissance de l'arbre, ou d'un de ses contenus seulement.
    final targetNotes = {
      for (final n in notes)
        if (targetItems.contains(n.itemId) ||
            (n.itemId == null && targetDocuments.contains(n.documentId)))
          n.id,
    };

    // Contenus : un contenu local de même empreinte, ou de même identifiant
    // (autre version : il est conservé, les pages du paquet y sont
    // recalées), est réutilisé ; sinon le contenu du paquet est ajouté.
    final localDocuments = {for (final d in await allDocuments()) d.id: d};
    final byHash = {
      for (final d in localDocuments.values)
        if (d.contentHash.isNotEmpty) d.contentHash: d,
    };
    final documentIds = <String, String>{};
    final pageRemaps = <String, PageRemap>{};
    for (final d in archive.documents) {
      final sameHash = d.contentHash.isEmpty ? null : byHash[d.contentHash];
      final sameId = localDocuments[d.id];
      if (sameHash != null && sameHash.kind == d.kind) {
        documentIds[d.id] = sameHash.id;
      } else if (sameId != null && sameId.kind == d.kind) {
        documentIds[d.id] = sameId.id;
        if (d.isPdf) {
          pageRemaps[d.id] = remapPages(d.fingerprints, sameId.fingerprints);
        }
      } else {
        documentIds[d.id] = sameId == null ? d.id : newId();
      }
    }

    Map<String, String> ids(
      Iterable<String> incoming,
      Set<String> local,
      Set<String> target,
    ) => {
      for (final id in incoming)
        id: !local.contains(id) || target.contains(id) ? id : newId(),
    };

    final nodeIds = ids(
      archive.nodes.map((n) => n.id),
      localNodes.keys.toSet(),
      targetNodes,
    );
    final itemIds = ids(archive.items.map((i) => i.id), {
      for (final i in items) i.id,
    }, targetItems);
    final anchorIds = ids(archive.anchors.map((a) => a.id), {
      for (final a in anchors) a.id,
    }, targetAnchors);
    // Une note d'un contenu seulement est aussi retrouvée quand elle porte
    // sur le même contenu local (contenu hérité d'un ancêtre de la branche
    // partagée, par exemple) : un réimport ne la duplique pas.
    final localNotes = {for (final n in notes) n.id: n};
    final noteIds = {
      for (final n in archive.notes)
        n.id: switch (localNotes[n.id]) {
          null => n.id,
          final local
              when targetNotes.contains(local.id) ||
                  (local.itemId == null &&
                      n.itemId == null &&
                      n.documentId != null &&
                      local.documentId == documentIds[n.documentId]) =>
            n.id,
          _ => newId(),
        },
    };
    final keptNotes = noteIds.values.toSet();
    final incomingLinks = {
      for (final l in archive.resourceLinks)
        (documentId: documentIds[l.documentId]!, nodeId: nodeIds[l.nodeId]!),
    };
    // Prérequis après « Remplacer » : les liens locaux qui restent, puis
    // ceux du paquet, sauf ceux qui formeraient un cycle (comme à l'import).
    final lostItems = targetItems.difference(itemIds.values.toSet());
    final localEdges = await prerequisites();
    bool internal(Prerequisite e) =>
        targetItems.contains(e.itemId) && targetItems.contains(e.requiresId);
    final edges = [
      for (final e in localEdges)
        if (!internal(e) &&
            !lostItems.contains(e.itemId) &&
            !lostItems.contains(e.requiresId))
          e,
    ];
    for (final e in archive.prerequisites) {
      final edge = (
        itemId: itemIds[e.itemId]!,
        requiresId: itemIds[e.requiresId]!,
      );
      if (!edges.contains(edge) &&
          !PrerequisiteGraph(
            edges,
          ).wouldCreateCycle(edge.itemId, edge.requiresId)) {
        edges.add(edge);
      }
    }
    final keptEdges = edges.toSet();
    return _PackPlan(
      localDocuments: localDocuments,
      documentIds: documentIds,
      pageRemaps: pageRemaps,
      existing: existing,
      localNodes: localNodes,
      localItems: {for (final i in items) i.id},
      targetNodes: targetNodes,
      targetItems: targetItems,
      nodeIds: nodeIds,
      itemIds: itemIds,
      anchorIds: anchorIds,
      noteIds: noteIds,
      lostNodes: targetNodes.difference(nodeIds.values.toSet()),
      lostItems: lostItems,
      lostAnchors: targetAnchors.difference(anchorIds.values.toSet()),
      // Les tentatives de révision ne voyagent pas dans les paquets : elles
      // restent avec leur connaissance (et partent avec elle).
      lostNotes: {
        for (final n in notes)
          if (n.reviewRating == null &&
              targetItems.contains(n.itemId) &&
              !keptNotes.contains(n.id))
            n.id,
      },
      lostLinks: [
        for (final l in links)
          if (targetNodes.contains(l.nodeId) && !incomingLinks.contains(l)) l,
      ],
      lostPrerequisites: [
        for (final e in localEdges)
          if (internal(e) && !keptEdges.contains(e)) e,
      ],
      localAnchorPages: {
        for (final a in anchors)
          if (targetAnchors.contains(a.id)) a.id: a.page,
      },
      localNotePages: {for (final n in notes) n.id: n.page},
    );
  }

  Future<void> _insertNodes(List<KnowledgeNode> nodes) async {
    final pending = [...nodes];
    final inserted = <String>{};
    while (pending.isNotEmpty) {
      final ready = pending
          .where((n) => n.parentId == null || inserted.contains(n.parentId))
          .toList();
      if (ready.isEmpty) throw StateError('Hiérarchie incohérente');
      for (final n in ready) {
        await _db
            .into(_db.nodes)
            .insert(
              NodeRow(
                id: n.id,
                parentId: n.parentId,
                title: n.title,
                sortIndex: n.sortIndex,
                curriculumKey: n.curriculumKey,
                origin: n.origin,
                createdAt: n.createdAt.toUtc(),
                boardX: n.board?.x,
                boardY: n.board?.y,
                boardWidth: n.board?.width,
                boardHeight: n.board?.height,
              ),
            );
        inserted.add(n.id);
        pending.remove(n);
      }
    }
  }

  Future<void> _insertReview(String itemId, ReviewRecord record) => _db
      .into(_db.reviewLogs)
      .insert(
        ReviewLogRow(
          id: newId(),
          itemId: itemId,
          reviewedAt: record.reviewedAt.toUtc(),
          rating: record.rating,
          durationMs: record.duration?.inMilliseconds,
          schedulerId: record.schedulerId,
          stateBefore: jsonEncode(record.before.toJson()),
          stateAfter: jsonEncode(record.after.toJson()),
          impliedBy: record.impliedBy,
        ),
      );

  static ReviewRecord _toRecord(ReviewLogRow row) => ReviewRecord(
    rating: row.rating,
    reviewedAt: row.reviewedAt.toUtc(),
    before: SchedulingState.fromJson(
      jsonDecode(row.stateBefore) as Map<String, Object?>,
    ),
    after: SchedulingState.fromJson(
      jsonDecode(row.stateAfter) as Map<String, Object?>,
    ),
    schedulerId: row.schedulerId,
    duration: row.durationMs == null
        ? null
        : Duration(milliseconds: row.durationMs!),
    impliedBy: row.impliedBy,
  );

  // --- Interne -------------------------------------------------------------

  SimpleSelectStatement<$NodesTable, NodeRow> _nodesQuery() =>
      _db.select(_db.nodes)..orderBy([
        (n) => OrderingTerm.asc(n.sortIndex),
        (n) => OrderingTerm.asc(n.createdAt),
      ]);

  SimpleSelectStatement<$ItemsTable, ItemRow> _itemsQuery({String? nodeId}) {
    final query = _db.select(_db.items)
      ..orderBy([
        (i) => OrderingTerm.asc(i.sortIndex),
        (i) => OrderingTerm.asc(i.createdAt),
      ]);
    if (nodeId != null) query.where((i) => i.nodeId.equals(nodeId));
    return query;
  }

  Future<List<NodeRow>> _siblings(String? parentId) {
    final query = _db.select(_db.nodes)
      ..where(
        (n) => parentId == null
            ? n.parentId.isNull()
            : n.parentId.equals(parentId),
      )
      ..orderBy([(n) => OrderingTerm.asc(n.sortIndex)]);
    return query.get();
  }

  Future<void> _renumber(List<String> orderedIds) async {
    for (final (index, id) in orderedIds.indexed) {
      await (_db.update(_db.nodes)..where((n) => n.id.equals(id))).write(
        NodesCompanion(sortIndex: Value(index)),
      );
    }
  }

  SimpleSelectStatement<$DocumentsTable, DocumentRow> _documentsQuery() =>
      _db.select(_db.documents)
        ..orderBy([(d) => OrderingTerm.asc(d.title.lower())]);

  SimpleSelectStatement<$AnchorsTable, AnchorRow> _anchorsQuery({
    String? itemId,
    String? documentId,
  }) {
    final query = _db.select(_db.anchors)
      ..orderBy([
        (a) => OrderingTerm.asc(a.role),
        (a) => OrderingTerm.asc(a.createdAt),
      ]);
    if (itemId != null) query.where((a) => a.itemId.equals(itemId));
    if (documentId != null) query.where((a) => a.documentId.equals(documentId));
    return query;
  }

  SimpleSelectStatement<$NotesTable, NoteRow> _notesQuery({
    String? documentId,
    String? itemId,
  }) {
    final query = _db.select(_db.notes)
      ..orderBy([
        (n) => OrderingTerm.asc(n.page),
        (n) => OrderingTerm.asc(n.createdAt),
      ]);
    if (documentId != null) query.where((n) => n.documentId.equals(documentId));
    if (itemId != null) query.where((n) => n.itemId.equals(itemId));
    return query;
  }

  static Note _toNote(NoteRow row) => Note(
    id: row.id,
    body: row.body,
    documentId: row.documentId,
    page: row.page,
    startMs: row.startMs,
    endMs: row.endMs,
    region:
        row.left == null ||
            row.top == null ||
            row.right == null ||
            row.bottom == null
        ? null
        : NormalizedRect(row.left!, row.top!, row.right!, row.bottom!),
    snapshot: row.snapshot,
    itemId: row.itemId,
    ink: row.ink == null ? null : InkDrawing.decode(row.ink!),
    reviewRating: row.reviewRating,
    createdAt: row.createdAt.toUtc(),
    updatedAt: row.updatedAt.toUtc(),
  );

  static NoteRow _noteRow(Note n) => NoteRow(
    id: n.id,
    body: n.body,
    documentId: n.documentId,
    page: n.page,
    startMs: n.startMs,
    endMs: n.endMs,
    left: n.region?.left,
    top: n.region?.top,
    right: n.region?.right,
    bottom: n.region?.bottom,
    snapshot: n.snapshot,
    itemId: n.itemId,
    ink: n.ink == null || n.ink!.isEmpty ? null : n.ink!.encode(),
    reviewRating: n.reviewRating,
    createdAt: n.createdAt.toUtc(),
    updatedAt: n.updatedAt.toUtc(),
  );

  static Uint8List _packFingerprints(List<Uint8List> fingerprints) {
    final builder = BytesBuilder(copy: false);
    for (final f in fingerprints) {
      builder.add(f);
    }
    return builder.takeBytes();
  }

  static List<Uint8List> _unpackFingerprints(Uint8List packed, int pageCount) {
    if (pageCount == 0 || packed.isEmpty) return const [];
    final size = packed.length ~/ pageCount;
    return [
      for (var i = 0; i < pageCount; i++)
        Uint8List.sublistView(packed, i * size, (i + 1) * size),
    ];
  }

  static SourceDocument _toDocument(DocumentRow row) => SourceDocument(
    id: row.id,
    title: row.title,
    kind: row.kind,
    url: row.url,
    pageCount: row.pageCount,
    contentHash: row.contentHash,
    importedAt: row.importedAt.toUtc(),
    version: row.version,
    fingerprints: _unpackFingerprints(row.fingerprints, row.pageCount),
    newPages: (jsonDecode(row.newPages) as List).cast<int>(),
    lastPage: row.lastPage,
  );

  static Anchor _toAnchor(AnchorRow row) => Anchor(
    id: row.id,
    itemId: row.itemId,
    documentId: row.documentId,
    role: row.role,
    page: row.page,
    startMs: row.startMs,
    endMs: row.endMs,
    region:
        row.left == null ||
            row.top == null ||
            row.right == null ||
            row.bottom == null
        ? null
        : NormalizedRect(row.left!, row.top!, row.right!, row.bottom!),
    textSnippet: row.textSnippet,
    snapshot: row.snapshot,
    needsReview: row.needsReview,
    createdAt: row.createdAt.toUtc(),
  );

  static AnchorRow _anchorRow(Anchor a) => AnchorRow(
    id: a.id,
    itemId: a.itemId,
    documentId: a.documentId,
    role: a.role,
    page: a.page,
    startMs: a.startMs,
    endMs: a.endMs,
    left: a.region?.left,
    top: a.region?.top,
    right: a.region?.right,
    bottom: a.region?.bottom,
    textSnippet: a.textSnippet,
    snapshot: a.snapshot,
    needsReview: a.needsReview,
    createdAt: a.createdAt.toUtc(),
  );

  static String? _blankToNull(String? text) =>
      text == null || text.trim().isEmpty ? null : text.trim();

  static KnowledgeNode _toNode(NodeRow row) => KnowledgeNode(
    id: row.id,
    parentId: row.parentId,
    title: row.title,
    sortIndex: row.sortIndex,
    curriculumKey: row.curriculumKey,
    origin: row.origin,
    createdAt: row.createdAt.toUtc(),
    board:
        row.boardX == null ||
            row.boardY == null ||
            row.boardWidth == null ||
            row.boardHeight == null
        ? null
        : BoardRect(
            row.boardX!,
            row.boardY!,
            row.boardWidth!,
            row.boardHeight!,
          ),
  );

  static KnowledgeItem _toItem(ItemRow row) => KnowledgeItem(
    id: row.id,
    nodeId: row.nodeId,
    kind: row.kind,
    title: row.title,
    body: row.body,
    level: row.level,
    autoExercise: row.autoExercise,
    sortIndex: row.sortIndex,
    suspended: row.suspended,
    createdAt: row.createdAt.toUtc(),
    updatedAt: row.updatedAt.toUtc(),
    scheduling: SchedulingState(
      phase: row.phase,
      step: row.step,
      stability: row.stability,
      difficulty: row.difficulty,
      due: row.due?.toUtc(),
      lastReview: row.lastReview?.toUtc(),
      reps: row.reps,
      lapses: row.lapses,
    ),
    boardPosition: row.boardX == null || row.boardY == null
        ? null
        : BoardPoint(row.boardX!, row.boardY!),
    boardSize: row.boardWidth == null || row.boardHeight == null
        ? null
        : (width: row.boardWidth!, height: row.boardHeight!),
    isModel: row.isModel,
  );

  static ItemsCompanion _itemCompanion(KnowledgeItem item) =>
      _schedulingCompanion(item.scheduling).copyWith(
        id: Value(item.id),
        nodeId: Value(item.nodeId),
        kind: Value(item.kind),
        title: Value(item.title),
        body: Value(item.body),
        level: Value(item.level),
        autoExercise: Value(item.autoExercise),
        sortIndex: Value(item.sortIndex),
        suspended: Value(item.suspended),
        createdAt: Value(item.createdAt),
        updatedAt: Value(item.updatedAt),
        boardX: Value(item.boardPosition?.x),
        boardY: Value(item.boardPosition?.y),
        boardWidth: Value(item.boardSize?.width),
        boardHeight: Value(item.boardSize?.height),
        isModel: Value(item.isModel),
      );

  static ItemsCompanion _schedulingCompanion(SchedulingState s) =>
      ItemsCompanion(
        phase: Value(s.phase),
        step: Value(s.step),
        stability: Value(s.stability),
        difficulty: Value(s.difficulty),
        due: Value(s.due?.toUtc()),
        lastReview: Value(s.lastReview?.toUtc()),
        reps: Value(s.reps),
        lapses: Value(s.lapses),
      );
}

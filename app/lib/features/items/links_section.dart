import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import '../../app/app_scope.dart';
import '../../ui/dialogs.dart';
import '../documents/pickers.dart';
import '../trees/node_picker.dart';
import 'prerequisites_section.dart';

/// Carte modèle, liens « cas de » et « voir aussi » d'une connaissance :
/// un modèle liste ses cas ; une carte ordinaire, ses modèles ; toutes,
/// leurs « voir aussi ».
class ModelLinksSection extends StatefulWidget {
  const ModelLinksSection({super.key, required this.item});

  final KnowledgeItem item;

  @override
  State<ModelLinksSection> createState() => _ModelLinksSectionState();
}

class _ModelLinksSectionState extends State<ModelLinksSection> {
  Stream<List<ItemLink>>? _links;
  Stream<List<KnowledgeItem>>? _items;
  Stream<List<KnowledgeNode>>? _nodes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    _links ??= store.watchLinks();
    _items ??= store.watchItems();
    _nodes ??= store.watchNodes();
  }

  /// Bascule « Carte modèle ». Retirer le statut supprime les liens « cas
  /// de » vers la carte : confirmation demandée, puis « Annuler ».
  Future<void> _setModel(bool value) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    if (!value) {
      final cases = (await store.links())
          .where(
            (l) => l.type == ItemLinkType.caseOf && l.toId == widget.item.id,
          )
          .length;
      if (cases > 0) {
        if (!mounted) return;
        final ok = await confirmDestructive(
          context,
          title: 'Retirer le statut de modèle ?',
          message: cases == 1
              ? 'Retirer le statut de modèle supprimera 1 lien « cas de ».'
              : 'Retirer le statut de modèle supprimera $cases liens '
                    '« cas de ».',
          confirm: 'Retirer',
        );
        if (!ok) return;
      }
    }
    final result = await store.setModel(widget.item.id, value);
    if (result.removed > 0) {
      showUndoSnackBar(
        messenger,
        message: result.removed == 1
            ? 'Statut de modèle retiré, 1 lien « cas de » supprimé'
            : 'Statut de modèle retiré, ${result.removed} liens « cas de » '
                  'supprimés',
        onUndo: () => store.undoDeletion(result.undo),
      );
    }
  }

  /// Ajoute un lien de [type] avec une connaissance choisie : [incoming] :
  /// la connaissance choisie pointe vers celle-ci (un cas de ce modèle).
  Future<void> _add(
    ItemLinkType type, {
    required String title,
    required Set<String> linked,
    bool incoming = false,
  }) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final picked = await pickItem(
      context,
      title: title,
      exclude: {widget.item.id, ...linked},
    );
    if (picked == null) return;
    try {
      await store.addLink(
        incoming
            ? (fromId: picked.id, toId: widget.item.id, type: type)
            : (fromId: widget.item.id, toId: picked.id, type: type),
      );
    } on ArgumentError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('${e.message}')));
    }
  }

  Future<void> _remove(KnowledgeItem other, ItemLink link) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final deletion = await store.removeLink(link);
    showUndoSnackBar(
      messenger,
      message: 'Lien retiré : « ${other.title} »',
      onUndo: () => store.undoDeletion(deletion),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ItemLink>>(
      stream: _links,
      builder: (context, links) => StreamBuilder<List<KnowledgeItem>>(
        stream: _items,
        builder: (context, items) => StreamBuilder<List<KnowledgeNode>>(
          stream: _nodes,
          builder: (context, nodes) {
            if (!links.hasData || !items.hasData || !nodes.hasData) {
              return const SizedBox(height: 48);
            }
            final byId = {for (final i in items.data!) i.id: i};
            final nodeById = {for (final n in nodes.data!) n.id: n};
            final id = widget.item.id;
            final item = byId[id] ?? widget.item;
            final linkTo = <String, ItemLink>{};
            List<KnowledgeItem> others(bool Function(ItemLink) keep) {
              final result = <KnowledgeItem>[];
              for (final l in links.data!) {
                if (!l.touches(id) || !keep(l)) continue;
                final other = byId[l.other(id)];
                if (other == null) continue;
                linkTo['${l.type.name} ${other.id}'] = l;
                result.add(other);
              }
              return result..sort((a, b) => a.title.compareTo(b.title));
            }

            final cases = others(
              (l) => l.type == ItemLinkType.caseOf && l.toId == id,
            );
            final models = others(
              (l) => l.type == ItemLinkType.caseOf && l.fromId == id,
            );
            final seeAlso = others((l) => l.type == ItemLinkType.seeAlso);
            String path(KnowledgeItem i) => nodePath(nodeById, i.nodeId);
            ItemLink linkOf(ItemLinkType type, KnowledgeItem other) =>
                linkTo['${type.name} ${other.id}']!;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Carte modèle'),
                  subtitle: const Text(
                    'Un modèle commun à plusieurs notions (oscillateur '
                    'harmonique, conservation du flux…)',
                  ),
                  value: item.isModel,
                  onChanged: _setModel,
                ),
                if (item.isModel) ...[
                  const SizedBox(height: 8),
                  LinkList(
                    label: 'Cas de ce modèle',
                    empty: 'Aucun système relié à ce modèle.',
                    items: cases,
                    path: path,
                    onRemove: (o) => _remove(o, linkOf(ItemLinkType.caseOf, o)),
                    addLabel: 'Cas',
                    onAdd: () => _add(
                      ItemLinkType.caseOf,
                      title: 'Un cas de « ${item.title} »',
                      linked: {for (final i in cases) i.id},
                      incoming: true,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                LinkList(
                  label: 'Cas de (modèles)',
                  empty: 'Ce n\'est le cas d\'aucun modèle.',
                  items: models,
                  path: path,
                  onRemove: (o) => _remove(o, linkOf(ItemLinkType.caseOf, o)),
                  addLabel: 'Modèle',
                  onAdd: () => _add(
                    ItemLinkType.caseOf,
                    title: 'De quel modèle est-ce un cas ?',
                    linked: {for (final i in models) i.id},
                  ),
                ),
                const SizedBox(height: 8),
                LinkList(
                  label: 'Voir aussi',
                  empty: 'Aucun lien « voir aussi ».',
                  items: seeAlso,
                  path: path,
                  onRemove: (o) => _remove(o, linkOf(ItemLinkType.seeAlso, o)),
                  addLabel: 'Voir aussi',
                  onAdd: () => _add(
                    ItemLinkType.seeAlso,
                    title: 'Voir aussi',
                    linked: {for (final i in seeAlso) i.id},
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

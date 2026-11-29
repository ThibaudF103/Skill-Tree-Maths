import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import '../../app/app_scope.dart';
import '../../app/resume.dart';
import '../../ui/dialogs.dart';
import '../../ui/item_glyph.dart';
import '../../ui/labels.dart';
import '../../ui/math_text.dart';
import '../board/lesson_actions.dart';
import '../notes/note_page.dart';
import '../notes/note_split.dart';
import '../trees/node_picker.dart';
import 'anchors_section.dart';
import 'item_editor.dart';
import 'links_section.dart';
import 'prerequisites_section.dart';

/// Fiche d'une connaissance : contenu, état de révision, historique.
class ItemDetailPage extends StatefulWidget {
  const ItemDetailPage({super.key, required this.itemId});

  final String itemId;

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  Stream<List<KnowledgeItem>>? _items;
  Stream<List<KnowledgeNode>>? _nodes;
  Future<List<ReviewRecord>>? _history;

  /// Note ouverte sous la fiche (écran partagé).
  String? _openNote;

  /// Reprise au lancement : la fiche reste à rouvrir tant qu'on ne la
  /// quitte pas.
  ResumeTracker? _resume;
  Object? _resumeToken;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    if (_resume == null && scope.resume != null) {
      _resume = scope.resume;
      _resumeToken = _resume!.open(OpenPage.item(widget.itemId));
    }
    final store = scope.store;
    _items ??= store.watchItems();
    _nodes ??= store.watchNodes();
    _history ??= store.history(widget.itemId);
  }

  @override
  void dispose() {
    if (_resumeToken != null) _resume!.close(_resumeToken!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<KnowledgeItem>>(
      stream: _items,
      builder: (context, snapshot) {
        final titles = {
          for (final i in snapshot.data ?? const <KnowledgeItem>[])
            i.id: i.title,
        };
        final item = snapshot.data
            ?.where((i) => i.id == widget.itemId)
            .firstOrNull;
        if (item == null) {
          return Scaffold(
            appBar: AppBar(),
            body: snapshot.hasData
                ? const Center(child: Text('Connaissance supprimée'))
                : const Center(child: CircularProgressIndicator()),
          );
        }
        return _buildItem(context, item, titles);
      },
    );
  }

  /// [titles] : titre de chaque connaissance, pour les révisions
  /// implicites (« via … »).
  Widget _buildItem(
    BuildContext context,
    KnowledgeItem item,
    Map<String, String> titles,
  ) {
    final scope = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(item.typeLabel),
        actions: [
          IconButton(
            tooltip: 'Modifier',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () =>
                showItemEditor(context, nodeId: item.nodeId, item: item),
          ),
          PopupMenuButton<String>(
            onSelected: (action) async {
              switch (action) {
                case 'move':
                  final node = await pickNode(
                    context,
                    title: 'Déplacer « ${item.title} » dans…',
                    initialId: item.nodeId,
                  );
                  if (node != null && node.id != item.nodeId) {
                    await scope.store.moveItem(item.id, nodeId: node.id);
                  }
                case 'suspend':
                  await scope.store.updateItem(
                    item.id,
                    suspended: !item.suspended,
                  );
                case 'delete':
                  // Pas de confirmation : « Annuler » rétablit tout
                  // (historique, liens, notes), même après avoir quitté la
                  // fiche.
                  final messenger = ScaffoldMessenger.of(context);
                  final deletion = await scope.store.deleteItem(item.id);
                  if (context.mounted) Navigator.pop(context);
                  showUndoSnackBar(
                    messenger,
                    message: 'Connaissance supprimée : « ${item.title} »',
                    onUndo: () => scope.store.undoDeletion(deletion),
                  );
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'move', child: Text('Déplacer vers…')),
              PopupMenuItem(
                value: 'suspend',
                child: Text(
                  item.suspended ? 'Reprendre les révisions' : 'Suspendre',
                ),
              ),
              const PopupMenuItem(value: 'delete', child: Text('Supprimer')),
            ],
          ),
        ],
      ),
      body: NoteSplit(
        title: const Text('Note'),
        onClose: () => setState(() => _openNote = null),
        note: _openNote == null
            ? null
            : LiveNoteEditor(
                key: ValueKey(_openNote),
                noteId: _openNote!,
                onDeleted: () => setState(() => _openNote = null),
              ),
        content: _content(context, item, titles),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    KnowledgeItem item,
    Map<String, String> titles,
  ) {
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    final s = item.scheduling;
    final stage = GrowthStage.of(s);
    final r = scope.scheduler.retrievability(s, now);
    final mastery = scope.mastery.of(s, r);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Chemin dans l'arbre, à jour après un déplacement.
                StreamBuilder<List<KnowledgeNode>>(
                  stream: _nodes,
                  builder: (context, snapshot) => Text(
                    nodePath({
                      for (final n in snapshot.data ?? <KnowledgeNode>[])
                        n.id: n,
                    }, item.nodeId),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    ItemGlyph(family: item.kind.family, stage: stage, size: 48),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        item.title,
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
                if (item.body != null) ...[
                  const SizedBox(height: 20),
                  SelectionArea(
                    child: MathText(
                      item.body!,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ],
                const SizedBox(height: 28),
                _Section(
                  title: 'Recto / verso',
                  child: AnchorsSection(item: item),
                ),
                // Les notes (verso rédigé) juste après le recto.
                const SizedBox(height: 28),
                _Section(
                  title: 'Notes',
                  child: ItemNotesSection(
                    item: item,
                    onOpen: (id) => setState(() => _openNote = id),
                  ),
                ),
                const SizedBox(height: 28),
                _Section(
                  title: 'Prérequis (« s\'appuie sur »)',
                  child: PrerequisitesSection(item: item),
                ),
                const SizedBox(height: 28),
                _Section(
                  title: item.isModel
                      ? 'Modèle : ses cas, « voir aussi »'
                      : 'Modèles et « voir aussi »',
                  child: ModelLinksSection(item: item),
                ),
                const SizedBox(height: 28),
                _Section(
                  title: 'Leçons',
                  child: LessonsSection(item: item),
                ),
                const SizedBox(height: 28),
                _Section(
                  title: 'Progression',
                  child: Wrap(
                    spacing: 32,
                    runSpacing: 16,
                    children: [
                      _Fact('Stade', stage.label),
                      _Fact('Maîtrise', '${(mastery * 100).round()} %'),
                      _Fact('Phase', s.phase.label),
                      if (item.suspended)
                        const _Fact('Révisions', 'suspendues')
                      else if (s.due != null)
                        _Fact('Prochaine révision', formatDue(s.due!, now)),
                      if (s.lastReview != null)
                        _Fact(
                          'Dernière révision',
                          formatDate(s.lastReview!, now: now),
                        ),
                      if (s.stability != null)
                        _Fact(
                          'Stabilité',
                          '${s.stability!.toStringAsFixed(1)} j',
                        ),
                      if (s.difficulty != null)
                        _Fact(
                          'Difficulté',
                          '${s.difficulty!.toStringAsFixed(1)} / 10',
                        ),
                      if (!s.isNew)
                        _Fact('Rappel estimé', '${(r * 100).round()} %'),
                      _Fact('Révisions', '${s.reps}'),
                      if (s.lapses > 0) _Fact('Oublis', '${s.lapses}'),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                _Section(
                  title: 'Historique',
                  child: FutureBuilder<List<ReviewRecord>>(
                    future: _history,
                    builder: (context, snapshot) {
                      final history = snapshot.data;
                      if (history == null) return const SizedBox.shrink();
                      if (history.isEmpty) {
                        return Text(
                          'Pas encore révisée.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final record in history.reversed)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                record.impliedBy == null
                                    ? record.rating.label
                                    : '${record.rating.label} · via '
                                          '« ${titles[record.impliedBy] ?? 'connaissance supprimée'} »',
                              ),
                              subtitle: Text(
                                formatDate(record.reviewedAt, now: now),
                              ),
                              trailing: record.after.due == null
                                  ? null
                                  : Text(
                                      '→ ${formatDate(record.after.due!, now: now)}',
                                    ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        const Divider(),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
        const SizedBox(height: 2),
        Text(value, style: theme.textTheme.titleSmall),
      ],
    );
  }
}

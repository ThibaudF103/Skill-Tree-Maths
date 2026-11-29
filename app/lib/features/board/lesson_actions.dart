import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import '../../app/app_scope.dart';
import '../../ui/dialogs.dart';
import '../review/reviews_page.dart';

/// Demande le nom d'un nouveau tableau de leçon et le crée.
Future<Lesson?> createLessonDialog(BuildContext context) async {
  final store = AppScope.of(context).store;
  final name = await askName(
    context,
    title: 'Nouvelle leçon',
    hint: 'LP 12 : Ondes acoustiques',
    confirm: 'Créer',
  );
  if (name == null) return null;
  return store.createLesson(name);
}

/// Choisit un tableau de leçon (ou en crée un) ; [exclude] : déjà choisis.
Future<Lesson?> pickLesson(
  BuildContext context, {
  String title = 'Ajouter à quelle leçon ?',
  Set<String> exclude = const {},
}) async {
  final lessons = await AppScope.of(context).store.lessons();
  if (!context.mounted) return null;
  final picked = await showDialog<Object>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final l in lessons)
          if (!exclude.contains(l.id))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, l),
              child: ListTile(
                leading: const Icon(Icons.co_present_outlined),
                title: Text(l.title),
                subtitle: l.description == null ? null : Text(l.description!),
              ),
            ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'new'),
          child: const ListTile(
            leading: Icon(Icons.add),
            title: Text('Nouvelle leçon…'),
          ),
        ),
      ],
    ),
  );
  if (picked is Lesson) return picked;
  if (picked == 'new' && context.mounted) return createLessonDialog(context);
  return null;
}

/// « Réviser cette leçon » : une séance limitée à ses cartes (la file
/// ciblée habituelle).
Future<void> reviewLesson(BuildContext context, Lesson lesson) async {
  final store = AppScope.of(context).store;
  final messenger = ScaffoldMessenger.of(context);
  final ids = {for (final r in await store.lessonRefs(lesson.id)) r.itemId};
  final all = await store.allItems();
  if (!context.mounted) return;
  final queue = await loadReviewQueue(context, [
    for (final i in all)
      if (ids.contains(i.id)) i,
  ], all);
  if (!context.mounted) return;
  if (queue.isEmpty) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Rien à réviser dans « ${lesson.title} » pour le moment.',
        ),
      ),
    );
    return;
  }
  startReviewSession(context, queue);
}

/// Les leçons qui contiennent la carte [item] : ajouter, retirer (avec
/// « Annuler »). La carte, elle, reste dans sa région.
class LessonsSection extends StatefulWidget {
  const LessonsSection({super.key, required this.item});

  final KnowledgeItem item;

  @override
  State<LessonsSection> createState() => _LessonsSectionState();
}

class _LessonsSectionState extends State<LessonsSection> {
  Stream<List<Lesson>>? _lessons;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lessons ??= AppScope.of(context).store.watchLessonsOf(widget.item.id);
  }

  Future<void> _add(Set<String> present) async {
    final store = AppScope.of(context).store;
    final lesson = await pickLesson(context, exclude: present);
    if (lesson == null) return;
    await store.addLessonRefs(lesson.id, [widget.item.id]);
  }

  Future<void> _remove(Lesson lesson) async {
    final store = AppScope.of(context).store;
    final messenger = ScaffoldMessenger.of(context);
    final deletion = await store.removeLessonRef(lesson.id, widget.item.id);
    showUndoSnackBar(
      messenger,
      message: 'Retirée de « ${lesson.title} »',
      onUndo: () => store.undoDeletion(deletion),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<List<Lesson>>(
      stream: _lessons,
      builder: (context, snapshot) {
        final lessons = snapshot.data ?? const <Lesson>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    lessons.isEmpty
                        ? 'Dans aucune leçon.'
                        : 'Dans ${lessons.length} leçon(s)',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _add({for (final l in lessons) l.id}),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Leçon'),
                ),
              ],
            ),
            for (final l in lessons)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.co_present_outlined),
                title: Text(l.title),
                trailing: IconButton(
                  tooltip: 'Retirer de la leçon',
                  icon: const Icon(Icons.link_off),
                  onPressed: () => _remove(l),
                ),
              ),
          ],
        );
      },
    );
  }
}

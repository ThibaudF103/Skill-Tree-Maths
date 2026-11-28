import 'package:flutter/material.dart';
import 'package:verger_core/verger_core.dart';

import '../../app/app_scope.dart';
import '../../ui/item_glyph.dart';
import '../../ui/labels.dart';
import '../../ui/math_text.dart';
import '../notes/ink_view.dart';
import '../trees/node_picker.dart';

/// Choix faits pour une connaissance créée depuis une écriture (tableau ou
/// note) : titre facultatif, type, nœud.
typedef WrittenItemChoice = ({String title, ItemKind kind, String nodeId});

/// Demande titre (facultatif), type et branche d'une connaissance dont la
/// partie écrite est [ink] ou [text] (montrée en aperçu). [nodeId] :
/// branche proposée (« Non classées » si elle n'existe pas encore).
Future<WrittenItemChoice?> showWrittenItemDialog(
  BuildContext context, {
  required String nodeId,
  InkDrawing? ink,
  String? text,
}) => showDialog<WrittenItemChoice>(
  context: context,
  builder: (_) => _WrittenItemDialog(nodeId: nodeId, ink: ink, text: text),
);

class _WrittenItemDialog extends StatefulWidget {
  const _WrittenItemDialog({required this.nodeId, this.ink, this.text});

  final String nodeId;
  final InkDrawing? ink;
  final String? text;

  @override
  State<_WrittenItemDialog> createState() => _WrittenItemDialogState();
}

class _WrittenItemDialogState extends State<_WrittenItemDialog> {
  final _title = TextEditingController();
  var _kind = ItemKind.definition;
  late String _nodeId = widget.nodeId;
  String _nodeTitle = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_nodeTitle.isEmpty) _loadTitle();
  }

  Future<void> _loadTitle() async {
    final node = await AppScope.of(context).store.node(_nodeId);
    if (!mounted) return;
    setState(() => _nodeTitle = node?.title ?? KnowledgeNode.unsortedTitle);
  }

  Future<void> _changeNode() async {
    final node = await pickNode(
      context,
      title: 'Dans quelle branche ?',
      initialId: _nodeId,
    );
    if (node == null || !mounted) return;
    setState(() {
      _nodeId = node.id;
      _nodeTitle = node.title;
    });
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _create() => Navigator.pop<WrittenItemChoice>(context, (
    title: _title.text.trim(),
    kind: _kind,
    nodeId: _nodeId,
  ));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = widget.ink;
    final text = widget.text;
    return AlertDialog(
      title: const Text('Créer une connaissance'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.account_tree_outlined, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Dans « $_nodeTitle »',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: _changeNode,
                    child: const Text('Changer'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SegmentedButton<ItemFamily>(
                segments: [
                  for (final f in ItemFamily.values)
                    ButtonSegment(
                      value: f,
                      label: Text(f.label),
                      icon: ItemGlyph(
                        family: f,
                        stage: GrowthStage.mature,
                        size: 20,
                      ),
                    ),
                ],
                selected: {_kind.family},
                showSelectedIcon: false,
                onSelectionChanged: (selection) => setState(() {
                  _kind = switch (selection.first) {
                    ItemFamily.definition => ItemKind.definition,
                    ItemFamily.statement => ItemKind.statement,
                    ItemFamily.exercise => ItemKind.exercise,
                  };
                }),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Titre (facultatif)',
                  hintText: 'Oscillateur harmonique',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 12),
              Text('Partie écrite', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: ink != null && !ink.isEmpty
                      ? InkView(ink: ink)
                      : MathText(text ?? ''),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _create, child: const Text('Créer')),
      ],
    );
  }
}

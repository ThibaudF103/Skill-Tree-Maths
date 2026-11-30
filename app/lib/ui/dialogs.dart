import 'package:flutter/material.dart';

/// Demande un nom (création ou renommage). Renvoie `null` si annulé.
Future<String?> askName(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String confirm = 'Valider',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      title: title,
      initial: initial,
      hint: hint,
      confirm: confirm,
    ),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.confirm,
  });

  final String title;
  final String initial;
  final String hint;
  final String confirm;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isNotEmpty) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirm)),
      ],
    );
  }
}

/// Demande confirmation d'une action destructrice.
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String message,
  String confirm = 'Supprimer',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Annonce avec une action (« Annuler », « Ouvrir »…), la seule façon d'en
/// montrer une dans l'application : elle remplace l'annonce en cours et
/// disparaît d'elle-même après [duration] (une action la ferait sinon
/// persister jusqu'à un geste), avec une croix pour la fermer.
void showActionSnackBar(
  ScaffoldMessengerState messenger, {
  required Widget content,
  required String label,
  required VoidCallback onPressed,
  Duration duration = const Duration(seconds: 6),
}) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: content,
        persist: false,
        duration: duration,
        showCloseIcon: true,
        action: SnackBarAction(label: label, onPressed: onPressed),
      ),
    );
}

/// Annonce une suppression déjà faite, avec « Annuler » pour la défaire
/// ([onUndo]). [messenger] est pris avant de quitter la page, pour que
/// l'annonce survive à la page.
void showUndoSnackBar(
  ScaffoldMessengerState messenger, {
  required String message,
  required Future<void> Function() onUndo,
}) => showActionSnackBar(
  messenger,
  content: Text(message),
  label: 'Annuler',
  duration: const Duration(seconds: 8),
  onPressed: () async {
    try {
      await onUndo();
    } on StateError catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Impossible d\'annuler : ${e.message}')),
      );
    } catch (e) {
      // Pas d'erreur technique (SQL…) à l'écran.
      debugPrint('Annulation impossible : $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('Impossible d\'annuler.')),
      );
    }
  },
);

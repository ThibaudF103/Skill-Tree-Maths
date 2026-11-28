import 'package:flutter/widgets.dart';

/// Connaissance à montrer sur le tableau (« Voir sur le tableau ») : l'accueil
/// passe à l'onglet « Tableau », qui se centre sur sa carte puis remet la
/// demande à `null`.
final boardFocus = ValueNotifier<String?>(null);

/// Revient à l'accueil et demande le tableau centré sur la carte [itemId].
/// Le navigateur est pris d'avance : l'appel vient souvent d'un bandeau
/// dont la page a pu disparaître.
void showOnBoard(NavigatorState navigator, String itemId) {
  navigator.popUntil((route) => route.isFirst);
  boardFocus.value = itemId;
}

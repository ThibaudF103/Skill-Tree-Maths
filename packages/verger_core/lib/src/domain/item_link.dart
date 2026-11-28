/// Types de liens entre connaissances (cartes du tableau).
enum ItemLinkType {
  /// « S'appuie sur » : la connaissance a besoin de la cible (graphe sans
  /// cycle, voir `PrerequisiteGraph`).
  prerequisite,

  /// « Cas de » : la connaissance est un cas du modèle cible (oscillateur
  /// harmonique, équation de d'Alembert…). La cible est une carte modèle.
  caseOf,

  /// « Voir aussi » : lien libre et symétrique.
  seeAlso,
}

/// Lien de [fromId] vers [toId]. Un « voir aussi » est symétrique : il est
/// rangé avec le plus petit identifiant en premier (voir `normalized`).
typedef ItemLink = ({String fromId, String toId, ItemLinkType type});

extension ItemLinks on ItemLink {
  /// Forme canonique : un « voir aussi » ne dépend pas du sens.
  ItemLink get normalized =>
      type == ItemLinkType.seeAlso && fromId.compareTo(toId) > 0
      ? (fromId: toId, toId: fromId, type: type)
      : this;

  /// Vrai si le lien touche [itemId].
  bool touches(String itemId) => fromId == itemId || toId == itemId;

  /// L'autre bout du lien, vu depuis [itemId].
  String other(String itemId) => fromId == itemId ? toId : fromId;
}

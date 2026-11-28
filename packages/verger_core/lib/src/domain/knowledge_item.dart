import '../board/board_geometry.dart';
import 'item_kind.dart';
import 'scheduling_state.dart';

/// Connaissance que l'utilisateur a décidé d'apprendre, rattachée à un nœud.
final class KnowledgeItem {
  const KnowledgeItem({
    required this.id,
    required this.nodeId,
    required this.kind,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.body,
    this.level,
    this.autoExercise,
    this.sortIndex = 0,
    this.suspended = false,
    this.scheduling = SchedulingState.initial,
    this.boardPosition,
    this.boardSize,
    this.isModel = false,
  });

  final String id;
  final String nodeId;
  final ItemKind kind;
  final String title;

  /// Contenu textuel facultatif (énoncé, remarques).
  final String? body;

  /// Difficulté d'un exercice, facultative (nulle pour les autres types).
  final ExerciseLevel? level;

  /// Modèle d'exercice paramétré corrigé automatiquement (source JSON, voir
  /// `ExerciseTemplate`), facultatif : la révision tire alors un énoncé
  /// et note d'après les réponses.
  final String? autoExercise;

  /// Position parmi les connaissances du même nœud.
  final int sortIndex;

  /// Exclue des révisions sans être supprimée.
  final bool suspended;
  final SchedulingState scheduling;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Coin supérieur gauche de la carte sur le tableau ; `null` tant qu'elle
  /// n'est pas placée. Sa taille découle du contenu (fixe pour l'instant).
  final BoardPoint? boardPosition;

  /// Taille de la carte, tirée de sa partie écrite (écriture manuscrite) ;
  /// `null` : taille par défaut.
  final BoardSize? boardSize;

  /// Carte « modèle » : un modèle mathématique commun à plusieurs notions
  /// (oscillateur harmonique, conservation du flux…), cible des liens
  /// « cas de ». Indépendant du type (définition, énoncé…).
  final bool isModel;
}

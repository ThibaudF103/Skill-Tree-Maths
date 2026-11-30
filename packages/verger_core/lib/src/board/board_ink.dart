import '../domain/ink.dart';
import 'board_geometry.dart';

/// Trait libre sur le tableau (écriture au stylet pas encore transformée en
/// carte). Le trait est enregistré par rapport à son coin [origin] (en
/// unités du tableau) : ses coordonnées restent petites, comme celles
/// d'une note.
final class BoardStroke {
  const BoardStroke({
    required this.id,
    required this.origin,
    required this.stroke,
    required this.createdAt,
    this.lessonId,
  });

  /// Trait donné en coordonnées du tableau, ramené à son coin.
  factory BoardStroke.fromAbsolute(
    String id,
    InkStroke absolute,
    DateTime createdAt, {
    String? lessonId,
  }) {
    final b = absolute.bounds;
    return BoardStroke(
      id: id,
      origin: BoardPoint(b.left, b.top),
      stroke: absolute.translate(-b.left, -b.top),
      createdAt: createdAt,
      lessonId: lessonId,
    );
  }

  /// Tableau de leçon où le trait est écrit ; `null` : tableau principal.
  final String? lessonId;

  final String id;
  final BoardPoint origin;

  /// Trait relatif à [origin].
  final InkStroke stroke;
  final DateTime createdAt;

  /// Trait en coordonnées du tableau.
  InkStroke get absolute => stroke.translate(origin.x, origin.y);

  /// Rectangle englobant, en coordonnées du tableau.
  BoardRect get bounds {
    final b = stroke.bounds;
    return BoardRect(
      origin.x + b.left,
      origin.y + b.top,
      b.right - b.left,
      b.bottom - b.top,
    );
  }
}

/// Trait [stroke] écrit sur le tableau par-dessus une carte, ramené dans
/// les coordonnées de sa partie écrite (la note-verso, sur une page de
/// note). Correspondance fixe, sans mise à l'échelle : le coin de la zone
/// d'écriture de la carte [area] est l'origine de la page de note, une
/// unité du tableau vaut une unité de page. Le trait reste ainsi
/// exactement où il a été tracé, et en ajouter un ne déplace rien. Les
/// points sont gardés tels quels (l'affichage découpe à la zone).
InkStroke strokeIntoCard(InkStroke stroke, BoardRect area) =>
    stroke.translate(-area.x, -area.y);

/// Vrai si [stroke] (coordonnées de page) peut entrer dans une note :
/// exactement les bornes que la lecture d'une note accepte
/// (`InkDrawing.fromJson`, page) : x entre -[InkDrawing.pageWidth] et
/// 2 × [InkDrawing.pageWidth], y entre -[InkDrawing.pageWidth] et
/// [InkDrawing.maxHeight], points finis, épaisseur et pression valides.
bool fitsNotePage(InkStroke stroke) =>
    stroke.points.isNotEmpty &&
    stroke.width > 0 &&
    stroke.width <= InkDrawing.maxStrokeWidth &&
    stroke.points.every(
      (p) =>
          p.x >= -InkDrawing.pageWidth &&
          p.x <= 2 * InkDrawing.pageWidth &&
          p.y >= -InkDrawing.pageWidth &&
          p.y <= InkDrawing.maxHeight &&
          p.pressure >= 0 &&
          p.pressure <= 1,
    );

/// Vrai si l'écriture [ink] (coordonnées de page) tient entière dans une
/// zone d'écriture de [width] × [height] montrée à l'échelle 1 depuis son
/// coin. Sinon (un verso écrit dans l'éditeur de notes, une ancienne carte
/// réduite, une écriture trop grande pour une carte) la carte la montre
/// réduite pour la voir en entier, et on n'y écrit pas depuis le tableau :
/// le trait n'atterrirait pas où il a été tracé.
bool inkFitsArea(InkDrawing ink, double width, double height) {
  final b = ink.bounds;
  return b == null ||
      (b.left >= 0 && b.top >= 0 && b.right <= width && b.bottom <= height);
}

# Le tableau — conception

Le Verger passe d'une visualisation en « arbres » à un **tableau blanc
géant**, présenté comme une grande carte mentale. Décision validée ; ce
document fixe le modèle et l'ordre de construction pour les étapes
suivantes.

## Modèle

- **Régions = nœuds de la hiérarchie.** Chapitres, sections,
  sous-sections (`KnowledgeNode`) sont des rectangles imbriqués : la région
  d'un nœud contient celles de ses enfants. Un arbre (nœud racine) est une
  grande région de premier niveau.
- **Cartes = connaissances.** Une connaissance (`KnowledgeItem`) est une
  carte posée dans la région de son nœud. La carte montre le titre / recto ;
  le contenu rédigé (verso) se révèle en révision (recto / verso inchangé).
- **Appartenance par la géométrie** (à partir de l'étape 2) : une carte
  appartient à la plus petite région qui la contient ; déplacer une carte la
  déplace dans l'arbre ; une carte hors de toute région va dans
  « Non classées ».
- **Liens entre cartes** (étape 4) : prérequis, « cas de » (vers des cartes
  « modèle » : oscillateur harmonique, équation de d'Alembert, conservation
  du flux, Fourier…), « voir aussi ».
- Plus tard : cartes-références et tableaux de leçon.
- Les fonctions enseignant (feuilles d'exercices, exercices automatiques)
  restent telles quelles.

## Géométrie

Unités du tableau : pixels logiques au zoom 1, en `double`.

| Élément | Champs (base) | Domaine |
|---|---|---|
| Région d'un nœud | `board_x`, `board_y`, `board_width`, `board_height` | `KnowledgeNode.board` (`BoardRect?`) |
| Carte d'une connaissance | `board_x`, `board_y` | `KnowledgeItem.boardPosition` (`BoardPoint?`) |

- `null` : pas encore placé. La taille d'une carte découle de son contenu ;
  fixe pour l'instant (`BoardLayoutConfig.cardWidth` × `cardHeight`).
- Schéma v11 (v12 : taille des cartes écrites, voir l'étape 3). `VergerStore.saveBoardGeometry` écrit régions et cartes en
  une transaction ; la géométrie se lit sur les nœuds et connaissances.
- Changer une connaissance de nœud (ou déplacer un nœud dans « Arbres »)
  efface sa géométrie (celle de toute la branche pour un nœud) : elle est
  replacée automatiquement dans sa nouvelle région. Une connaissance
  rétablie par « Annuler » revient aussi sans place (une autre carte a pu
  prendre la sienne).
- `VergerStore.watchBoard` lit nœuds et connaissances ensemble : la mise en
  page part toujours d'un instantané cohérent.
- **Sauvegarde JSON** : champ facultatif `board` (`[x, y, l, h]` pour un
  nœud, `[x, y]` pour une carte), sans changer la version d'archive (une
  version plus ancienne l'ignore et refait la mise en page). Les **paquets**
  (`.verger`) et modèles n'emportent pas de géométrie : l'arbre importé est
  mis en page à son arrivée.

## Mise en page automatique (`layoutBoard`, verger_core)

Ne complète que ce qui n'a pas de géométrie, sans bouger ce qui est placé :

- **Sous-arbre neuf** : cartes en grille presque carrée sous le bandeau de
  titre, puis sous-régions rangées par étagères (de gauche à droite, à la
  ligne au-delà d'environ 1,4 × √aire) ; marges et bandeau de titre plus
  haut pour un arbre.
- **Dans une région placée** : nouvelle carte ou sous-région dans le premier
  espace libre (les cartes sur la grille des cartes, ligne par ligne ; les
  sous-régions au premier coin libre), sinon sous le contenu ; la région
  grandit alors (bas, droite si besoin) et pousse vers le bas, avec leur
  contenu, les voisines qu'elle recouvrirait (c'est la voisine déjà placée
  qui s'écarte, la région agrandie ne saute pas).
- **Arbres** : rangés par étagères au premier lancement ; un nouvel arbre se
  place à droite des autres.
- Déterministe (ordre des frères, date de création, identifiant).

À l'ouverture du tableau, la géométrie manquante est calculée et
enregistrée ; ensuite, à chaque changement (flux des nœuds et
connaissances), les nouveaux venus sont placés.

## Étapes

| Étape | Contenu |
|---|---|
| 1 | Tableau en lecture seule généré depuis l'arbre (données prêtes pour l'étape 2) ✅ |
| 2 | Déplacer / redimensionner les régions, glisser les cartes (met l'arbre à jour) ✅ |
| 3 | Créer des cartes au stylet sur le tableau, et depuis les notes ✅ |
| 4 | Liens, cartes « modèle », mise en évidence ✅ |
| 5 | Cartes-références, tableaux de leçon ✅ |
| 6 | Performances, zoom sémantique avancé ✅ |

## Étape 1 (faite)

- Onglet « Tableau » (après « Verger » ; « Arbres » reste). L'onglet retenu
  est mémorisé par un identifiant stable, indépendant de l'ordre affiché.
- Toile infinie (`GraphViewer` : molette, Ctrl + molette, pavé tactile,
  pincer) ; régions en rectangles arrondis titrés (profondeur = poids
  visuel, couleur tirée de l'arbre), cartes arrondies avec titre (`MathText`)
  et couleur de maîtrise (mêmes règles que l'arbre de compétences).
- **Performances** : seuls les régions et cartes qui touchent la zone
  visible (plus une marge d'un huitième de la vue) sont construites, soit
  environ deux fois la zone visible ; la zone est arrondie à une grille pour
  ne reconstruire qu'en changeant de case ou de palier de zoom. Cartes
  légères (pas de `Material` ni d'ombre).
- **Zoom sémantique** : de loin, titres des régions en grand et cartes en
  simples blocs colorés (un seul peintre) ; à mi-distance, titres des cartes
  en texte simple ; de près, rendu LaTeX.
- Toucher une carte ouvre sa fiche ; toucher un titre de région ouvre le
  nœud ; « Recentrer » cadre tout ; la vue (zoom, décalage) est retenue
  dans les réglages.

## Étape 2 (faite) : éditer la géométrie

Le tableau décide des places, l'arbre de la hiérarchie ; un geste met les
deux à jour ensemble.

- **Mode « Édition »** (puce en haut à droite, désactivée par défaut). Un
  doigt (ou la souris) sur une carte, un bandeau de titre ou une poignée
  déplace l'élément ; sur le vide, il déplace la vue ; deux doigts pincent
  et déplacent toujours la vue (un deuxième doigt annule le geste en
  cours). La vue est figée pendant le geste. Le glissé commence au même
  seuil que le toucher renonce (18 px au doigt ou au stylet) : un toucher
  ouvre la fiche ou le nœud, un glissé déplace sans rien ouvrir. Pas de
  nouveau geste tant que le précédent s'enregistre.
- **Carte** : déposée dans une région, elle rejoint le nœud de la région la
  plus profonde sous le doigt (changement de nœud : historique et état de
  révision intacts), à la position déposée aimantée sur une grille de 8,
  poussée vers la place libre la plus proche. Hors de toute région : dans
  « Non classées ». La région d'arrivée est mise en évidence pendant le
  glissé. De loin (cartes en blocs), les cartes ne se saisissent pas.
- **Région** (par son bandeau de titre) : elle emporte sous-régions et
  cartes ; déposée dans une autre région, elle en devient l'enfant (jamais
  dans elle-même ou sa descendance) ; hors de toute région, elle devient un
  arbre. Les voisines qu'elle recouvre en dessous sont poussées vers le bas
  (règles de la mise en page) ; ce qui est au-dessus y reste : c'est elle
  qui glisse juste en dessous. Elle reste dans la zone utile de son parent ;
  les frères quittés sont renumérotés.
- **Redimensionner** : poignées sur les bords et les coins (36 px à
  l'écran, curseurs de redimensionnement à la souris). Jamais plus petite
  que son contenu plus les marges (une région vide garde la place d'une
  carte), jamais hors de la zone utile de son parent ; un bord tiré vers le
  haut ou la gauche s'arrête aux voisines ; agrandie, elle pousse ses
  voisines et son parent grandit.
- **« Non classées »** : un arbre ordinaire à l'identifiant réservé
  (`KnowledgeNode.unsortedId`), créé à la demande par le premier dépôt hors
  région et retiré quand un geste le vide. Région grise, placée comme un
  nouvel arbre ; elle n'accueille que des cartes (une région n'y entre pas,
  et elle reste un arbre). Règles tenues par le magasin, pas seulement par
  le tableau : aucun nœud créé ni déplacé dessous, jamais déplacée
  elle-même hors des arbres, retirée quand sa dernière carte sort par
  n'importe quel chemin (tableau, « Arbres », fiche, suppression ;
  l'annulation d'une suppression la rétablit). Visible dans « Arbres » (on
  peut y classer les cartes aussi) et dans les révisions comme un arbre :
  ses connaissances restent des connaissances à réviser. Elle ne se partage
  pas : pas de paquet, et un paquet qui l'emporte est refusé (il garde ses
  identifiants et remplacerait les cartes non classées). Aucun changement
  de schéma ni d'archive : une version plus ancienne y voit un arbre
  « Non classées ».
- **Calcul** : `BoardEditor` (verger_core) sur l'instantané du début du
  geste ; **enregistrement** : `VergerStore.applyBoardEdit`, une
  transaction par geste (donc un seul instantané `watchBoard`, sans boucle
  d'écriture) ; tout ce que le geste déplace doit encore exister. Chaque
  geste (ou annulation) incrémente une **génération** portée par les
  instantanés : la sauvegarde automatique, calculée sur un instantané, ne
  s'écrit que si aucun geste n'est passé depuis, et l'aperçu du geste reste
  affiché jusqu'à l'instantané qui le reflète. **Annulation** : « Annuler »
  dans le bandeau qui suit (un seul vivant), `undoBoardEdit` remet parents,
  ordre et géométrie d'avant ; refusée avec un message si ce n'est plus la
  dernière modification, si ce qu'elle a touché a changé depuis, ou si la
  hiérarchie rétablie aurait un cycle.
- Limites : changer une région de profondeur ne réduit pas son bandeau
  (elle s'étend vers le haut si le nouveau bandeau est plus haut) ; une
  région ne rétrécit jamais seule ; le parent ne grandit que vers la droite
  et le bas.

## Étape 3 (faite) : créer des connaissances au stylet et depuis les notes

- **Écriture libre du tableau** : un trait par ligne de la table
  `board_strokes` (schéma v12), en coordonnées du tableau, enregistré par
  rapport à son coin (`BoardStroke` : petites coordonnées, même format JSON
  que l'écriture des notes). Modèle le plus simple et durable : l'écriture
  n'appartient à aucune région (elle ne suit pas une région déplacée) ; elle
  reste jusqu'à ce qu'on en fasse une carte ou qu'on l'efface. Sauvegardée
  dans l'archive (`boardInk`, version 7 seulement quand il y en a : une
  version plus ancienne refuse l'archive plutôt que de la perdre) ; jamais
  dans un paquet.
- **Partie écrite d'une connaissance** : représentation existante, une
  **note-verso** (note liée à la connaissance) avec du texte ou de
  l'écriture, ramenée en haut à gauche d'une page de note (marge, réduite si
  plus large que la page). Affichée dans la fiche et en révision comme tout
  verso ; sur le tableau, de près, la carte montre l'écriture (la plus
  ancienne note-verso écrite à la main) à son échelle.
- **Taille des cartes** : `items.board_width / board_height` (v12, `cardSize`
  dans l'archive) ; nulle : taille par défaut. Tirée de l'écriture à la
  création (bornée entre la taille par défaut et 480 × 400, proportions
  gardées). La mise en page et l'édition utilisent les vraies tailles pour
  les chevauchements (cartes de tailles différentes rangées par étagères).
- **Gestes** (mode « Édition ») : outil « Écrire » — la palette des notes
  (voir « partie B ») : stylo, surligneur, gomme, lasso ; le bout gomme du
  stylet efface ; le doigt déplace la vue (sauf « Écrire au doigt »), deux
  doigts zooment. Au lasso, le stylet ou la souris entoure des traits (pris
  si la moitié de leurs points est dans le lasso), puis « Créer une
  connaissance », « Effacer » ou « Désélectionner ».
- **Créer depuis le tableau** : titre facultatif (à défaut, « Connaissance
  manuscrite »), type ; nœud : la région la plus profonde sous le centre de
  la sélection, « Non classées » hors de toute région (modifiable). La carte
  prend la place des traits (place libre la plus proche, la région grandit
  au besoin) ; les traits sont retirés, le tout en une transaction
  (`createWrittenItem`).
- **Créer depuis une note** : au clavier, sur un texte sélectionné (bouton
  « Créer une connaissance » ou menu de la sélection) ; au stylet, outil
  « Lasso » de la palette puis « Créer une connaissance ». Nœud : la branche
  du contenu (premier rattachement, modifiable), sinon celle de la
  connaissance de la note, sinon « Non classées ». Annexe : la zone du PDF
  ou l'extrait de vidéo de la note, rattaché comme recto. La carte est
  placée par la mise en page automatique ; « Voir sur le tableau » ouvre le
  tableau centré sur elle. La note d'origine n'est pas modifiée.
- Limites : l'écriture libre ne suit pas les régions ; la taille d'une carte
  ne suit pas une écriture modifiée ensuite ; de loin, les cartes écrites
  sont des blocs comme les autres.

## Étape 4 (faite) : liens, cartes « modèle », mise en évidence

- **Carte modèle** : un indicateur sur la connaissance (`items.is_model`,
  schéma v13), pas un nouveau type : le type (définition, énoncé,
  exercice) sert à la révision, aux filtres, aux glyphes et aux archives ;
  un modèle est souvent une définition ou un énoncé. Bascule « Carte
  modèle » sur la fiche ; bord plus épais sur le tableau. Retirer
  l'indicateur retire les liens « cas de » vers la carte.
- **Liens typés** : les prérequis restent dans leur table (graphe sans
  cycle, déblocage, révisions implicites inchangés) ; une table
  `item_links` (v13) porte « cas de » (la cible doit être un modèle) et
  « voir aussi » (symétrique : rangé avec le plus petit identifiant
  d'abord, sans règle de cycle). `VergerStore.links()` réunit les trois
  types (`ItemLink`). Retirer un lien s'annule ; supprimer une
  connaissance emporte ses liens, rétablis par l'annulation.
- **Archive** : indicateur `model` et liste `links` facultatifs, sans
  changer la version : une version plus ancienne les ignore (elle lit
  toujours les paquets). Paquets et modèles d'arbre emportent les liens
  internes ; à l'import d'un paquet en remplacement, les liens internes
  sont ceux du paquet.
- **Flèches** : courbe de Bézier du bord d'une carte au bord de l'autre,
  courbée selon le type (deux liens entre les mêmes cartes ne se
  confondent pas) ; trait plein et pointe (prérequis), tirets et pointe
  (« cas de »), pointillés fins sans pointe (« voir aussi »). Seules les
  flèches qui touchent la zone construite sont dessinées ; de loin, aucune.
  Barre en haut à gauche : chaque type se montre ou se cache.
- **Modèle sélectionné** : toucher une carte modèle la sélectionne (au
  lieu d'ouvrir sa fiche) : elle et ses cas sont mis en évidence, le reste
  s'estompe ; un panneau liste les cas par région (un toucher centre le
  tableau dessus) et ouvre la fiche.
- **Créer un lien** (mode « Édition », outil « Déplacer ») : glisser depuis
  la poignée ronde au bord droit d'une carte jusqu'à une autre carte (doigt,
  stylet ou souris), puis choisir le type (« Cas de » seulement vers un
  modèle) ; « Annuler » dans le bandeau. **Toucher une flèche** la
  sélectionne : « Supprimer », avec « Annuler ».
- **Fiche** : un modèle liste ses cas ; toute carte liste ses modèles et
  ses « voir aussi » (ajout, retrait avec annulation) ; la section des
  prérequis reste, titrée « s'appuie sur ».
- **Révision** : un modèle porte la question transversale dans la même
  révision (pas de seconde file) : « Cite des systèmes décrits par ce
  modèle. » au recto, ses cas au verso, avant les notes.
- Limites : flèches non agrégées de loin (cachées) ; une flèche n'évite
  pas les cartes qu'elle traverse ; la poignée de liaison n'existe qu'en
  mode « Édition », de près.

## Étape 5 (faite) : cartes-références et tableaux de leçon

- **Une seule place officielle** : la région de son nœud, sur le tableau
  principal. Une carte peut en plus figurer, sans copie, sur des tableaux
  de leçon (« LP 12 : Ondes acoustiques », « Montage 5 : Interférences »)
  qui ne contiennent que des références. Pas de références fantômes sur le
  tableau principal (inutile pour l'instant).
- **Modèle** (schéma v14) : table `lessons` (titre, description
  facultative, ordre) ; table `lesson_refs` (leçon, carte, position propre
  au tableau de la leçon, annotation facultative ; une carte au plus une
  fois par leçon) ; l'écriture libre d'une leçon est dans `board_strokes`
  avec `lesson_id` (nul : tableau principal). Les liens restent ceux des
  connaissances (étape 4) : tracés sur une leçon, ce sont des liens entre
  connaissances, visibles partout. Supprimer une carte retire ses
  références (rétablies par l'annulation) ; supprimer une leçon retire ses
  références et son écriture, jamais les cartes (annulable).
- **Archive** : les sauvegardes emportent leçons, références et écriture
  des leçons (`lessons`, `boardInk[].lesson`), en version 8 seulement
  quand il y a des leçons : une version plus ancienne refuse l'archive
  plutôt que de les perdre. Les **paquets n'emportent pas de leçons**
  (une leçon mêle souvent plusieurs arbres).
- **Choix du tableau** : en haut, « Tableau principal » ou une leçon ;
  « Nouvelle leçon… ». Menu d'une leçon : « Ajouter une carte… »
  (recherche par titre, posée au centre de la vue), « Réviser cette
  leçon » (file ciblée habituelle, limitée à ses cartes), « Renommer »,
  « Supprimer la leçon » (avec « Annuler »).
- **Ajouter des références** : sur le tableau principal, appui long sur
  des cartes (elles se mettent en évidence), puis « Ajouter à une
  leçon… » (choisir ou créer) ; sur la fiche, section « Leçons » (ajouter,
  retirer avec « Annuler ») ; sur la leçon, « Ajouter une carte… ».
- **Sur une leçon** : une référence se dessine comme la carte, avec un
  repère (maillon) dans le coin ; la toucher ouvre la vraie fiche ; appui
  long : « Ouvrir la fiche », « Voir sur le tableau principal » (centré
  sur la carte), « Annotation… », « Retirer de la leçon » (la carte reste,
  « Annuler »). En mode « Édition » : déplacer les références (aimantées
  sur la grille de 8, « Annuler »), écrire, effacer au lasso, tracer des
  liens ; pas de création de carte au lasso sur une leçon.
- Correction au passage : les flux « instantané du tableau », « liens » et
  « leçons d'une carte » ont chacun leur requête (drift partageait les flux
  de même SQL, si bien qu'un flux pouvait ne pas suivre ses tables).
- Limites : pas de chevauchement résolu entre références ; annotation
  visible dans la barre de la référence seulement ; pas de références sur
  le tableau principal.

## Étape 6 (faite) : performances et zoom sémantique

- **Décisions pures** (`board_lod.dart`, verger_core, testées sans écran) :
  seuils de détail (`BoardLod` : vue de loin sous 0,35, LaTeX à partir de
  0,7, écriture simplifiée de loin et cachée sous 0,08), simplification
  des traits (Douglas-Peucker, un demi-pixel à l'écran), regroupement des
  liens, plan réduit, recherche.
- **De loin** : titres des régions seuls, à taille constante à l'écran ;
  cartes en blocs (un seul dessin) ; écriture simplifiée (dessin de chaque
  trait mis en cache par palier de zoom), puis plus du tout ; **flèches
  regroupées** : une par paire de régions et par type (entre chapitres, ou
  entre arbres de très loin), épaissie selon le nombre de liens, avec ce
  nombre au milieu ; les liens internes à une région disparaissent. De
  près, retour aux flèches une à une.
- **Tri par la vue** : régions, cartes, traits et flèches (une à une ou
  regroupées) seulement s'ils touchent la zone construite (la vue plus une
  marge, arrondie à une grille : rien n'est reconstruit tant qu'on reste
  dans la même case et le même palier).
- **Plan réduit** (en haut à gauche, masquable par le bouton « Plan ») :
  les régions (dessinées une fois par tableau, calque à part) et la vue
  courante en cadre (seul calque qui suit les déplacements) ; toucher ou
  glisser y déplace la vue.
- **Rechercher** (bouton loupe) : cartes et régions par titre, sans
  accents ni casse (début de titre d'abord) ; sur une leçon, ses
  références. La vue s'anime jusqu'au résultat (carte au zoom 1, région
  entière), mis en évidence une seconde.
- **Mesure** : test d'un grand tableau synthétique (2 000 cartes,
  300 régions, 5 000 traits, 3 000 liens) : mise en page, tri par la vue
  et regroupement en bien moins d'une seconde sur la machine de
  développement (bornes larges dans le test pour rester stable).
- Limites : pas de mesure d'images par seconde sur l'iPad dans les tests ;
  les titres de loin ne s'évitent pas entre eux ; le plan ne montre pas
  l'écriture.

## Retours de l'iPad, partie A (corrections rapides)

- **Zoom maximal** : celui de la page de note (`InkDrawing.maxScale`, une
  unité par pixel au plus, constante partagée par l'éditeur de notes et le
  tableau) : de près, l'écriture du tableau a la taille de celle des notes.
- **Annonces qui ne partaient pas** : depuis Flutter 3.29, une SnackBar avec
  une action reste par défaut jusqu'à un geste (`persist`). Toutes les
  annonces à action passent désormais par une seule fonction,
  `showActionSnackBar` (`lib/ui/dialogs.dart`) : elle remplace l'annonce en
  cours, disparaît d'elle-même (6 s, 8 s pour « Annuler » une suppression)
  et porte une croix. Corrigé partout (tableau, révision, notes).
- **Stylet sur une carte** (outil « Écrire ») : quand une carte montre son
  écriture (de près), un trait commencé dessus rejoint sa partie écrite,
  exactement où il a été tracé. Correspondance fixe (`strokeIntoCard`) : le
  coin de la zone d'écriture de la carte (`cardInkInsets`, partagé avec le
  dessin de la carte) est l'origine de la page de la note-verso, une unité
  du tableau vaut une unité de page ; la carte dessine son écriture à
  l'échelle 1 depuis ce coin (ajouter un trait ne déplace rien), **à
  condition qu'elle y tienne entière** (`inkFitsArea`, `cardInkAtScale`).
  Sinon — verso écrit dans l'éditeur de notes (jusqu'à 1000 de large),
  ancienne carte réduite par `cardSizeFor`, écriture plus grande qu'une
  carte — elle est montrée réduite en entier (comme avant), et la carte ne
  reçoit pas de traits depuis le tableau. Le trait va dans la plus ancienne
  note-verso écrite à la main, sinon une nouvelle note (une note tapée ne
  devient jamais mixte, une tentative de révision jamais une partie
  écrite) ; « Annuler » ne retire que ce trait (à son indice s'il y est
  encore, sinon son dernier exemplaire ; ce qui a été écrit depuis dans les
  notes reste ; la note créée pour lui part si elle est vide)
  (`VergerStore.appendItemInk`). Ailleurs (carte sans écriture ou montrée
  réduite, de plus loin, trait qui sortirait d'une page ou de la zone
  d'écriture), le trait reste libre. Le stylet n'ouvre pas la carte ; le
  doigt, si. Une carte créée depuis une écriture est assez grande pour la
  montrer entière, dans la limite de 480 × 400 (`cardSizeForInk`) ; plus
  grande, l'écriture est montrée réduite.
- Une vue retenue est ramenée dans les bornes de zoom au lancement.

## Retours de l'iPad, partie B (outils communs)

- **Un seul outil d'écriture** pour les notes et le tableau
  (`lib/features/notes/ink_tools.dart`) : les couleurs, épaisseurs,
  surligneur et rayon de gomme (`inkColors`, `inkWidths`,
  `inkHighlighterColor/Width`, `inkEraserRadius`), l'état des outils
  (`InkTools` : outil, outil précédent, couleur, épaisseur, écriture au
  doigt), la règle de la paume (`inkPointerDraws` : stylet et souris
  écrivent, le doigt seulement avec « Écrire au doigt »), la pression
  (`inkPressure`), le filtre des points trop proches (`inkTooClose`), la
  gomme qui efface tout le long du geste (`inkEraserPath`), le dessin du
  lasso et du halo des traits pris (`paintLasso`, `paintSelectionHalo`) et
  la **palette flottante** (`InkPalette` : « Annuler » / « Rétablir » en
  haut à droite, bouton rond en bas à droite qui déplie stylo, surligneur,
  gomme, lasso, couleurs, épaisseurs, « Écrire au doigt » puis les actions
  propres à la surface ; gestes de l'Apple Pencil : gomme, outil précédent,
  palette).
- **Notes** : `InkEditorController` garde son interface mais délègue les
  outils à `InkTools` ; `InkEditor` pose `InkPalette` sur la page, avec
  « Tout effacer » comme action propre. Comportement inchangé.
- **Tableau** : plus de mode « Lasso » à part ni de stylo fixe ; le mode
  « Écrire » affiche la même palette (sous les boutons d'édition, son bouton
  au-dessus de « Recentrer ») et écrit avec l'outil, la couleur et
  l'épaisseur choisis (surligneur compris). « Annuler » / « Rétablir »
  portent sur l'écriture du tableau affiché : trait libre, gomme, « Effacer »
  la sélection, trait écrit sur une carte (historique vidé en changeant de
  tableau). Les annonces « Annuler » de ces gestes sont remplacées par ces
  boutons ; écrire sur une carte affiche encore « Écrit sur … », brièvement.
  Restent propres au tableau : les liens, la création de cartes depuis le
  lasso, le mode édition, l'écriture sur une carte.
- **Garde-fous** : les gestes de l'Apple Pencil ne vont qu'à la palette de
  la page visible (le tableau reste monté sous une note ouverte depuis une
  carte) ; « Annuler » / « Rétablir » sont ignorés pendant un trait ou son
  enregistrement, et aucun trait ne commence pendant une annulation
  (l'historique reste dans l'ordre) ; annuler une écriture sur une carte ne
  retire que ce trait ; un doigt qui écrit et reste immobile sur une carte
  pose un point sans la prendre (appui long).
- Limites : l'historique du tableau ne survit pas à la fermeture du
  tableau ; la gomme du tableau retire des traits entiers (comme dans une
  note), pas des morceaux.

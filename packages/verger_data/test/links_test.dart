import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:verger_core/verger_core.dart';
import 'package:verger_data/verger_data.dart';

VergerStore memoryStore() =>
    VergerStore(VergerDatabase(NativeDatabase.memory()));

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  /// « Mécanique » : un modèle (oscillateur harmonique), le pendule et le
  /// ressort.
  Future<(VergerStore, KnowledgeItem, KnowledgeItem, KnowledgeItem)>
  seeded() async {
    final store = memoryStore();
    final tree = await store.createNode(title: 'Mécanique');
    Future<KnowledgeItem> add(String title) => store.createItem(
      nodeId: tree.id,
      kind: ItemKind.definition,
      title: title,
    );
    final model = await add('Oscillateur harmonique');
    final pendulum = await add('Pendule simple');
    final spring = await add('Masse-ressort');
    await store.setModel(model.id, true);
    return (store, model, pendulum, spring);
  }

  test('carte modèle : indicateur enregistré', () async {
    final (store, model, pendulum, _) = await seeded();
    expect((await store.item(model.id))!.isModel, isTrue);
    expect((await store.item(pendulum.id))!.isModel, isFalse);
    await store.close();
  });

  test('« cas de » seulement vers un modèle ; jamais vers soi-même', () async {
    final (store, model, pendulum, spring) = await seeded();
    await store.addLink((
      fromId: pendulum.id,
      toId: model.id,
      type: ItemLinkType.caseOf,
    ));
    await expectLater(
      store.addLink((
        fromId: pendulum.id,
        toId: spring.id,
        type: ItemLinkType.caseOf,
      )),
      throwsArgumentError,
    );
    await expectLater(
      store.addLink((
        fromId: spring.id,
        toId: spring.id,
        type: ItemLinkType.seeAlso,
      )),
      throwsArgumentError,
    );
    expect(await store.links(), [
      (fromId: pendulum.id, toId: model.id, type: ItemLinkType.caseOf),
    ]);
    // Le modèle cesse de l'être : ses « cas de » partent.
    final off = await store.setModel(model.id, false);
    expect(off.removed, 1);
    expect(await store.links(), isEmpty);
    // L'annulation remet l'indicateur et le lien.
    await store.undoDeletion(off.undo);
    expect((await store.item(model.id))!.isModel, isTrue);
    expect(await store.links(), hasLength(1));
    await store.close();
  });

  test('prérequis : toujours sans cycle ; « voir aussi » symétrique', () async {
    final (store, model, pendulum, spring) = await seeded();
    await store.addLink((
      fromId: pendulum.id,
      toId: model.id,
      type: ItemLinkType.prerequisite,
    ));
    await expectLater(
      store.addLink((
        fromId: model.id,
        toId: pendulum.id,
        type: ItemLinkType.prerequisite,
      )),
      throwsStateError,
    );
    // Dans un sens puis dans l'autre : un seul lien.
    await store.addLink((
      fromId: spring.id,
      toId: pendulum.id,
      type: ItemLinkType.seeAlso,
    ));
    await store.addLink((
      fromId: pendulum.id,
      toId: spring.id,
      type: ItemLinkType.seeAlso,
    ));
    final links = await store.links();
    expect(links.where((l) => l.type == ItemLinkType.seeAlso), hasLength(1));
    expect(links.where((l) => l.type == ItemLinkType.prerequisite).single, (
      fromId: pendulum.id,
      toId: model.id,
      type: ItemLinkType.prerequisite,
    ));
    expect(await store.prerequisites(), hasLength(1));
    await store.close();
  });

  test(
    'retirer un lien, annuler ; supprimer une connaissance, annuler',
    () async {
      final (store, model, pendulum, spring) = await seeded();
      final caseOf = (
        fromId: pendulum.id,
        toId: model.id,
        type: ItemLinkType.caseOf,
      );
      final seeAlso = (
        fromId: spring.id,
        toId: pendulum.id,
        type: ItemLinkType.seeAlso,
      );
      await store.addLink(caseOf);
      await store.addLink(seeAlso);
      final emissions = <List<ItemLink>>[];
      final sub = store.watchLinks().listen(emissions.add);

      final removal = await store.removeLink(seeAlso);
      expect(await store.links(), [caseOf]);
      await store.undoDeletion(removal);
      expect(await store.links(), hasLength(2));

      final deletion = await store.deleteItem(pendulum.id);
      expect(await store.links(), isEmpty);
      await store.undoDeletion(deletion);
      expect((await store.links()).toSet(), {caseOf, seeAlso.normalized});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emissions.last, hasLength(2));
      await sub.cancel();
      await store.close();
    },
  );

  test(
    'sauvegarde, paquet et modèle d\'arbre : liens et modèles suivent',
    () async {
      final (store, model, pendulum, spring) = await seeded();
      await store.addLink((
        fromId: pendulum.id,
        toId: model.id,
        type: ItemLinkType.caseOf,
      ));
      await store.addLink((
        fromId: spring.id,
        toId: pendulum.id,
        type: ItemLinkType.seeAlso,
      ));

      final backup = jsonEncode((await store.exportArchive()).toJson());
      final restored = memoryStore();
      await restored.restoreArchive(
        VergerArchive.fromJson((jsonDecode(backup) as Map).cast()),
      );
      expect((await restored.links()).toSet(), (await store.links()).toSet());
      expect((await restored.item(model.id))!.isModel, isTrue);

      final tree = (await store.allNodes()).single;
      final pack = await store.exportTree(tree.id);
      expect(pack.links, hasLength(2));
      // Lisible par une version plus ancienne (même version d'archive).
      expect(pack.toJson()['version'], 5);
      final other = memoryStore();
      await other.importPack(
        VergerArchive.fromJson(
          (jsonDecode(jsonEncode(pack.toJson())) as Map).cast(),
        ),
      );
      expect(await other.links(), hasLength(2));
      final copied = await other.importTemplate(pack);
      expect(copied, hasLength(1));
      final items = await other.allItems();
      expect(items.where((i) => i.isModel), hasLength(2));
      expect(await other.links(), hasLength(4));
      await store.close();
      await restored.close();
      await other.close();
    },
  );

  test('un paquet qui retire l\'indicateur modèle nettoie ses « cas de » : '
      'la sauvegarde reste restaurable', () async {
    final (store, model, pendulum, _) = await seeded();
    final tree = (await store.allNodes()).single;
    // Le paquet de l'arbre, avant que la carte ne devienne un modèle.
    await store.setModel(model.id, false);
    final pack = await store.exportTree(tree.id);
    await store.setModel(model.id, true);
    await store.addLink((
      fromId: pendulum.id,
      toId: model.id,
      type: ItemLinkType.caseOf,
    ));
    await store.importPack(
      VergerArchive.fromJson(
        (jsonDecode(jsonEncode(pack.toJson())) as Map).cast(),
      ),
    );
    expect((await store.item(model.id))!.isModel, isFalse);
    expect(await store.links(), isEmpty);
    final backup = jsonEncode((await store.exportArchive()).toJson());
    final copy = memoryStore();
    await copy.restoreArchive(
      VergerArchive.fromJson((jsonDecode(backup) as Map).cast()),
    );
    expect(await copy.allItems(), hasLength(3));
    await store.close();
    await copy.close();
  });
}

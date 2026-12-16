import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:pixora/features/projects/data/atomic_project_storage.dart';
import 'package:pixora/features/projects/data/project_repository.dart';
import 'package:pixora/features/projects/models/project_model.dart';

void main() {
  late Directory tempDir;
  late Directory storageRoot;
  late ProjectRepository repo;

  ProjectModel makeProject(
    String id,
    String name, {
    DateTime? updatedAt,
    String? thumbnailPath,
  }) {
    return ProjectModel(
      id: id,
      name: name,
      updatedAt: updatedAt ?? DateTime.utc(2026, 12, 16, 10, 0),
      canvasWidth: 1080,
      canvasHeight: 1080,
      accentColor: 0xFF7C5CFF,
      thumbnailPath: thumbnailPath,
      documentJson: {
        'projectId': id,
        'projectName': name,
        'layers': const [],
      },
    );
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('warda_guest_migration_');
    storageRoot = Directory('${tempDir.path}/warda_projects');
    await storageRoot.create(recursive: true);

    Hive.init('${tempDir.path}/hive');
    await Hive.openBox<String>(ProjectRepository.boxName);
    await Hive.openBox<String>('pixora_custom_filters');
    await Hive.openBox<String>('warda_custom_assets');

    AtomicProjectStorage.setTestRootDir(storageRoot);
    await AtomicProjectStorage.initialize(
      initialScope: AtomicProjectStorage.guestScope,
    );
    repo = ProjectRepository();
  });

  tearDown(() async {
    await Hive.close();
    AtomicProjectStorage.setTestRootDir(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('migrates guest projects, thumbnails, and workspace boxes on sign-in',
      () async {
    const guest = AtomicProjectStorage.guestScope;
    final userAScope = AtomicProjectStorage.scopeForUid('user_a_123');

    final thumbBytes = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]);
    final guestThumb = await AtomicProjectStorage.saveThumbnail(
      'proj_1',
      thumbBytes,
      scope: guest,
    );
    expect(guestThumb, isNotNull);
    expect(File(guestThumb!).existsSync(), isTrue);

    await repo.save(
      makeProject('proj_1', 'Guest Poster', thumbnailPath: guestThumb),
      activeInEditor: true,
      scope: guest,
    );
    await repo.save(
      makeProject('proj_2', 'Guest Story'),
      activeInEditor: false,
      scope: guest,
    );

    await Hive.box<String>('pixora_custom_filters')
        .put('$guest::flt_1', '{"id":"flt_1"}');
    await Hive.box<String>('warda_custom_assets')
        .put('$guest::tpl_1', '{"id":"tpl_1","kind":"template"}');

    final migrated = await repo.migrateGuestProjectsToScope(userAScope);
    expect(migrated, 2);

    // Guest scope is now empty (projects + last session + boxes cleaned up)
    expect(await repo.loadAllMerged(scope: guest), isEmpty);
    expect(await AtomicProjectStorage.loadLastSession(scope: guest), isNull);
    expect(
      Hive.box<String>('pixora_custom_filters').containsKey('$guest::flt_1'),
      isFalse,
    );
    expect(
      Hive.box<String>('warda_custom_assets').containsKey('$guest::tpl_1'),
      isFalse,
    );

    // User A received both designs, copied thumbnail, and workspace boxes
    final userAProjects = await repo.loadAllMerged(scope: userAScope);
    expect(userAProjects.map((p) => p.id).toSet(), {'proj_1', 'proj_2'});

    final p1 = userAProjects.firstWhere((p) => p.id == 'proj_1');
    expect(p1.thumbnailPath, isNotNull);
    expect(p1.thumbnailPath, contains('accounts/$userAScope/thumbs'));
    expect(File(p1.thumbnailPath!).existsSync(), isTrue);
    expect(await File(p1.thumbnailPath!).readAsBytes(), thumbBytes);

    expect(
      Hive.box<String>('pixora_custom_filters')
          .containsKey('$userAScope::flt_1'),
      isTrue,
    );
    expect(
      Hive.box<String>('warda_custom_assets').containsKey('$userAScope::tpl_1'),
      isTrue,
    );

    // Strict per-account isolation: signing into Account B must NOT leak Account A's designs
    final userBScope = AtomicProjectStorage.scopeForUid('user_b_456');
    final migratedToB = await repo.migrateGuestProjectsToScope(userBScope);
    expect(migratedToB, 0);
    expect(await repo.loadAllMerged(scope: userBScope), isEmpty);
    expect((await repo.loadAllMerged(scope: userAScope)).length, 2);
  });

  test('does not overwrite a newer project already stored in target account',
      () async {
    const guest = AtomicProjectStorage.guestScope;
    final userScope = AtomicProjectStorage.scopeForUid('user_newer');

    await repo.save(
      makeProject(
        'shared_id',
        'Account Newer Version',
        updatedAt: DateTime.utc(2026, 12, 16, 12, 0),
      ),
      activeInEditor: false,
      scope: userScope,
    );
    await repo.save(
      makeProject(
        'shared_id',
        'Guest Older Version',
        updatedAt: DateTime.utc(2026, 12, 16, 10, 0),
      ),
      activeInEditor: false,
      scope: guest,
    );

    final migrated = await repo.migrateGuestProjectsToScope(userScope);
    expect(migrated, 0);
    expect(await repo.loadAllMerged(scope: guest), isEmpty);

    final list = await repo.loadAllMerged(scope: userScope);
    expect(list.length, 1);
    expect(list.first.name, 'Account Newer Version');
  });

  test('concurrent migration calls share one single-flight execution safely',
      () async {
    const guest = AtomicProjectStorage.guestScope;
    final userScope = AtomicProjectStorage.scopeForUid('user_concurrent');

    for (int i = 1; i <= 3; i++) {
      await repo.save(
        makeProject('p_$i', 'Design $i'),
        activeInEditor: false,
        scope: guest,
      );
    }

    final results = await Future.wait([
      repo.migrateGuestProjectsToScope(userScope),
      repo.migrateGuestProjectsToScope(userScope),
    ]);

    expect(results, [3, 3]);
    expect((await repo.loadAllMerged(scope: userScope)).length, 3);
    expect(await repo.loadAllMerged(scope: guest), isEmpty);
  });
}

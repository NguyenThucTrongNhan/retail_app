import 'dart:io';
import 'dart:ffi' show Abi;
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:retail_store/models/category.dart';
import 'package:retail_store/models/product.dart';
import 'package:retail_store/models/sync_metadata.dart';
import 'package:retail_store/models/sync_outbox.dart';
import 'package:retail_store/services/database_helper.dart';

Map<String, dynamic> product(String id, int version,
        {double price = 2, int stock = 8}) =>
    {
      'id': id,
      'sku': id,
      'name': id,
      'price': price,
      'stock_quantity': stock,
      'version': version,
      'updated_at': '2026-10-15T00:00:00Z',
    };

void main() {
  late Directory directory;
  late Isar isar;
  late DatabaseHelper db;
  Future<Isar> open() => Isar.open([
        ProductSchema,
        CategorySchema,
        SyncMetadataSchema,
        SyncOutboxSchema,
      ], directory: directory.path, name: 'sync-test', inspector: false);

  setUpAll(() async {
    final config = File('.dart_tool/package_config.json').absolute;
    final packages =
        jsonDecode(await config.readAsString())['packages'] as List;
    final package =
        packages.firstWhere((p) => p['name'] == 'isar_flutter_libs');
    final root =
        Directory.fromUri(config.uri.resolve(package['rootUri'] as String)).uri;
    final library = Platform.isWindows
        ? 'windows/isar.dll'
        : Platform.isLinux
            ? 'linux/libisar.so'
            : 'macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {
      Abi.current(): root.resolve(library).toFilePath(),
    });
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('retail-sync-test-');
    isar = await open();
    db = DatabaseHelper.forTesting(isar);
  });
  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    final target = directory.resolveSymbolicLinksSync();
    final tempRoot = Directory.systemTemp.resolveSymbolicLinksSync();
    if (!target
        .startsWith('$tempRoot${Platform.pathSeparator}retail-sync-test-')) {
      throw StateError('Refusing to remove an unexpected test directory');
    }
    await directory.delete(recursive: true);
  });

  Future<void> apply(List<dynamic> products, int version,
          {List<String> deleted = const [],
          String? timestamp = '2026-10-15T00:00:00Z'}) =>
      db.applyDelta(
        updatedProducts: products,
        deletedProductIds: deleted,
        updatedCategories: [],
        deletedCategoryIds: [],
        latestVersion: version,
        syncTimestamp: timestamp,
      );

  test('pending values survive pulls, failed retries, and database reopen',
      () async {
    await apply([product('p', 1)], 1);
    await db.updateProductLocally('p', 9, 3);
    final entry = (await db.getAllOutbox()).single;
    for (var i = 0; i < 3; i++) {
      await db.incrementOutboxRetry(entry.isarId);
    }
    await apply([product('p', 2, price: 4, stock: 20)], 2, timestamp: null);
    expect((await db.searchProducts('p')).single.price, 9);
    expect((await db.searchProducts('p')).single.stockQuantity, 3);
    await isar.close();
    isar = await open();
    db = DatabaseHelper.forTesting(isar);
    expect((await db.searchProducts('p')).single.price, 9);
    expect((await db.getAllOutbox()).single.failed, true);
    expect(await db.getLastSyncedVersion(), 2);
    await db.retryFailedOutbox();
    final retried = (await db.getAllOutbox()).single;
    expect(retried.failed, false);
    expect(retried.retries, 0);
    expect(retried.newPrice, 9);
  });

  test('checkpoint pages preserve category time and apply ordinary deletions',
      () async {
    await apply([product('p', 1), product('q', 2)], 2);
    await apply([], 3, deleted: ['q'], timestamp: null);
    expect(await db.getLastSyncedVersion(), 3);
    expect(await db.getLastSyncedTimestamp(), '2026-10-15T00:00:00Z');
    expect(await db.searchProducts('q'), isEmpty);
    await db.updateProductLocally('p', 9, 3);
    await apply([], 4, deleted: ['p']);
    expect(await db.searchProducts('p'), hasLength(1));
    expect(await db.getAllOutbox(), hasLength(1));
  });

  test('clear blocks unsent edits; after acknowledgement it resets checkpoints',
      () async {
    await apply([product('p', 1)], 1);
    await db.updateProductLocally('p', 7, 2);
    await expectLater(db.clearLocalData(), throwsStateError);
    expect(await db.getProductCount(), 1);
    expect(await db.getLastSyncedVersion(), 1);
    await db.clearOutboxItems(
        (await db.getAllOutbox()).map((e) => e.isarId).toList());
    await db.clearLocalData();
    expect(await db.getProductCount(), 0);
    expect(await db.getLastSyncedVersion(), 0);
    expect(await db.getLastSyncedTimestamp(), isNull);
  });

  test('catalog search respects Isar offset and limit', () async {
    await apply([product('p1', 1), product('p2', 2), product('p3', 3)], 3);
    expect((await db.searchProducts('', offset: 1, limit: 1)).single.id, 'p2');
    expect((await db.searchProducts('p', offset: 2, limit: 1)).single.id, 'p3');
  });
}

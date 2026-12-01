import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:retail_store/models/sync_outbox.dart';
import 'package:retail_store/services/sync_service.dart';
import 'package:retail_store/services/sync_store.dart';

class MemorySyncStore implements SyncStore {
  int version = 0;
  String? timestamp = '2026-10-01T00:00:00Z';
  final entries = <SyncOutbox>[];
  final pages = <Map<String, dynamic>>[];
  @override
  Future<int> getLastSyncedVersion() async => version;
  @override
  Future<String?> getLastSyncedTimestamp() async => timestamp;
  @override
  Future<List<SyncOutbox>> getAllOutbox() async => List.of(entries);
  @override
  Future<void> applyDelta({
    required List<dynamic> updatedProducts,
    required List<dynamic> deletedProductIds,
    required List<dynamic> updatedCategories,
    required List<dynamic> deletedCategoryIds,
    required int latestVersion,
    required String? syncTimestamp,
  }) async {
    pages.add({
      'version': latestVersion,
      'timestamp': syncTimestamp,
      'updated': updatedProducts,
      'deleted': deletedProductIds
    });
    version = latestVersion;
    if (syncTimestamp != null) timestamp = syncTimestamp;
  }

  @override
  Future<void> clearOutboxItems(List<int> ids) async {
    entries.removeWhere((e) => ids.contains(e.isarId));
  }

  @override
  Future<void> incrementOutboxRetry(int id) async {
    final entry = entries.firstWhere((e) => e.isarId == id);
    entry.retries++;
    if (entry.retries >= 3) entry.failed = true;
  }
}

SyncOutbox edit(int id, String product,
        {double? price, int? stock, int retries = 0}) =>
    SyncOutbox()
      ..isarId = id
      ..productId = product
      ..newPrice = price
      ..newStockQuantity = stock
      ..createdAt = DateTime(2026, 10, 15)
      ..retries = retries
      ..failed = retries >= 3;

http.Response page(int version,
        {bool more = false,
        List<dynamic> updated = const [],
        List<String> deleted = const []}) =>
    http.Response(
        jsonEncode({
          'latest_version': version,
          'has_more': more,
          'sync_timestamp': '2026-10-15T00:00:00Z',
          'changes': {
            'products': {'updated': updated, 'deleted_ids': deleted},
            'categories': {'updated': [], 'deleted_ids': []},
          },
        }),
        200);

SyncService service(MemorySyncStore store,
        Future<http.Response> Function(http.Request) handler) =>
    SyncService(
        baseUrl: 'https://store.test/api/v1',
        authBaseUrl: '',
        store: store,
        client: MockClient(handler),
        accessTokenProvider: () async => 'token');

void main() {
  test(
      'downloads 5001 products and commits category time only after the last page',
      () async {
    final store = MemorySyncStore();
    final cursors = <String?>[];
    final sync = service(store, (request) async {
      cursors.add(request.url.queryParameters['since_version']);
      expect(request.headers['Authorization'], 'Bearer token');
      expect(request.url.queryParameters['since_timestamp'],
          '2026-10-01T00:00:00Z');
      return cursors.length == 1
          ? page(5000,
              more: true, updated: List.generate(5000, (i) => {'id': '$i'}))
          : page(5001, updated: [
              {'id': 'last'}
            ]);
    });
    final result = await sync.performSync();
    expect(cursors, ['0', '5000']);
    expect(result.itemsReceived, 5001);
    expect(result.wasInitialImport, true);
    expect(store.pages.first['timestamp'], isNull);
    expect(store.timestamp, '2026-10-15T00:00:00Z');
    expect(store.version, 5001);
  });

  test('resumes an interrupted download from the saved page', () async {
    final store = MemorySyncStore();
    var calls = 0;
    await expectLater(
        service(
            store,
            (_) async => ++calls == 1
                ? page(5000, more: true)
                : http.Response('offline', 503)).performSync(),
        throwsException);
    expect(store.version, 5000);
    expect(store.timestamp, '2026-10-01T00:00:00Z');
    await service(store, (request) async {
      expect(request.url.queryParameters['since_version'], '5000');
      return page(5001);
    }).performSync();
    expect(store.version, 5001);
  });

  test('deletion pages progress and a stuck cursor cannot loop forever',
      () async {
    final store = MemorySyncStore();
    await service(
        store,
        (request) async => request.url.queryParameters['since_version'] == '0'
            ? page(3, more: true, deleted: ['removed'])
            : page(4)).performSync();
    expect(store.pages.first['deleted'], ['removed']);
    await expectLater(
        service(store, (_) async => page(4, more: true)).performSync(),
        throwsFormatException);
    expect(store.pages.length, 2);
  });

  test('partial acknowledgement retains rejected edits with failed status',
      () async {
    final store = MemorySyncStore()
      ..entries.addAll([
        edit(1, 'ok', price: 5),
        edit(2, 'missing', stock: 2, retries: 2),
      ]);
    final result = await service(store, (request) async {
      if (request.method == 'GET') return page(0);
      return http.Response(
          jsonEncode({
            'results': {
              'products': [
                {'id': 'ok', 'status': 'applied'},
                {'id': 'missing', 'status': 'not_found'},
              ]
            }
          }),
          200);
    }).performSync();
    expect(store.entries.map((e) => e.productId), ['missing']);
    expect(store.entries.single.failed, true);
    expect(result.outboxFlushed, 1);
    expect(result.outboxRemaining, 1);
    expect(result.outboxFailed, 1);
  });

  test('HTTP 200 without valid acknowledgement preserves edits', () async {
    final store = MemorySyncStore()..entries.add(edit(1, 'p', price: 7));
    await service(
        store,
        (request) async => request.method == 'GET'
            ? page(0)
            : http.Response('{"status":"success"}', 200)).performSync();
    expect(store.entries.single.retries, 1);
  });

  test('new partial edit supersedes failed edit; an in-flight edit survives',
      () async {
    final store = MemorySyncStore()
      ..entries.addAll([
        edit(2, 'p', stock: 4),
        edit(1, 'p', price: 7, retries: 3),
      ]);
    await service(store, (request) async {
      if (request.method == 'GET') return page(0);
      final sent = jsonDecode(request.body)['changes']['products'] as List;
      expect(sent, [
        {'id': 'p', 'price': 7.0, 'stock_quantity': 4}
      ]);
      store.entries.add(edit(3, 'p', price: 9));
      return http.Response(
          '{"results":{"products":[{"id":"p","status":"applied"}]}}', 200);
    }).performSync();
    expect(store.entries.map((e) => e.isarId), [3]);
    expect(store.entries.single.newPrice, 9);
  });

  test('exhausted edits remain visible and are not automatically resent',
      () async {
    final store = MemorySyncStore()
      ..entries.add(edit(1, 'p', price: 7, retries: 3));
    final result = await service(store, (request) async {
      expect(request.method, 'GET');
      return page(0);
    }).performSync();
    expect(result.outboxRemaining, 1);
    expect(result.outboxFailed, 1);
  });

  test('overlapping sync is rejected and the guard resets after failure',
      () async {
    final store = MemorySyncStore();
    final response = Completer<http.Response>();
    final first = service(store, (_) => response.future).performSync();
    await Future<void>.delayed(Duration.zero);
    await expectLater(
        service(store, (_) async => page(0)).performSync(), throwsStateError);
    response.complete(http.Response('offline', 503));
    await expectLater(first, throwsException);
    await service(store, (_) async => page(0)).performSync();
  });
}

import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/sync_outbox.dart';
import 'auth_service.dart';
import 'database_helper.dart';
import 'sync_store.dart';

class SyncResult {
  final int itemsReceived;
  final int outboxFlushed;
  final int latestVersion;
  final bool wasInitialImport;
  final int outboxRemaining;
  final int outboxFailed;

  const SyncResult({
    required this.itemsReceived,
    required this.outboxFlushed,
    required this.latestVersion,
    required this.wasInitialImport,
    required this.outboxRemaining,
    required this.outboxFailed,
  });
}

/// Downloads every page before flushing edits. Each page and its cursor are
/// saved together; the category timestamp advances only after the final page.
class SyncService {
  final String baseUrl;
  final String authBaseUrl;
  final SyncStore? store;
  final http.Client? client;
  final Future<String?> Function()? accessTokenProvider;
  static bool _isSyncing = false;

  const SyncService({
    required this.baseUrl,
    required this.authBaseUrl,
    this.store,
    this.client,
    this.accessTokenProvider,
  });

  SyncStore get _store => store ?? DatabaseHelper.instance;

  Future<Map<String, String>> _buildHeaders() async {
    final token = await (accessTokenProvider != null
        ? accessTokenProvider!()
        : AuthService.instance.getValidAccessToken(authBaseUrl));
    if (token == null) {
      throw Exception('Not authenticated — please sign in again');
    }
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  Future<SyncResult> performSync() async {
    if (_isSyncing) throw StateError('A sync is already running');
    _isSyncing = true;
    try {
      return await _performSync();
    } finally {
      _isSyncing = false;
    }
  }

  Future<SyncResult> _performSync() async {
    final db = _store;
    var version = await db.getLastSyncedVersion();
    final wasInitialImport = version == 0;
    final lastTimestamp = await db.getLastSyncedTimestamp();
    var itemsReceived = 0;

    while (true) {
      final uri = Uri.parse('$baseUrl/sync/pull').replace(queryParameters: {
        'since_version': '$version',
        if (lastTimestamp != null) 'since_timestamp': lastTimestamp,
      });
      final headers = await _buildHeaders();
      final response = await (client != null
              ? client!.get(uri, headers: headers)
              : http.get(uri, headers: headers))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw Exception('Pull failed — HTTP ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final nextVersion = data['latest_version'] as int;
      final hasMore = data['has_more'] as bool;
      if (nextVersion < version || (hasMore && nextVersion == version)) {
        throw const FormatException('Sync checkpoint did not advance');
      }
      final timestamp = data['sync_timestamp'] as String;
      if (DateTime.tryParse(timestamp) == null) {
        throw const FormatException('Invalid sync timestamp');
      }
      final changes = data['changes'] as Map<String, dynamic>;
      final products = changes['products'] as Map<String, dynamic>;
      final categories = changes['categories'] as Map<String, dynamic>;
      final updated = List<dynamic>.from(products['updated']);
      // applyDelta also handles the initial import: upserts do not clear local
      // work and deleted IDs advance the cursor even on a deletion-only page.
      await db.applyDelta(
        updatedProducts: updated,
        deletedProductIds: List<dynamic>.from(products['deleted_ids']),
        updatedCategories: List<dynamic>.from(categories['updated']),
        deletedCategoryIds: List<dynamic>.from(categories['deleted_ids']),
        latestVersion: nextVersion,
        syncTimestamp: hasMore ? null : timestamp,
      );
      version = nextVersion;
      itemsReceived += updated.length;
      if (!hasMore) break;
    }

    final flushed = await _flushOutbox();
    final remaining = await db.getAllOutbox();
    return SyncResult(
      itemsReceived: itemsReceived,
      outboxFlushed: flushed,
      latestVersion: version,
      wasInitialImport: wasInitialImport,
      outboxRemaining: remaining.length,
      outboxFailed: remaining.where((e) => e.failed || e.retries >= 3).length,
    );
  }

  Future<int> _flushOutbox() async {
    final db = _store;
    final snapshot = await db.getAllOutbox();
    snapshot.sort((a, b) => a.isarId.compareTo(b.isarId));
    final latest = <String, SyncOutbox>{};
    final values = <String, Map<String, dynamic>>{};
    for (final entry in snapshot) {
      latest[entry.productId] = entry;
      final product = values.putIfAbsent(
          entry.productId, () => <String, dynamic>{'id': entry.productId});
      if (entry.newPrice != null) product['price'] = entry.newPrice;
      if (entry.newStockQuantity != null) {
        product['stock_quantity'] = entry.newStockQuantity;
      }
    }
    // An older failed edit must not block a newer edit for the same product.
    final eligibleIds = latest.values
        .where((e) => !e.failed && e.retries < 3)
        .map((e) => e.productId)
        .toSet();
    if (eligibleIds.isEmpty) return 0;
    final attempted =
        snapshot.where((e) => eligibleIds.contains(e.productId)).toList();
    final headers = await _buildHeaders();
    final acknowledged = <String>{};
    try {
      final uri = Uri.parse('$baseUrl/sync/push');
      final body = jsonEncode({
        'client_id': 'pos-mobile-01',
        'changes': {
          'products': eligibleIds.map((id) => values[id]!).toList(),
        },
      });
      final response = await (client != null
              ? client!.post(uri, headers: headers, body: body)
              : http.post(uri, headers: headers, body: body))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final results = (data['results'] as Map<String, dynamic>)['products']
            as List<dynamic>;
        for (final result in results) {
          if (result['status'] == 'applied' &&
              eligibleIds.contains(result['id'])) {
            acknowledged.add(result['id'] as String);
          }
        }
      }
    } catch (_) {
      // Failed transport or malformed acknowledgement keeps the queued edits.
      acknowledged.clear();
    }
    final clearedIds = attempted
        .where((e) => acknowledged.contains(e.productId))
        .map((e) => e.isarId)
        .toList();
    if (clearedIds.isNotEmpty) await db.clearOutboxItems(clearedIds);
    for (final entry in attempted) {
      if (!acknowledged.contains(entry.productId) &&
          !entry.failed &&
          entry.retries < 3) {
        await db.incrementOutboxRetry(entry.isarId);
      }
    }
    return clearedIds.length;
  }
}
